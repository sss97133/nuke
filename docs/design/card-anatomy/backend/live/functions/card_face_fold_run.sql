-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_face_fold_run(p_batch integer DEFAULT 1000, p_sweep integer DEFAULT 300, p_fill integer DEFAULT 3000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  st public.card_face_fold_state;
  t0 timestamptz := clock_timestamp();
  budget interval := interval '25 seconds';
  -- Rows one run may write before trimming sweep (raised from 450 to 1200 for 28k+ live cohort;
  -- 25s wall-clock budget still bounds every run between 200-row chunks).
  v_cap integer := 1200;
  v_must integer;
  v_stale_live integer;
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
  v_min_live_folded timestamptz;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_face_fold_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_face_fold_state WHERE id FOR UPDATE;

  CREATE TEMP TABLE IF NOT EXISTS _face_due (
    vehicle_id uuid PRIMARY KEY, pri smallint NOT NULL, seen_at timestamptz) ON COMMIT DROP;
  TRUNCATE _face_due;

  -- Single-pass scan (card_face_single_pass_v1):
  -- Materialize the 48h cohort once (~16k rows), then scan vehicle_card_face_fold and
  -- vehicle_card_claims ONCE each (instead of twice each) to populate both _face_live
  -- (with face_folded_at and claim_changed) and _face_claims_sig (changed/left claims).
  CREATE TEMP TABLE IF NOT EXISTS _face_cohort_48h (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _face_cohort_48h;
  INSERT INTO _face_cohort_48h
  SELECT DISTINCT c.vehicle_id
    FROM public.vehicle_card_cohort c
   WHERE c.as_of > now() - interval '48 hours';
  ANALYZE _face_cohort_48h;

  CREATE TEMP TABLE IF NOT EXISTS _face_live (
    vehicle_id uuid PRIMARY KEY, face_folded_at timestamptz, claim_changed boolean NOT NULL DEFAULT false) ON COMMIT DROP;
  TRUNCATE _face_live;

  CREATE TEMP TABLE IF NOT EXISTS _face_claims_sig (
    vehicle_id uuid, is_changed boolean, is_left boolean, k_folded_at timestamptz) ON COMMIT DROP;
  TRUNCATE _face_claims_sig;

  -- Watermarked claims signal (card_face_events_claims_opt_v3):
  -- Use idx_vehicle_card_claims_folded_at_cov to scan only claims folded since the last
  -- completed signal watermark (asks_at/events_at only advance when sig_done = true),
  -- avoiding full 57k x 155k hash joins on every tick.
  WITH recent_k AS MATERIALIZED (
    SELECT k.vehicle_id, k.folded_at
      FROM public.vehicle_card_claims k
     WHERE k.folded_at > least(st.asks_at, st.events_at) - interval '15 minutes'
  )
  INSERT INTO _face_claims_sig (vehicle_id, is_changed, is_left, k_folded_at)
  SELECT k.vehicle_id, true, false, k.folded_at
    FROM recent_k k
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = k.vehicle_id
   WHERE k.folded_at > d.folded_at;

  -- Watermarked claims removals (card_face_fold_claims_removals_v1):
  -- Read explicit deletion tombstones from vehicle_card_claims_removals instead of
  -- full-scanning all 52k claimed rows in vehicle_card_face_fold LEFT JOIN vehicle_card_claims.
  INSERT INTO _face_claims_sig (vehicle_id, is_changed, is_left, k_folded_at)
  SELECT r.vehicle_id, false, true, r.removed_at
    FROM public.vehicle_card_claims_removals r
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = r.vehicle_id
   WHERE r.removed_at > least(st.asks_at, st.events_at) - interval '15 minutes'
     AND d.claim_observation_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_card_claims k
                      WHERE k.vehicle_id = r.vehicle_id
                        AND k.observation_id = d.claim_observation_id);

  -- Single hash/index-only join (Wave 34B): vehicle_card_face_fold.vehicle_id is PK,
  -- so plain LEFT JOIN uses a single 1,926-buffer Index Only Scan instead of 27k LATERAL probes
  -- (80,746 buffers -> 1,926 buffers, -97.6% on the join); deduplicated _face_claims_sig avoids
  -- O(N*M) nested-loop scans on unindexed _face_claims_sig during claims bursts.
  INSERT INTO _face_live (vehicle_id, face_folded_at, claim_changed)
  SELECT c.vehicle_id, d.folded_at, (sc.vehicle_id IS NOT NULL)
    FROM _face_cohort_48h c
    LEFT JOIN public.vehicle_card_face_fold d ON d.vehicle_id = c.vehicle_id
    LEFT JOIN (
      SELECT DISTINCT s.vehicle_id
        FROM _face_claims_sig s
       WHERE s.is_changed
    ) sc ON sc.vehicle_id = c.vehicle_id;
  ANALYZE _face_live;

  -- Priority -2: live cards with no face yet (an open auction lot is not in classified_asks_live, so no signal reaches it).
  -- Only public, non-deleted vehicles can hold a vehicle_card_face_fold row; filtering here via idx_vehicles_id_public_active
  -- stops merged/soft-deleted cohort rows from filling LIMIT b, starving real live cards, and wasting 5 chunks/tick.
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT l.vehicle_id, -2
    FROM _face_live l
   WHERE l.face_folded_at IS NULL
     AND EXISTS (
       SELECT 1 FROM public.vehicles v
        WHERE v.id = l.vehicle_id
          AND v.is_public = true
          AND v.deleted_at IS NULL
          AND v.merged_into_vehicle_id IS NULL
     )
   LIMIT b
  ON CONFLICT DO NOTHING;

  SELECT min(face_folded_at) INTO v_min_live_folded FROM _face_live WHERE face_folded_at IS NOT NULL;

  -- Priority -1: live cards whose source moved after the face was written (the asks fold or the claims fold is newer).
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT vehicle_id, -1 FROM (
    SELECT l.vehicle_id
      FROM _face_live l
     WHERE l.face_folded_at IS NOT NULL AND l.claim_changed
    UNION
    SELECT l.vehicle_id
      FROM _face_live l
      JOIN public.classified_asks_live a ON a.vehicle_id = l.vehicle_id
     WHERE l.face_folded_at IS NOT NULL
       AND v_min_live_folded IS NOT NULL
       -- W82B: Watermark Priority -1 asks scan to avoid re-scanning 15h+ (35k+ rows) of classified_asks_live on every tick;
       -- Signals already processes every ask refold since st.asks_at - 10m and advances st.asks_at only when sig_done = true.
       AND a.folded_at > greatest(v_min_live_folded, least(st.asks_at, st.events_at) - interval '15 minutes')
       AND a.folded_at > l.face_folded_at
  ) u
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

  -- Claims that changed since the face was written, or left the claims fold (populated during the single pass above).
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT vehicle_id, 1 FROM (
    (SELECT vehicle_id FROM _face_claims_sig WHERE is_changed ORDER BY k_folded_at LIMIT b)
    UNION
    (SELECT vehicle_id FROM _face_claims_sig WHERE is_left LIMIT b)
  ) u
  ON CONFLICT DO NOTHING;

  -- new events ("seen"): drive from idx_vehicle_events_created via a materialized CTE so
  -- Postgres never chooses a 155k-row nested loop over vehicle_card_face_fold into vehicle_events.
  INSERT INTO _face_due (vehicle_id, pri)
  WITH recent_ev AS MATERIALIZED (
    SELECT e.vehicle_id, max(e.created_at) AS max_created_at
      FROM public.vehicle_events e
     WHERE e.created_at > st.events_at - interval '10 minutes'
     GROUP BY e.vehicle_id
  )
  SELECT r.vehicle_id, 1::smallint
    FROM recent_ev r
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = r.vehicle_id
   WHERE r.max_created_at > d.folded_at - interval '2 minutes'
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
  SELECT count(*) INTO v_stale_live FROM _face_live l
   WHERE l.face_folded_at IS NOT NULL AND l.face_folded_at < now() - interval '20 hours';
  -- Guarantee up to p_sweep oldest live cards whenever >20h stale live cards exist,
  -- so non-live pri=1 signal bursts cannot starve the 28k+ live cohort past the 24h assay.
  v_sweep := greatest(
    CASE WHEN v_stale_live > 0 THEN least(p_sweep, v_stale_live) ELSE 50 END,
    least(p_sweep, v_cap - v_must)
  );
  CREATE TEMP TABLE IF NOT EXISTS _face_sweep (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _face_sweep;
  -- W72C: Only sweep live faces older than 18h (48h cohort is ~30k rows; assay_card_face_live_folds SLA is 24h).
  -- Previously swept 300 live rows/tick (43.2k/day) even when oldest live face was ~12.5h old, burning ~500k+ disk reads/day.
  INSERT INTO _face_sweep
  SELECT l.vehicle_id FROM _face_live l
   WHERE l.face_folded_at IS NOT NULL
     AND l.face_folded_at < now() - interval '18 hours'
   ORDER BY l.face_folded_at LIMIT greatest(0, v_sweep);
  -- Stale (>20h) live cards run at pri=0 (ahead of non-live pri=1 signals, behind pri=-2/-1 live missing/changed)
  -- so a large signal burst never pushes stale live cards past the 25s budget.
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT s.vehicle_id, CASE WHEN l.face_folded_at < now() - interval '20 hours' THEN 0 ELSE 3 END
    FROM _face_sweep s
    JOIN _face_live l ON l.vehicle_id = s.vehicle_id
  ON CONFLICT DO NOTHING;
  -- W72C: Cap non-live background sweep to 50/tick and only rows >24h old so idle ticks don't churn 300 non-live rows/10m.
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT d.vehicle_id, 4 FROM public.vehicle_card_face_fold d
   WHERE d.folded_at < now() - interval '24 hours'
   ORDER BY d.folded_at LIMIT least(50, greatest(0, v_sweep - (SELECT count(*) FROM _face_sweep)::integer))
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
         AND v.is_public = true AND v.deleted_at IS NULL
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
           l.body, l.photos, l.seen, l.vin_present, l.vin_confidence, l.card_make_key, l.card_model_key, l.card_n, l.cylinders,
           l.condition, l.engine_text, l.title_status, l.fuel, l.interior, l.claim_observation_id, l.claim_url,
           l.claim_at, l.claim_trust, l.seller_type, now()
      FROM public.vehicle_card_face_fold_compute(vis) l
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
                      WHERE v.id = d.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL);
  GET DIAGNOSTICS k = ROW_COUNT;
  n_drop := n_drop + k;

  IF sig_done THEN
    DELETE FROM public.vehicle_card_claims_removals
     WHERE removed_at < least(st.asks_at, st.events_at) - interval '24 hours';
  END IF;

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
$function$
