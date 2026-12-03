-- The card prints what the listing says. A classified listing (Craigslist, extraction html_parse) states keyed attributes
-- the vehicle row has no column for: the cylinder count (seller's pick, 1-16) and the condition (new, like new, excellent,
-- good, fair, salvage). They are already testimony: keys of the listing observation's structured_data. Its text often
-- names the engine ("4.3 L V6", "350 V8", "5.9L"): card_listing_engine_phrase() quotes that phrase when the text names
-- one displacement only (every phrase within 0.15 L; a swap story naming two engines quotes none), with a unit or a
-- configuration beside the number, so "5.0 rating", "8.5 out of 10" and "2.1 cu ft" are never read as engines, and a
-- three-digit number that is the model's own ("F-350 V8", "LS 400 V8") is never cubic inches. Over the 2,483-car ask
-- board (2026-12-03) it quoted 597 listings, 516 of them cars with no engine on the row; the 3-digit quotes were
-- reviewed against year, make and model and read as engines (350ci C10, 429 V8 Galaxie, 389 V8 LeMans, ...).
-- This fold copies the claims, with the observation that states them, so the card can print each one cited without
-- reading vehicle_observations (an RLS read of 200 cars' listings as anon took 2-6.6 s cold, 33-49 ms warm, measured
-- 2026-12-03). A quote is the seller's words, printed as such; it never reaches vehicles.engine_size.
--
--   vehicle_card_claims  one row per vehicle: the newest listing observation that states a cylinder count or a condition,
--                        those two claims, and its citation (observation id, URL, observed_at, the observation's trust).
--                        Claims stay claims: the card labels them the seller's.
--   card_claim_state     the walk's watermark over vehicle_observations (kind listing, by ingested_at, id).
-- Job card-claims (every 2 minutes): card_claims_run(5000) walks the next 5,000 listing observations past the watermark
-- (idx_observations_kind_time; 2,000 cold rows read in 1.2 s, about 5% html_parse, measured 2026-12-03) and folds the
-- html_parse ones. The walk starts 4 days back (~120k listing observations, about 50 minutes of runs), which covers the
-- 72-hour board; steady state is ~30k listing observations a day, ~40 a run. The cadence is gentle on purpose: a
-- per-minute catch-up fold on card-numbers competed with the feed for disk on 2026-12-03 (#4358).
-- Observations matching an active private shape (vehicle_observation_private_shapes) or superseded are skipped.
--
-- vehicle_card_face reads the fold and gains: the headline falls back to the cylinder count before the year; stats carry
-- up to eight specs, each with the field it reads and its basis (record = the vehicle row, listing = this fold); and the
-- claim's citation, so a tapped zone shows its source without another read.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.vehicle_card_claims (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  observation_id uuid NOT NULL REFERENCES public.vehicle_observations(id) ON DELETE CASCADE,
  source_url text,
  observed_at timestamptz NOT NULL,
  trust numeric,
  cylinders smallint CHECK (cylinders BETWEEN 1 AND 16),
  condition text CHECK (condition IN ('new', 'like new', 'excellent', 'good', 'fair', 'salvage')),
  engine_text text CHECK (length(engine_text) BETWEEN 2 AND 40),
  engine_text_liters numeric(3,1) CHECK (engine_text_liters BETWEEN 0.5 AND 9.9),
  folded_at timestamptz NOT NULL DEFAULT now(),
  checked_at timestamptz,
  CHECK (cylinders IS NOT NULL OR condition IS NOT NULL OR engine_text IS NOT NULL),
  CHECK ((engine_text IS NULL) = (engine_text_liters IS NULL))
);
COMMENT ON TABLE public.vehicle_card_claims IS
  'Fold: the newest classified listing observation (html_parse) that states a cylinder count or condition for a vehicle, those claims (the seller''s), and its citation. Writer: card_claims_run() (job card-claims). Read by vehicle_card_face.';

CREATE TABLE IF NOT EXISTS public.card_claim_state (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  watermark_at timestamptz NOT NULL,
  watermark_id uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
  walked bigint NOT NULL DEFAULT 0,
  folded bigint NOT NULL DEFAULT 0,
  caught_up_at timestamptz,
  last_run_at timestamptz
);
COMMENT ON TABLE public.card_claim_state IS
  'The card-claims job''s watermark over listing observations (ingested_at, id) and its first catch-up. Writer: card_claims_run().';
INSERT INTO public.card_claim_state (id, watermark_at) VALUES (true, now() - interval '4 days') ON CONFLICT DO NOTHING;

-- The engine phrase a listing's text names, as written, with its displacement in litres; NULL when the text names none
-- or names two different displacements.
CREATE OR REPLACE FUNCTION public.card_listing_engine_phrase(p_text text, p_model text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  WITH m AS (
    SELECT n, btrim(regexp_replace(x[1], '\s+', ' ', 'g')) AS phrase
      FROM regexp_matches(left(p_text, 32000),
             '(?:^|[^0-9.$-])((?:[1-9]\.[0-9])\s?(?:l|liter|litre|ltr)\y(?:\s?v-?(?:6|8|10|12)\y|\s?i-?[46]\y)?|(?:[1-9]\.[0-9])\s?v-?(?:6|8|10|12)\y|[2-4][0-9]{2}\s?(?:ci|cid)\y|[2-4][0-9]{2}\s?v-?8\y)',
             'gi') WITH ORDINALITY AS r(x, n)
  ), l AS (
    SELECT n, phrase,
           CASE WHEN phrase ~ '^[1-9]\.[0-9]' THEN substring(phrase FROM '^([1-9]\.[0-9])')::numeric
                ELSE round(substring(phrase FROM '^([2-4][0-9]{2})')::numeric * 0.016387, 1) END AS liters
      FROM m
     -- A three-digit number that is the model's own ("LS 400", "F-350", "3500") is a model name, not cubic inches.
     WHERE NOT (phrase ~ '^[2-4][0-9]{2}' AND coalesce(p_model, '') LIKE '%' || substring(phrase FROM '^([2-4][0-9]{2})') || '%')
  )
  SELECT CASE WHEN count(*) > 0 AND max(liters) - min(liters) <= 0.15
              THEN jsonb_build_object('phrase', (array_agg(phrase ORDER BY n))[1],
                                      'liters', (array_agg(liters ORDER BY n))[1]) END
    FROM l;
$function$;
COMMENT ON FUNCTION public.card_listing_engine_phrase(text, text) IS
  'The engine phrase a listing text names ("4.3 L V6", "350 V8"), as written, and its litres; NULL when none, when two different displacements are named, or when a three-digit number is the model''s own (p_model). Read by card_claims_run().';

ALTER TABLE public.vehicle_card_claims ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_claim_state ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  -- The vehicle's own visibility test: a claim reads where its vehicle does.
  CREATE POLICY vehicle_card_claims_read ON public.vehicle_card_claims FOR SELECT USING (
    EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_card_claims.vehicle_id AND v.is_public AND v.deleted_at IS NULL));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE POLICY card_claim_state_read ON public.card_claim_state FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.vehicle_card_claims, public.card_claim_state TO anon, authenticated;
GRANT ALL ON public.vehicle_card_claims, public.card_claim_state TO service_role;

CREATE OR REPLACE FUNCTION public.card_claims_run(p_batch integer DEFAULT 10000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  st public.card_claim_state;
  got integer;
  n_folded integer;
  last_at timestamptz;
  last_id uuid;
  shapes jsonb[];
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_claims_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_claim_state WHERE id FOR UPDATE;
  SELECT coalesce(array_agg(s.structured_match), '{}') INTO shapes
    FROM public.vehicle_observation_private_shapes s WHERE s.active;

  CREATE TEMP TABLE IF NOT EXISTS _claim_batch (
    id uuid, ingested_at timestamptz, vehicle_id uuid, source_url text, observed_at timestamptz, trust numeric,
    extraction_method text, is_superseded boolean, sd jsonb, txt text) ON COMMIT DROP;
  TRUNCATE _claim_batch;
  INSERT INTO _claim_batch
  SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
         o.extraction_method, o.is_superseded, o.structured_data,
         CASE WHEN o.extraction_method = 'html_parse' THEN o.content_text END
    FROM public.vehicle_observations o
   WHERE o.kind = 'listing'
     AND o.ingested_at >= st.watermark_at
     AND NOT (o.ingested_at = st.watermark_at AND o.id <= st.watermark_id)
     -- A row that commits late with an earlier ingested_at would fall behind the watermark: walk only settled rows.
     AND o.ingested_at < now() - interval '2 minutes'
   ORDER BY o.ingested_at, o.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  -- Recheck: a folded claim whose observation was superseded or moved to another vehicle (a merge or unmerge) leaves
  -- the fold; 500 rows a run, oldest check first (the fold is derived, not testimony).
  WITH due AS (
    SELECT k.vehicle_id FROM public.vehicle_card_claims k ORDER BY k.checked_at NULLS FIRST LIMIT 500
  ), gone AS (
    DELETE FROM public.vehicle_card_claims k
     USING due
     WHERE k.vehicle_id = due.vehicle_id
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations o
                        WHERE o.id = k.observation_id AND o.vehicle_id = k.vehicle_id AND o.is_superseded IS NOT TRUE)
    RETURNING k.vehicle_id
  )
  UPDATE public.vehicle_card_claims k SET checked_at = now()
    FROM due WHERE k.vehicle_id = due.vehicle_id AND k.vehicle_id NOT IN (SELECT vehicle_id FROM gone);

  IF got = 0 THEN
    UPDATE public.card_claim_state SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH c AS (
    SELECT b.vehicle_id, b.id, b.source_url, b.observed_at, b.trust,
           CASE WHEN jsonb_typeof(b.sd->'cylinders') = 'number'
                 AND (b.sd->>'cylinders') ~ '^[0-9]{1,2}$'
                 AND (b.sd->>'cylinders')::int BETWEEN 1 AND 16
                THEN (b.sd->>'cylinders')::smallint END AS cylinders,
           CASE WHEN lower(btrim(b.sd->>'condition')) IN ('new', 'like new', 'excellent', 'good', 'fair', 'salvage')
                THEN lower(btrim(b.sd->>'condition')) END AS condition,
           public.card_listing_engine_phrase(b.txt, v.model) AS eng
      FROM _claim_batch b
      JOIN public.vehicles v ON v.id = b.vehicle_id
     WHERE b.extraction_method = 'html_parse'
       AND b.vehicle_id IS NOT NULL
       AND b.is_superseded IS NOT TRUE
       AND b.observed_at IS NOT NULL AND isfinite(b.observed_at)
       AND NOT (b.sd @> ANY (shapes))
  ), newest AS (
    SELECT DISTINCT ON (vehicle_id) *
      FROM c
     WHERE cylinders IS NOT NULL OR condition IS NOT NULL OR eng IS NOT NULL
     ORDER BY vehicle_id, observed_at DESC, id DESC
  ), up AS (
    INSERT INTO public.vehicle_card_claims AS k
           (vehicle_id, observation_id, source_url, observed_at, trust, cylinders, condition, engine_text,
            engine_text_liters, folded_at)
    SELECT n.vehicle_id, n.id, n.source_url, n.observed_at, n.trust, n.cylinders, n.condition, n.eng->>'phrase',
           (n.eng->>'liters')::numeric, now()
      FROM newest n
      JOIN public.vehicles v ON v.id = n.vehicle_id
    ON CONFLICT (vehicle_id) DO UPDATE
       SET observation_id = excluded.observation_id, source_url = excluded.source_url,
           observed_at = excluded.observed_at, trust = excluded.trust,
           cylinders = excluded.cylinders, condition = excluded.condition, engine_text = excluded.engine_text,
           engine_text_liters = excluded.engine_text_liters, folded_at = now(), checked_at = now()
     WHERE excluded.observed_at >= k.observed_at
    RETURNING 1
  )
  SELECT count(*) INTO n_folded FROM up;

  SELECT ingested_at, id INTO last_at, last_id FROM _claim_batch ORDER BY ingested_at DESC, id DESC LIMIT 1;
  UPDATE public.card_claim_state
     SET watermark_at = last_at, watermark_id = last_id, walked = walked + got, folded = folded + n_folded,
         last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$;
REVOKE ALL ON FUNCTION public.card_claims_run(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_claims_run(integer) TO service_role;
COMMENT ON FUNCTION public.card_claims_run(integer) IS
  'Writer of vehicle_card_claims: walks listing observations past the watermark and folds the newest classified cylinder and condition claims per vehicle. Job card-claims.';

DO $sched$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'card-claims') THEN
    PERFORM cron.schedule('card-claims', '*/2 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '45s'; SELECT public.card_claims_run(5000)$c$);
  END IF;
END $sched$;

DROP FUNCTION IF EXISTS public.vehicle_card_face(uuid[]);
CREATE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(
   vehicle_id uuid,
   frame_key text, frame_name text, frame_rule text,
   headline_value text, headline_label text, headline_basis text,
   horsepower integer, torque integer,
   stats jsonb,
   "trim" text, body text,
   photos integer, seen integer,
   vin_present boolean, vin_confidence integer,
   card_no integer, card_total integer,
   cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text,
   claim_observation_id uuid, claim_url text, claim_at timestamptz, claim_trust numeric)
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
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN substring(k.engine_text FROM '^([2-4][0-9]{2})')
              WHEN k.engine_text_liters > 0 THEN to_char(k.engine_text_liters, 'FM90.0')
              WHEN k.cylinders > 0 THEN k.cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN k.engine_text_liters > 0 THEN 'L'
              WHEN k.cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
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

COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card: its frame (card_frames), the headline number and basis (horsepower, litres, the listing''s cylinder count, the year), up to eight stats each with its field and basis (record | listing), and the zone facts (card_frame_zones): trim and body, photos on Nuke (vehicles.image_count), times seen on the market, VIN identity, card number n / N, the listing''s claims (vehicle_card_claims) with their citation. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;

-- The zone rules that changed: the figure gains the cylinder count; the bar prints up to eight specs with their basis;
-- every zone is a tap target that opens its value, this rule and its source.
UPDATE public.card_frame_zones
   SET conversion = 'Horsepower; else engine litres; else the displacement the listing''s text names, then the cylinder count it states (the seller''s claims); else the model year. Labelled with what it is.',
       reader = 'vehicle_card_face.headline_*; vehicle_card_claims.engine_text_liters, cylinders',
       reasoning = 'HP is the creature''s capacity; horsepower is the car''s. A car without a recorded output shows its displacement, then the cylinders its seller states, then its year, never an invented number.',
       run_id = 'card-claims-20261203'
 WHERE frame_key = '*' AND zone_key = 'figure';
UPDATE public.card_frame_zones
   SET conversion = 'Up to eight specs, each under its own name and with its basis: engine (the row''s, else the engine the listing''s text names, else its cylinder count), transmission, drive, miles, title, colour, condition (the listing''s), interior, fuel, body, weight. Each frame prints as many as it has room for, in that order.',
       reader = 'vehicle_card_face.stats (field, basis); vehicle_card_claims',
       reasoning = 'No vehicle fact means weakness or resistance, so the bar prints specs under their own names rather than inventing a matchup; a spec the seller states is printed as the seller''s.',
       run_id = 'card-claims-20261203'
 WHERE frame_key = '*' AND zone_key = 'bar';
