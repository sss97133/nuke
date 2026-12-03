-- Card faces read in one index lookup per car. vehicle_card_face read the wide vehicles row, counted vehicle_events and
-- probed vehicle_card_numbers for each id: 585 cold page reads for the newest 200 asks, 334 ms with the disk quiet and
-- 2.1-8.9 s while it was saturated (EXPLAIN ANALYZE as anon, 2026-12-03, offsets 3000/5000/11000/17000 of
-- classified_asks_live by seen_at; anon HTTP 825 ms cold, 407 ms warm). The page set it touched (vehicles 2.4 GB,
-- vehicle_events 1.5 GB) can't stay in a 2 GB cache, so every feed page paid the disk.
--
--   vehicle_card_face_live  today's face, unchanged (the one definition of the face).
--   vehicle_card_face_fold  its output for every car on the ask board (classified_asks_live, ~48k), one ~1 kB row per car,
--                           plus the card-number keys (n, make_key, model_key) so the "caught" gate and the family total
--                           stay live. Holds only cars every reader may see (is_public, not deleted, publicly readable),
--                           so its rows are the same face for anon and for an owner.
--   card_face_fold_state    the writer's watermarks and its fill cursor.
--   vehicle_card_face       same signature and output: fold rows for ids it holds (the frame, the caught gate and the
--                           family total computed live from the small rule tables), vehicle_card_face_live for the rest.
-- Job card-face-fold (every 5 minutes, 1-59/5): card_face_fold_run(1000, 300) refreshes, 200 cars per chunk, each source
-- bounded at 1,000 and every chunk stopped at a 25 s budget (watermarks hold until every signal is done),
--   1. the fill: board asks by seen_at, newest first, until every ask has a face (~48 runs at 1,000);
--   2. asks the board refolded since this fold wrote them (classified_asks_live.folded_at, its index);
--   3. cars whose claims changed or left the claims fold (vehicle_card_claims.folded_at, observation id);
--   4. cars with new vehicle_events (idx_vehicle_events_created; ~2 a minute) so "seen" counts stay exact;
--   5. the 300 oldest fold rows (each row is rewritten about every 13 h even if no signal moved: a vehicles column edit
--      with no listing change is that stale at worst; the card-number keys, assigned by card-numbers, ride this too).
-- A car that leaves the board leaves the fold when swept. A car that turns private or deleted leaves at once:
-- trg_card_face_fold_forget on vehicles (AFTER UPDATE OF is_public, deleted_at when a public, undeleted car stops being
-- one; AFTER DELETE of a public car), and each run re-reads is_public/deleted_at for the rows it wrote (a flip that
-- committed while the run held its rows uncommitted).

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), f AS (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), v AS (
    SELECT v.id, v.year, v.horsepower, v.torque, v.engine_liters, v.engine_size, v.transmission, v.drivetrain,
           v.mileage, v.color, v.interior_color, v.body_style, v.weight_lbs, v.trim, v.canonical_body_style,
           v.fuel_type, v.title_status, v.vin, v.vin_confidence, v.image_count,
           -- the displacement the row's own engine text names ("5.7L V8" -> 5.7; "350 V8" -> 350 CI), same rules as the listing's
           public.card_listing_engine_phrase(v.engine_size, v.model) AS rowp,
           (hashtext(v.id::text)::bigint & 2147483647) AS h
      FROM public.vehicles v
      JOIN ids ON ids.id = v.id
     WHERE v.deleted_at IS NULL
  ), caught AS (
    SELECT caught_up_at IS NOT NULL AS ok FROM public.card_number_state WHERE id
  ), ev AS (
    SELECT e.vehicle_id, count(*)::int AS n
      FROM public.vehicle_events e JOIN ids ON ids.id = e.vehicle_id
     GROUP BY 1
  )
  SELECT v.id,
         fr.key, fr.name, fr.rule,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN substring(v.rowp->>'phrase' FROM '^([2-4][0-9]{2})')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN substring(k.engine_text FROM '^([2-4][0-9]{2})')
              WHEN k.engine_text_liters > 0 THEN to_char(k.engine_text_liters, 'FM90.0')
              WHEN k.cylinders > 0 THEN k.cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN k.engine_text_liters > 0 THEN 'L'
              WHEN k.cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN k.engine_text_liters > 0 THEN 'listing.engine_text'
              WHEN k.cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis)
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), k.engine_text,
                                          CASE WHEN k.cylinders > 0 THEN k.cylinders || ' cyl' END),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN k.engine_text IS NOT NULL THEN 'engine_text' ELSE 'cylinders' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'record' ELSE 'listing' END),
                   (2, 'Trans',  nullif(btrim(v.transmission), ''), 'transmission', 'record'),
                   (3, 'Drive',  nullif(btrim(v.drivetrain), ''), 'drivetrain', 'record'),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END, 'mileage', 'record'),
                   (5, 'Title',  nullif(btrim(v.title_status), ''), 'title_status', 'record'),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record'),
                   (7, 'Cond',   k.condition, 'condition', 'listing'),
                   (8, 'Inside', nullif(btrim(v.interior_color), ''), 'interior_color', 'record'),
                   (9, 'Fuel',   nullif(btrim(v.fuel_type), ''), 'fuel_type', 'record'),
                   (10, 'Body',  nullif(btrim(v.body_style), ''), 'body_style', 'record'),
                   (11, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END,
                        'weight_lbs', 'record')
                 ) AS t(ord, label, value, field, basis)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 8
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         k.cylinders::int, k.condition, k.engine_text, nullif(btrim(v.title_status), ''), nullif(btrim(v.fuel_type), ''),
         nullif(btrim(v.interior_color), ''),
         k.observation_id, k.source_url, k.observed_at, k.trust
    FROM v
    LEFT JOIN public.vehicle_card_claims k ON k.vehicle_id = v.id
    LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = v.id
    LEFT JOIN public.card_number_families cf ON cf.make_key = cn.make_key AND cf.model_key = cn.model_key
    LEFT JOIN ev ON ev.vehicle_id = v.id
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
$function$;


