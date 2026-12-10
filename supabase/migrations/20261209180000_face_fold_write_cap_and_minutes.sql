-- Cron busy time back under 0.8 cores (2026-12-09). Two changes to the card-face fold, both measured.
--
-- ROWS A RUN. Since #4612 (09:41Z) a run writes more rows: median 576, mean 617, up to 955, against p50 404, p75 443, p90 484
-- before (vehicle_card_face_fold.folded_at, one stamp per run). Runs took a median 20 s against 4.3 s. The sweep took 300 on top of
-- every signal; now the sweep takes what v_cap (450, the old p90) leaves after the must-do tiers (missing, changed, signals,
-- fill), never fewer than 50. The queue order, the watermarks and the 25 s budget are unchanged. Live cards were all under 1.7 h
-- old when measured; the assay allows 6 h.
-- SCHEDULE. 1-59/10 puts a run on :01 and :11/:31/:41 with vehicle-labor-appraisal-seed, pricing-v2-score and
-- derive-work-sessions-due. 4-59/10 (:04 :14 :24 :34 :44 :54) overlaps 124 s an hour of other jobs, 1-59/10 about 258 s (12 h of
-- cron.job_run_details, runs over 5 s, 2026-12-09).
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
  -- Rows one run may write, the level before the live-first tiers (p50 404, p75 443, p90 484 rows a run, 2026-12-08/09).
  v_cap integer := 450;
  v_must integer;
  v_sweep integer;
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
  -- whatever moved. p_sweep caps the two together; v_cap caps the run: the sweep takes what the signals, the missing and the
  -- changed faces leave of v_cap, never fewer than 50 (so the oldest faces still move and the stale assay holds).
  SELECT count(*) INTO v_must FROM _face_due;
  v_sweep := greatest(50, least(p_sweep, v_cap - v_must));
  CREATE TEMP TABLE IF NOT EXISTS _face_sweep (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _face_sweep;
  INSERT INTO _face_sweep
  SELECT d.vehicle_id FROM public.vehicle_card_face_fold d
    JOIN _face_live l ON l.vehicle_id = d.vehicle_id
   ORDER BY d.folded_at LIMIT greatest(0, v_sweep);
  INSERT INTO _face_due (vehicle_id, pri) SELECT vehicle_id, 3 FROM _face_sweep ON CONFLICT DO NOTHING;
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT d.vehicle_id, 4 FROM public.vehicle_card_face_fold d
   ORDER BY d.folded_at LIMIT greatest(0, v_sweep - (SELECT count(*) FROM _face_sweep)::integer)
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

SELECT cron.alter_job(job_id := j.jobid, schedule := '4-59/10 * * * *') FROM cron.job j WHERE j.jobname = 'card-face-fold';
COMMIT;
