-- card_face_fold_run serves live cards first. The sweep took the oldest faces across all vehicles (65k folds, 300 a run), so the
-- 14k live card-cohort cards (asks plus open auction lots) could stay stale for many hours, and open auction lots are not in
-- classified_asks_live, so no signal ever reached them and the visibility test deleted their faces when the sweep got to them.
-- Queue order now: -2 live cards with no fold; -1 live cards whose asks or claims fold is newer than the face; 1-2 the existing
-- signals and fill; 3 the oldest live faces; 4 the oldest of everything else. The sweep (p_sweep) is split between 3 and 4, so the
-- run does no more folding than before. The live set is built once per run into a temp table (about 0.1-0.3 s).
-- assay_card_face_live_folds() raises when more than 50 live cards have no fold, or more than 500 were folded over 6 hours ago.
-- It runs inside the existing hourly cron-notice-risk-watch (no new cron).
-- Tables touched: none. Functions: replaced card_face_fold_run; new assay_card_face_live_folds.
BEGIN;
CREATE OR REPLACE FUNCTION public.card_face_fold_run(p_batch integer DEFAULT 1000, p_sweep integer DEFAULT 300, p_fill integer DEFAULT 3000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  st public.card_face_fold_state;
  t0 timestamptz := clock_timestamp();
  budget interval := interval '25 seconds';
  b integer := greatest(1, least(p_batch, 5000));
  chunk uuid[];
  vis uuid[];
  n_sig integer;
  n_fill integer;
  n_due integer;
  n_up integer := 0;
  n_drop integer := 0;
  k integer;
  fill_min timestamptz;
  fill_floor timestamptz;
  fill_done boolean := true;
  asks_max timestamptz;
  sig_done boolean := true;
  done uuid[] := '{}';
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_face_fold_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_face_fold_state WHERE id FOR UPDATE;

  CREATE TEMP TABLE IF NOT EXISTS _face_due (
    vehicle_id uuid PRIMARY KEY, pri smallint NOT NULL, seen_at timestamptz) ON COMMIT DROP;
  TRUNCATE _face_due;

  -- The live cards: every vehicle in the card cohort of the last 48 hours (asks and open auction lots). Built once per run.
  CREATE TEMP TABLE IF NOT EXISTS _face_live (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _face_live;
  INSERT INTO _face_live SELECT DISTINCT c.vehicle_id FROM public.vehicle_card_cohort c
   WHERE c.as_of > now() - interval '48 hours';

  -- Priority -2: live cards with no face yet (an open auction lot is not in classified_asks_live, so no signal reaches it).
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT l.vehicle_id, -2 FROM _face_live l
   WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_card_face_fold d WHERE d.vehicle_id = l.vehicle_id)
   LIMIT b
  ON CONFLICT DO NOTHING;

  -- Priority -1: live cards whose source moved after the face was written (the asks fold or the claims fold is newer).
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT l.vehicle_id, -1 FROM _face_live l
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id
   WHERE EXISTS (SELECT 1 FROM public.classified_asks_live a WHERE a.vehicle_id = l.vehicle_id AND a.folded_at > d.folded_at)
      OR EXISTS (SELECT 1 FROM public.vehicle_card_claims k WHERE k.vehicle_id = l.vehicle_id AND k.folded_at > d.folded_at)
   LIMIT b
  ON CONFLICT DO NOTHING;

  -- Signals, always processed: asks the board refolded since this fold wrote them (or not yet folded), oldest refold
  -- first; a 10-minute overlap covers a refold that committed after its folded_at.
  WITH s AS (
    SELECT a.vehicle_id, a.folded_at
      FROM public.classified_asks_live a
      LEFT JOIN public.vehicle_card_face_fold d ON d.vehicle_id = a.vehicle_id
     WHERE a.folded_at > st.asks_at - interval '10 minutes'
       AND (d.vehicle_id IS NULL OR a.folded_at > d.folded_at)
     ORDER BY a.folded_at
     LIMIT b
  ), ins AS (
    INSERT INTO _face_due (vehicle_id, pri) SELECT vehicle_id, 1 FROM s ON CONFLICT DO NOTHING RETURNING 1
  )
  SELECT CASE WHEN count(*) = b THEN max(s.folded_at) END INTO asks_max FROM s;

  -- claims that changed since the face was written, or left the claims fold
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT k.vehicle_id, 1 FROM public.vehicle_card_claims k
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = k.vehicle_id
   WHERE k.folded_at > d.folded_at
   ORDER BY k.folded_at
   LIMIT b
  ON CONFLICT DO NOTHING;
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT d.vehicle_id, 1 FROM public.vehicle_card_face_fold d
   WHERE d.claim_observation_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_card_claims k
                      WHERE k.vehicle_id = d.vehicle_id AND k.observation_id = d.claim_observation_id)
   LIMIT b
  ON CONFLICT DO NOTHING;
  -- new events ("seen")
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT DISTINCT e.vehicle_id, 1::smallint FROM public.vehicle_events e
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = e.vehicle_id
   WHERE e.created_at > st.events_at - interval '10 minutes'
     AND e.created_at > d.folded_at - interval '2 minutes'
   LIMIT b
  ON CONFLICT DO NOTHING;
  SELECT count(*) INTO n_sig FROM _face_due;

  -- The fill: the board newest seen first, until every ask has had a face.
  IF st.filled_at IS NULL THEN
    -- n_fill counts the candidates, not the rows the insert kept: a candidate that is also a signal stays a signal.
    WITH f AS (
      SELECT a.vehicle_id, a.seen_at FROM public.classified_asks_live a
       WHERE a.seen_at < st.fill_cursor
       ORDER BY a.seen_at DESC
       LIMIT greatest(1, least(p_fill, 10000))
    ), ins AS (
      INSERT INTO _face_due (vehicle_id, pri, seen_at)
      SELECT f.vehicle_id, 2, f.seen_at FROM f
      ON CONFLICT DO NOTHING
      RETURNING 1
    )
    SELECT count(*), min(f.seen_at) INTO n_fill, fill_floor FROM f;
  END IF;

  -- The sweep: the oldest live faces first (priority 3), then the oldest faces of everything else (priority 4), rewritten
  -- whatever moved. p_sweep caps the two together, so the sweep does no more work than before.
  CREATE TEMP TABLE IF NOT EXISTS _face_sweep (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _face_sweep;
  INSERT INTO _face_sweep
  SELECT d.vehicle_id FROM public.vehicle_card_face_fold d
    JOIN _face_live l ON l.vehicle_id = d.vehicle_id
   ORDER BY d.folded_at LIMIT greatest(0, p_sweep);
  INSERT INTO _face_due (vehicle_id, pri) SELECT vehicle_id, 3 FROM _face_sweep ON CONFLICT DO NOTHING;
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT d.vehicle_id, 4 FROM public.vehicle_card_face_fold d
   ORDER BY d.folded_at LIMIT greatest(0, p_sweep - (SELECT count(*) FROM _face_sweep)::integer)
  ON CONFLICT DO NOTHING;
  SELECT count(*) INTO n_due FROM _face_due;

  FOR chunk IN
    SELECT array_agg(vehicle_id ORDER BY rn)
      FROM (SELECT vehicle_id, row_number() OVER (ORDER BY pri, seen_at DESC NULLS LAST, vehicle_id) AS rn,
                   pri
              FROM _face_due) x
     GROUP BY (rn - 1) / 200
     ORDER BY min(rn)
  LOOP
    -- Every chunk stops at the budget (a burst of signals, such as a claims re-walk, spreads over runs). An unfinished
    -- signal keeps the watermarks where they were; the overlap and the folded_at comparisons make the rescan exact.
    IF clock_timestamp() - t0 > budget THEN
      fill_done := false;
      sig_done := NOT EXISTS (SELECT 1 FROM _face_due d WHERE d.pri = 1 AND NOT (d.vehicle_id = ANY (done)));
      EXIT;
    END IF;

    vis := ARRAY(
      SELECT v.id FROM public.vehicles v
       WHERE v.id = ANY (chunk)
         AND v.is_public IS TRUE AND v.deleted_at IS NULL
         AND public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)
         AND (EXISTS (SELECT 1 FROM public.classified_asks_live a WHERE a.vehicle_id = v.id)
              OR EXISTS (SELECT 1 FROM _face_live l WHERE l.vehicle_id = v.id)));

    DELETE FROM public.vehicle_card_face_fold d
     WHERE d.vehicle_id = ANY (chunk) AND NOT (d.vehicle_id = ANY (vis));
    GET DIAGNOSTICS k = ROW_COUNT;
    n_drop := n_drop + k;

    INSERT INTO public.vehicle_card_face_fold AS d (
      vehicle_id, headline_value, headline_label, headline_basis, horsepower, torque, stats, "trim", body, photos, seen,
      vin_present, vin_confidence, card_make_key, card_model_key, card_n, cylinders, condition, engine_text,
      title_status, fuel, interior, claim_observation_id, claim_url, claim_at, claim_trust, seller_type, folded_at)
    SELECT l.vehicle_id, l.headline_value, l.headline_label, l.headline_basis, l.horsepower, l.torque, l.stats, l."trim",
           l.body, l.photos, l.seen, l.vin_present, l.vin_confidence, cn.make_key, cn.model_key, cn.n, l.cylinders,
           l.condition, l.engine_text, l.title_status, l.fuel, l.interior, l.claim_observation_id, l.claim_url,
           l.claim_at, l.claim_trust, l.seller_type, now()
      FROM public.vehicle_card_face_live(vis) l
      LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = l.vehicle_id
    ON CONFLICT (vehicle_id) DO UPDATE
       SET headline_value = excluded.headline_value, headline_label = excluded.headline_label,
           headline_basis = excluded.headline_basis, horsepower = excluded.horsepower, torque = excluded.torque,
           stats = excluded.stats, "trim" = excluded."trim", body = excluded.body, photos = excluded.photos,
           seen = excluded.seen, vin_present = excluded.vin_present, vin_confidence = excluded.vin_confidence,
           card_make_key = excluded.card_make_key, card_model_key = excluded.card_model_key, card_n = excluded.card_n,
           cylinders = excluded.cylinders, condition = excluded.condition, engine_text = excluded.engine_text,
           title_status = excluded.title_status, fuel = excluded.fuel, interior = excluded.interior,
           claim_observation_id = excluded.claim_observation_id, claim_url = excluded.claim_url,
           claim_at = excluded.claim_at, claim_trust = excluded.claim_trust, seller_type = excluded.seller_type,
           folded_at = now();
    GET DIAGNOSTICS k = ROW_COUNT;
    n_up := n_up + k;
    done := done || chunk;

    SELECT least(fill_min, min(seen_at)) INTO fill_min FROM _face_due WHERE vehicle_id = ANY (chunk) AND pri = 2;
  END LOOP;

  -- A car that turned private or was deleted while this run read it: the trigger's delete could not see a row this run
  -- had not committed, so re-read what the run wrote.
  DELETE FROM public.vehicle_card_face_fold d
   WHERE d.vehicle_id = ANY (done)
     AND NOT EXISTS (SELECT 1 FROM public.vehicles v
                      WHERE v.id = d.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL);
  GET DIAGNOSTICS k = ROW_COUNT;
  n_drop := n_drop + k;

  UPDATE public.card_face_fold_state
     SET asks_at = CASE WHEN sig_done THEN coalesce(asks_max, t0) ELSE asks_at END,
         events_at = CASE WHEN sig_done THEN t0 ELSE events_at END,
         fill_cursor = CASE WHEN filled_at IS NOT NULL THEN fill_cursor
                            WHEN fill_done AND fill_floor IS NOT NULL THEN fill_floor
                            WHEN fill_min IS NOT NULL THEN fill_min ELSE fill_cursor END,
         filled_at = CASE WHEN filled_at IS NULL AND fill_done AND coalesce(n_fill, 0) < greatest(1, least(p_fill, 10000))
                          THEN now() ELSE filled_at END,
         folded = folded + n_up,
         dropped = dropped + n_drop,
         last_run_at = now(),
         last_run_ms = (extract(epoch FROM clock_timestamp() - t0) * 1000)::integer,
         last_due = n_due
   WHERE id;
  RETURN n_up;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assay_card_face_live_folds(
  p_max_missing integer DEFAULT 50,
  p_stale_after interval DEFAULT interval '6 hours',
  p_max_stale integer DEFAULT 500,
  p_raise boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_live integer; v_missing integer; v_stale integer; v_oldest timestamptz;
BEGIN
  -- Live cards = the card cohort of the last 48 hours. Missing = no face fold. Stale = the face was folded more than
  -- p_stale_after ago. Read-only; about 0.2 s.
  WITH live AS MATERIALIZED (
    SELECT DISTINCT c.vehicle_id FROM public.vehicle_card_cohort c WHERE c.as_of > now() - interval '48 hours'
  )
  SELECT count(*)::integer,
         count(*) FILTER (WHERE d.vehicle_id IS NULL)::integer,
         count(*) FILTER (WHERE d.folded_at < now() - p_stale_after)::integer,
         min(d.folded_at)
    INTO v_live, v_missing, v_stale, v_oldest
    FROM live l LEFT JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id;
  IF p_raise AND (v_missing > p_max_missing OR v_stale > p_max_stale) THEN
    RAISE EXCEPTION 'card face folds behind for live cards: % of % live cards have no fold (allowed %), % were folded more than % ago (allowed %; oldest fold %)',
      v_missing, v_live, p_max_missing, v_stale, p_stale_after, p_max_stale, v_oldest
      USING HINT = 'card_face_fold_run serves live cards first (missing, then source-changed, then oldest live); check its cron runs.';
  END IF;
  RETURN jsonb_build_object('status', CASE WHEN v_missing > p_max_missing OR v_stale > p_max_stale THEN 'behind' ELSE 'passed' END,
                            'live_cards', v_live, 'missing_fold', v_missing, 'stale', v_stale, 'oldest_fold', v_oldest,
                            'max_missing', p_max_missing, 'stale_after', p_stale_after::text, 'max_stale', p_max_stale, 'checked_at', now());
END $function$;

DO $cron$
DECLARE c text;
BEGIN
  SELECT command INTO c FROM cron.job WHERE jobname = 'cron-notice-risk-watch';
  IF c IS NULL THEN RAISE EXCEPTION 'cron-notice-risk-watch not found'; END IF;
  IF position('assay_card_face_live_folds' in c) = 0 THEN
    PERFORM cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'cron-notice-risk-watch'),
                           command := c || '; SELECT public.assay_card_face_live_folds()');
  END IF;
END
$cron$;
COMMIT;