COMMENT ON FUNCTION public.vehicle_card_face_live(uuid[]) IS
  'The card face computed from the vehicle row, its events and the claim and number folds (the one definition of the face). vehicle_card_face serves it for ids the face fold does not hold; card_face_fold_run folds its output. At most 200 ids.';
GRANT EXECUTE ON FUNCTION public.vehicle_card_face_live(uuid[]) TO anon, authenticated, service_role;

-- guardrail-allow(center-key-fk): vehicle_card_face_fold.vehicle_id: a derived cache of the face; an FK to vehicles would take a FOR KEY SHARE lock on a vehicles row per fold write (dirtying hot vehicles pages); trg_card_face_fold_forget_delete removes the row when the car is deleted
-- guardrail-allow(center-key-fk): vehicle_card_face_fold.claim_observation_id: a copy of vehicle_card_claims.observation_id (that fold holds the FK); the writer's recheck drops it when the claim leaves
CREATE TABLE IF NOT EXISTS public.vehicle_card_face_fold (
  vehicle_id uuid PRIMARY KEY,
  headline_value text,
  headline_label text,
  headline_basis text,
  horsepower integer,
  torque integer,
  stats jsonb NOT NULL,
  "trim" text,
  body text,
  photos integer NOT NULL,
  seen integer NOT NULL,
  vin_present boolean NOT NULL,
  vin_confidence integer,
  card_make_key text,
  card_model_key text,
  card_n integer,
  cylinders integer,
  condition text,
  engine_text text,
  title_status text,
  fuel text,
  interior text,
  claim_observation_id uuid,
  claim_url text,
  claim_at timestamptz,
  claim_trust numeric,
  folded_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_card_face_fold IS
  'Fold: vehicle_card_face_live output for each publicly readable car on the ask board (classified_asks_live), plus its card-number keys, so vehicle_card_face reads one narrow row per car. Holds no private, deleted or off-board car. Writer: card_face_fold_run() (job card-face-fold); trg_card_face_fold_forget removes a car the moment it stops being public. Reader: vehicle_card_face.';
CREATE INDEX IF NOT EXISTS vehicle_card_face_fold_folded ON public.vehicle_card_face_fold (folded_at);
CREATE INDEX IF NOT EXISTS vehicle_card_face_fold_claimed ON public.vehicle_card_face_fold (vehicle_id, claim_observation_id)
  WHERE claim_observation_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.card_face_fold_state (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  asks_at timestamptz NOT NULL,
  events_at timestamptz NOT NULL,
  fill_cursor timestamptz NOT NULL DEFAULT 'infinity',
  filled_at timestamptz,
  folded bigint NOT NULL DEFAULT 0,
  dropped bigint NOT NULL DEFAULT 0,
  last_run_at timestamptz,
  last_run_ms integer,
  last_due integer
);
COMMENT ON TABLE public.card_face_fold_state IS
  'The card-face-fold job''s watermarks (classified_asks_live.folded_at, vehicle_events.created_at), its newest-first fill cursor over the ask board (seen_at) and its counters. Writer: card_face_fold_run().';
INSERT INTO public.card_face_fold_state (id, asks_at, events_at) VALUES (true, now(), now()) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.vehicle_card_face_fold ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_face_fold_state ENABLE ROW LEVEL SECURITY;
DO $pol$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'vehicle_card_face_fold' AND policyname = 'vehicle_card_face_fold_read') THEN
    CREATE POLICY vehicle_card_face_fold_read ON public.vehicle_card_face_fold FOR SELECT USING (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'card_face_fold_state' AND policyname = 'card_face_fold_state_read') THEN
    CREATE POLICY card_face_fold_state_read ON public.card_face_fold_state FOR SELECT USING (true);
  END IF;
END $pol$;
GRANT SELECT ON public.vehicle_card_face_fold, public.card_face_fold_state TO anon, authenticated;
GRANT ALL ON public.vehicle_card_face_fold, public.card_face_fold_state TO service_role;

CREATE OR REPLACE FUNCTION public.card_face_fold_run(p_batch integer DEFAULT 1000, p_sweep integer DEFAULT 300)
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
    INSERT INTO _face_due (vehicle_id, pri, seen_at)
    SELECT a.vehicle_id, 2, a.seen_at FROM public.classified_asks_live a
     WHERE a.seen_at < st.fill_cursor
     ORDER BY a.seen_at DESC
     LIMIT b
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n_fill = ROW_COUNT;
  END IF;

  -- The sweep: the oldest faces, rewritten whatever moved.
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT d.vehicle_id, 3 FROM public.vehicle_card_face_fold d ORDER BY d.folded_at LIMIT greatest(0, p_sweep)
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
         AND EXISTS (SELECT 1 FROM public.classified_asks_live a WHERE a.vehicle_id = v.id));

    DELETE FROM public.vehicle_card_face_fold d
     WHERE d.vehicle_id = ANY (chunk) AND NOT (d.vehicle_id = ANY (vis));
    GET DIAGNOSTICS k = ROW_COUNT;
    n_drop := n_drop + k;

    INSERT INTO public.vehicle_card_face_fold AS d (
      vehicle_id, headline_value, headline_label, headline_basis, horsepower, torque, stats, "trim", body, photos, seen,
      vin_present, vin_confidence, card_make_key, card_model_key, card_n, cylinders, condition, engine_text,
      title_status, fuel, interior, claim_observation_id, claim_url, claim_at, claim_trust, folded_at)
    SELECT l.vehicle_id, l.headline_value, l.headline_label, l.headline_basis, l.horsepower, l.torque, l.stats, l."trim",
           l.body, l.photos, l.seen, l.vin_present, l.vin_confidence, cn.make_key, cn.model_key, cn.n, l.cylinders,
           l.condition, l.engine_text, l.title_status, l.fuel, l.interior, l.claim_observation_id, l.claim_url,
           l.claim_at, l.claim_trust, now()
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
           claim_at = excluded.claim_at, claim_trust = excluded.claim_trust, folded_at = now();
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
         fill_cursor = CASE WHEN filled_at IS NULL AND fill_min IS NOT NULL THEN fill_min ELSE fill_cursor END,
         filled_at = CASE WHEN filled_at IS NULL AND fill_done AND coalesce(n_fill, 0) < b THEN now() ELSE filled_at END,
         folded = folded + n_up,
         dropped = dropped + n_drop,
         last_run_at = now(),
         last_run_ms = (extract(epoch FROM clock_timestamp() - t0) * 1000)::integer,
         last_due = n_due
   WHERE id;
  RETURN n_up;
END;
$function$;
REVOKE ALL ON FUNCTION public.card_face_fold_run(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_face_fold_run(integer, integer) TO service_role;
COMMENT ON FUNCTION public.card_face_fold_run(integer, integer) IS
  'Writer of vehicle_card_face_fold: refolds asks the board refolded, cars whose claims or events changed, the newest-first fill of the board (p_batch) and the p_sweep oldest faces, 200 cars a chunk, through vehicle_card_face_live. Publicly readable board cars only. Job card-face-fold.';

-- A car that stops being publicly readable leaves the fold at once (the fold holds nothing anon may not read).
CREATE OR REPLACE FUNCTION public.card_face_fold_forget()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  DELETE FROM public.vehicle_card_face_fold WHERE vehicle_id = OLD.id;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.card_face_fold_forget() FROM PUBLIC, anon, authenticated;

DO $trg$
BEGIN
  -- vehicles is hot: short lock waits, retried (20 x (0.4 s + 1 s) stays inside the 30 s statement timeout).
  PERFORM set_config('lock_timeout', '400ms', true);
  FOR i IN 1..20 LOOP
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicles'::regclass AND tgname = 'trg_card_face_fold_forget') THEN
        EXECUTE $d$CREATE TRIGGER trg_card_face_fold_forget
          AFTER UPDATE OF is_public, deleted_at ON public.vehicles
          FOR EACH ROW
          WHEN (OLD.is_public IS TRUE AND OLD.deleted_at IS NULL
                AND NOT (NEW.is_public IS TRUE AND NEW.deleted_at IS NULL))
          EXECUTE FUNCTION public.card_face_fold_forget()$d$;
      END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicles'::regclass AND tgname = 'trg_card_face_fold_forget_delete') THEN
        EXECUTE $d$CREATE TRIGGER trg_card_face_fold_forget_delete
          AFTER DELETE ON public.vehicles
          FOR EACH ROW
          WHEN (OLD.is_public IS TRUE)
          EXECUTE FUNCTION public.card_face_fold_forget()$d$;
      END IF;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $trg$;

CREATE OR REPLACE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), hit AS (
    SELECT d.* FROM ids JOIN public.vehicle_card_face_fold d ON d.vehicle_id = ids.id
  ), f AS (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), caught AS (
    SELECT caught_up_at IS NOT NULL AS ok FROM public.card_number_state WHERE id
  )
  SELECT d.vehicle_id, fr.key, fr.name, fr.rule,
         d.headline_value, d.headline_label, d.headline_basis, d.horsepower, d.torque, d.stats, d."trim", d.body,
         d.photos, d.seen, d.vin_present, d.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN d.card_n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         d.cylinders, d.condition, d.engine_text, d.title_status, d.fuel, d.interior,
         d.claim_observation_id, d.claim_url, d.claim_at, d.claim_trust
    FROM hit d
    LEFT JOIN public.card_number_families cf ON cf.make_key = d.card_make_key AND cf.model_key = d.card_model_key
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f
       WHERE f.upto > (hashtext(d.vehicle_id::text)::bigint & 2147483647) % f.total
       ORDER BY f.upto LIMIT 1
    ) fr ON true
  UNION ALL
  SELECT l.*
    FROM (SELECT array_agg(ids.id) AS a FROM ids
           WHERE NOT EXISTS (SELECT 1 FROM hit WHERE hit.vehicle_id = ids.id)
          HAVING count(*) > 0) m
   CROSS JOIN LATERAL public.vehicle_card_face_live(m.a) l;
$function$;
COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card (see vehicle_card_face_live for every field): the folded face (vehicle_card_face_fold) for board cars, the live face for the rest; the frame (card_frames), the number gate (card_number_state) and the family total stay live. At most 200 ids.';
GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;

DO $sched$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'card-face-fold') THEN
    PERFORM cron.schedule('card-face-fold', '1-59/5 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_face_fold_run(1000, 300)$c$);
  END IF;
END $sched$;
