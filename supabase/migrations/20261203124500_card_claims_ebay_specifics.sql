-- The card prints what eBay's item specifics state: title status, cylinders and who sells it. Nothing new is fetched.
--
-- Measured 2026-12-03 on the newest 200 eBay asks in classified_asks_live (as anon): 196 carry an item-level capture
-- (vehicle_observations kind listing, extraction_method ebay_browse_api_v1) whose extraction_metadata.raw.specifics
-- holds eBay's name/value pairs: "Vehicle Title" on 196 (Clean, CLEAN, Rebuilt..., UNSPECIFIED on 66 captures),
-- "Number of Cylinders" on 174, "For Sale By" on 196. The card printed a title on 90 (the vehicle row's), a cylinder
-- count on none and no seller. Every other stated spec (engine, transmission, drive, mileage, colours, fuel, body,
-- trim) already reaches the card through the vehicle row. Craigslist (html_parse) cards already print everything their
-- structured_data states (transmission, title, mileage, fuel 199-200 of 200; cylinders and condition 159; drive 149;
-- colour 147; body is on the row for 180 and prints as the body zone); Craigslist states no interior colour.
--
--   vehicle_card_claims  gains title_status and seller_type: the seller's words from the same getItem observation the
--                        row already cites, lower-cased; UNSPECIFIED, N/A and blanks stay blank. The cylinder count now
--                        also reads "Number of Cylinders" (1-16, digits only). One observation per card: the fold's
--                        "states the most" score counts the two new claims, so a capture that states them wins.
--   vehicle_card_face    the Title stat and title_status column fall back to the listing's claim (basis listing) when
--                        the row has none; a new seller_type column (additive; iOS decodes by name and does not print it
--                        yet, so no zone rule claims it). Its fold (vehicle_card_face_fold) gains seller_type and
--                        card_face_fold_run writes it (otherwise unchanged).
-- No rewind: card_claims_run refolds, once, only the board's eBay asks (classified_asks_live, source ebay_motors, ~34k),
-- newest seen first, 500 asks a run (keyset on seen_at, vehicle_id; card_claim_state.ebay_cursor_*), reading the
-- getItem observations they hold through idx_vo_vehicle_source_kind (about 1 in 5 asks has one). At the job's 2-minute
-- cadence the newest 500 are read in the first run and the board in about 70 runs. getItem rows that land later fold
-- through the existing walk. Same job, same cadence.
--
-- Tables touched: vehicle_card_claims (2 columns, its one-claim CHECK widened), vehicle_card_face_fold (1 column),
-- card_claim_state (eBay refold cursor: 4 columns), card_frame_zones (bar row restated); functions card_claims_run,
-- vehicle_card_face_live, vehicle_card_face (dropped and recreated with one more column), card_face_fold_run.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $guard$
BEGIN
  IF to_regclass('public.vehicle_card_face_fold') IS NULL
     OR to_regprocedure('public.vehicle_card_face_live(uuid[])') IS NULL THEN
    RAISE EXCEPTION 'the card face fold (20261203120500) must apply first';
  END IF;
END $guard$;

-- vehicle_card_claims is rewritten by card-claims every 2 minutes: short lock waits, retried.
DO $alter$
BEGIN
  PERFORM set_config('lock_timeout', '400ms', true);
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.vehicle_card_claims
        ADD COLUMN IF NOT EXISTS title_status text CHECK (length(title_status) BETWEEN 2 AND 60),
        ADD COLUMN IF NOT EXISTS seller_type text CHECK (length(seller_type) BETWEEN 2 AND 40);
      ALTER TABLE public.vehicle_card_claims DROP CONSTRAINT IF EXISTS vehicle_card_claims_check;
      ALTER TABLE public.vehicle_card_claims DROP CONSTRAINT IF EXISTS vehicle_card_claims_states_a_claim;
      ALTER TABLE public.vehicle_card_claims ADD CONSTRAINT vehicle_card_claims_states_a_claim
        CHECK (cylinders IS NOT NULL OR condition IS NOT NULL OR engine_text IS NOT NULL
               OR title_status IS NOT NULL OR seller_type IS NOT NULL);
      ALTER TABLE public.vehicle_card_face_fold ADD COLUMN IF NOT EXISTS seller_type text;
      ALTER TABLE public.card_claim_state
        ADD COLUMN IF NOT EXISTS ebay_cursor_seen_at timestamptz NOT NULL DEFAULT 'infinity',
        ADD COLUMN IF NOT EXISTS ebay_cursor_id uuid NOT NULL DEFAULT 'ffffffff-ffff-ffff-ffff-ffffffffffff',
        ADD COLUMN IF NOT EXISTS ebay_refolded bigint NOT NULL DEFAULT 0,
        ADD COLUMN IF NOT EXISTS ebay_refold_done_at timestamptz;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $alter$;
COMMENT ON COLUMN public.vehicle_card_claims.title_status IS
  'The title status the listing states (eBay item specific "Vehicle Title"), the seller''s words lower-cased. Cited by observation_id.';
COMMENT ON COLUMN public.vehicle_card_claims.seller_type IS
  'Who the listing says sells the car (eBay item specific "For Sale By": dealer, private seller), lower-cased. Cited by observation_id.';


DROP FUNCTION IF EXISTS public.vehicle_card_face(uuid[]);
DROP FUNCTION IF EXISTS public.vehicle_card_face_live(uuid[]);

CREATE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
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
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), k.title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END),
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
         k.cylinders::int, k.condition, k.engine_text, coalesce(nullif(btrim(v.title_status), ''), k.title_status),
         nullif(btrim(v.fuel_type), ''),
         nullif(btrim(v.interior_color), ''),
         k.observation_id, k.source_url, k.observed_at, k.trust, k.seller_type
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
  'The card face computed from the vehicle row, its events and the claim and number folds (the one definition of the face). The Title stat falls back to the listing''s claim; seller_type is the listing''s. vehicle_card_face serves it for ids the face fold does not hold; card_face_fold_run folds its output. At most 200 ids.';
GRANT EXECUTE ON FUNCTION public.vehicle_card_face_live(uuid[]) TO anon, authenticated, service_role;

CREATE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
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
         d.claim_observation_id, d.claim_url, d.claim_at, d.claim_trust, d.seller_type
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
  n_asks integer := 0;
  n_ref integer := 0;
  cur_at timestamptz;
  cur_id uuid;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_claims_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_claim_state WHERE id FOR UPDATE;
  SELECT coalesce(array_agg(s.structured_match), '{}') INTO shapes
    FROM public.vehicle_observation_private_shapes s WHERE s.active;

  CREATE TEMP TABLE IF NOT EXISTS _claim_batch (
    id uuid, ingested_at timestamptz, vehicle_id uuid, source_url text, observed_at timestamptz, trust numeric,
    extraction_method text, is_superseded boolean, sd jsonb, txt text, cond text, spec jsonb,
    refold boolean NOT NULL DEFAULT false) ON COMMIT DROP;
  TRUNCATE _claim_batch;
  INSERT INTO _claim_batch
  SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
         o.extraction_method, o.is_superseded, o.structured_data,
         CASE WHEN o.extraction_method IN ('html_parse', 'ebay_browse_api_v1', 'ebay_browse_search_v1') THEN o.content_text END,
         -- getItem's condition, as eBay returned it, kept on the observation (extraction_metadata.raw.condition)
         CASE WHEN o.extraction_method = 'ebay_browse_api_v1' THEN o.extraction_metadata->'raw'->>'condition' END,
         -- getItem's item specifics, as eBay returned them (extraction_metadata.raw.specifics: name/value pairs)
         CASE WHEN o.extraction_method = 'ebay_browse_api_v1'
               AND jsonb_typeof(o.extraction_metadata->'raw'->'specifics') = 'array'
              THEN o.extraction_metadata->'raw'->'specifics' END
    FROM public.vehicle_observations o
   WHERE o.kind = 'listing'
     AND o.ingested_at >= st.watermark_at
     AND NOT (o.ingested_at = st.watermark_at AND o.id <= st.watermark_id)
     -- A row that commits late with an earlier ingested_at would fall behind the watermark: walk only settled rows.
     AND o.ingested_at < now() - interval '2 minutes'
   ORDER BY o.ingested_at, o.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  -- The eBay refold, once: the board's eBay asks newest seen first, 500 a run (keyset on seen_at, vehicle_id), and the
  -- getItem observations they hold (idx_vo_vehicle_source_kind), so specifics captured before this fold read them
  -- reach the card. getItem rows that land later arrive through the walk above.
  IF st.ebay_refold_done_at IS NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS _ebay_asks (vehicle_id uuid, seen_at timestamptz) ON COMMIT DROP;
    TRUNCATE _ebay_asks;
    INSERT INTO _ebay_asks
    SELECT a.vehicle_id, a.seen_at FROM public.classified_asks_live a
     WHERE a.source_platform = 'ebay_motors'
       AND a.seen_at <= st.ebay_cursor_seen_at
       AND (a.seen_at, a.vehicle_id) < (st.ebay_cursor_seen_at, st.ebay_cursor_id)
     ORDER BY a.seen_at DESC, a.vehicle_id DESC
     LIMIT 500;
    GET DIAGNOSTICS n_asks = ROW_COUNT;
    SELECT e.seen_at, e.vehicle_id INTO cur_at, cur_id FROM _ebay_asks e ORDER BY e.seen_at, e.vehicle_id LIMIT 1;
    INSERT INTO _claim_batch
    SELECT o.id, o.ingested_at, o.vehicle_id, o.source_url, o.observed_at, o.confidence_score,
           o.extraction_method, o.is_superseded, o.structured_data, o.content_text,
           o.extraction_metadata->'raw'->>'condition',
           CASE WHEN jsonb_typeof(o.extraction_metadata->'raw'->'specifics') = 'array'
                THEN o.extraction_metadata->'raw'->'specifics' END,
           true
      FROM _ebay_asks e
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id
     WHERE o.kind = 'listing' AND o.extraction_method = 'ebay_browse_api_v1' AND o.is_superseded IS NOT TRUE;
    GET DIAGNOSTICS n_ref = ROW_COUNT;
    UPDATE public.card_claim_state
       SET ebay_cursor_seen_at = coalesce(cur_at, ebay_cursor_seen_at),
           ebay_cursor_id = coalesce(cur_id, ebay_cursor_id),
           ebay_refolded = ebay_refolded + n_ref,
           ebay_refold_done_at = CASE WHEN n_asks < 500 THEN now() END
     WHERE id;
  END IF;

  -- Recheck: a folded claim whose observation was superseded or moved to another vehicle (a merge or unmerge) leaves
  -- the fold; 100 rows a run (each claim about once an hour), oldest check first (the fold is derived, not testimony).
  WITH due AS (
    SELECT k.vehicle_id FROM public.vehicle_card_claims k ORDER BY k.checked_at NULLS FIRST LIMIT 100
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

  -- Retire bare eBay "used": it states nothing about the car (2026-12-03). A claim row with nothing else leaves the fold.
  DELETE FROM public.vehicle_card_claims k
   WHERE k.condition = 'used' AND k.cylinders IS NULL AND k.engine_text IS NULL
     AND k.title_status IS NULL AND k.seller_type IS NULL;
  UPDATE public.vehicle_card_claims k SET condition = NULL, folded_at = now()
   WHERE k.condition = 'used';

  IF got = 0 AND n_ref = 0 THEN
    UPDATE public.card_claim_state SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH c AS (
    SELECT b.vehicle_id, b.id, b.source_url, b.observed_at, b.trust,
           CASE WHEN jsonb_typeof(b.sd->'cylinders') = 'number'
                 AND (b.sd->>'cylinders') ~ '^[0-9]{1,2}$'
                 AND (b.sd->>'cylinders')::int BETWEEN 1 AND 16
                THEN (b.sd->>'cylinders')::smallint
                -- eBay's "Number of Cylinders" item specific, as the seller set it
                ELSE (SELECT CASE WHEN btrim(x->>'value') ~ '^[0-9]{1,2}$' THEN btrim(x->>'value')::smallint END
                        FROM jsonb_array_elements(b.spec) x
                       WHERE x->>'name' = 'Number of Cylinders'
                         AND CASE WHEN btrim(x->>'value') ~ '^[0-9]{1,2}$'
                                  THEN btrim(x->>'value')::int BETWEEN 1 AND 16 ELSE false END
                       LIMIT 1) END AS cylinders,
           -- eBay's "Vehicle Title" (clean, salvage, rebuilt...) and "For Sale By" (dealer, private seller), the
           -- seller's words lower-cased; UNSPECIFIED states nothing and stays blank
           (SELECT lower(btrim(x->>'value')) FROM jsonb_array_elements(b.spec) x
             WHERE x->>'name' = 'Vehicle Title' AND length(btrim(x->>'value')) BETWEEN 2 AND 60
               AND lower(btrim(x->>'value')) NOT IN ('unspecified', 'n/a', 'na', 'none', '--')
             LIMIT 1) AS title_status,
           (SELECT lower(btrim(x->>'value')) FROM jsonb_array_elements(b.spec) x
             WHERE x->>'name' = 'For Sale By' AND length(btrim(x->>'value')) BETWEEN 2 AND 40
               AND lower(btrim(x->>'value')) NOT IN ('unspecified', 'n/a', 'na', 'none', '--')
             LIMIT 1) AS seller_type,
           CASE WHEN b.extraction_method = 'ebay_browse_search_v1' THEN (
                  -- eBay's condition, as the seller set it, from this listing's episode
                  SELECT lower(btrim(e.metadata->'page'->>'condition'))
                    FROM public.vehicle_events e
                   WHERE e.vehicle_id = b.vehicle_id AND e.source_platform = 'ebay_motors'
                     AND lower(btrim(e.metadata->'page'->>'condition')) IN ('new', 'certified pre-owned', 'for parts or not working')
                   ORDER BY (e.metadata->>'observation_id' = b.id::text) DESC NULLS LAST, e.created_at DESC
                   LIMIT 1)
                WHEN b.extraction_method = 'ebay_browse_api_v1' THEN
                  CASE regexp_replace(lower(btrim(b.cond)), '[^a-z]+', ' ', 'g')
                    WHEN 'new' THEN 'new'
                    WHEN 'certified pre owned' THEN 'certified pre-owned'
                    WHEN 'for parts or not working' THEN 'for parts or not working' END
                WHEN lower(btrim(b.sd->>'condition')) IN ('new', 'like new', 'excellent', 'good', 'fair', 'salvage')
                THEN lower(btrim(b.sd->>'condition')) END AS condition,
           public.card_listing_engine_phrase(b.txt, v.model) AS eng
      FROM _claim_batch b
      JOIN public.vehicles v ON v.id = b.vehicle_id
     WHERE b.extraction_method IN ('html_parse', 'ebay_browse_api_v1', 'ebay_browse_search_v1')
       AND b.vehicle_id IS NOT NULL
       AND b.is_superseded IS NOT TRUE
       AND b.observed_at IS NOT NULL AND isfinite(b.observed_at)
       AND NOT (b.sd @> ANY (shapes))
  ), newest AS (
    SELECT DISTINCT ON (vehicle_id) *
      FROM c
     WHERE cylinders IS NOT NULL OR condition IS NOT NULL OR eng IS NOT NULL
        OR title_status IS NOT NULL OR seller_type IS NOT NULL
     ORDER BY vehicle_id,
              2 * (cylinders IS NOT NULL)::int + (condition IS NOT NULL)::int + 2 * (eng IS NOT NULL)::int
              + (title_status IS NOT NULL)::int + (seller_type IS NOT NULL)::int DESC,
              observed_at DESC, id DESC
  ), up AS (
    INSERT INTO public.vehicle_card_claims AS k
           (vehicle_id, observation_id, source_url, observed_at, trust, cylinders, condition, engine_text,
            engine_text_liters, title_status, seller_type, folded_at)
    SELECT n.vehicle_id, n.id, n.source_url, n.observed_at, n.trust, n.cylinders, n.condition, n.eng->>'phrase',
           (n.eng->>'liters')::numeric, n.title_status, n.seller_type, now()
      FROM newest n
      JOIN public.vehicles v ON v.id = n.vehicle_id
    ON CONFLICT (vehicle_id) DO UPDATE
       SET observation_id = excluded.observation_id, source_url = excluded.source_url,
           observed_at = excluded.observed_at, trust = excluded.trust,
           cylinders = excluded.cylinders, condition = excluded.condition, engine_text = excluded.engine_text,
           engine_text_liters = excluded.engine_text_liters, title_status = excluded.title_status,
           seller_type = excluded.seller_type, folded_at = now(), checked_at = now()
     WHERE 2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
             + (excluded.title_status IS NOT NULL)::int + (excluded.seller_type IS NOT NULL)::int
           > 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int + (k.title_status IS NOT NULL)::int + (k.seller_type IS NOT NULL)::int
        OR (2 * (excluded.cylinders IS NOT NULL)::int + (excluded.condition IS NOT NULL)::int + 2 * (excluded.engine_text IS NOT NULL)::int
             + (excluded.title_status IS NOT NULL)::int + (excluded.seller_type IS NOT NULL)::int
            = 2 * (k.cylinders IS NOT NULL)::int + (k.condition IS NOT NULL)::int + 2 * (k.engine_text IS NOT NULL)::int + (k.title_status IS NOT NULL)::int + (k.seller_type IS NOT NULL)::int
            AND excluded.observed_at >= k.observed_at)
    RETURNING 1
  )
  SELECT count(*) INTO n_folded FROM up;

  SELECT ingested_at, id INTO last_at, last_id FROM _claim_batch WHERE NOT refold ORDER BY ingested_at DESC, id DESC LIMIT 1;
  UPDATE public.card_claim_state
     SET watermark_at = coalesce(last_at, watermark_at), watermark_id = CASE WHEN last_at IS NULL THEN watermark_id ELSE last_id END,
         walked = walked + got, folded = folded + n_folded,
         last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$;

REVOKE ALL ON FUNCTION public.card_claims_run(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_claims_run(integer) TO service_role;

DROP FUNCTION IF EXISTS public.card_face_fold_run(integer, integer);
CREATE FUNCTION public.card_face_fold_run(p_batch integer DEFAULT 1000, p_sweep integer DEFAULT 300,
                                          p_fill integer DEFAULT 3000)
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

REVOKE ALL ON FUNCTION public.card_face_fold_run(integer, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_face_fold_run(integer, integer, integer) TO service_role;
COMMENT ON FUNCTION public.card_face_fold_run(integer, integer, integer) IS
  'Writer of vehicle_card_face_fold: refolds asks the board refolded, cars whose claims or events changed (p_batch each), the newest-first fill of the board (p_fill) and the p_sweep oldest faces, 200 cars a chunk under a 25 s budget, through vehicle_card_face_live. Publicly readable board cars only. Job card-face-fold.';

-- The fill stopped at 8,381 of 48,849 asks (2026-12-03 12:56Z: candidates that were also signals were not counted):
-- resume it from where its cursor stands, 3,000 asks a run.
UPDATE public.card_face_fold_state SET filled_at = NULL WHERE id AND filled_at IS NOT NULL;
DO $sched$
BEGIN
  PERFORM cron.alter_job(j.jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_face_fold_run(1000, 300, 3000)$c$)
     FROM cron.job j WHERE j.jobname = 'card-face-fold';
END $sched$;

UPDATE public.card_frame_zones
   SET conversion = 'Up to eight specs, each under its own name and with its basis: engine (the row''s, else the engine the listing''s text names, else its cylinder count), transmission, drive, miles, title (the row''s, else the listing''s), colour, condition (the listing''s), interior, fuel, body, weight. Each frame prints as many as it has room for, in that order.',
       reader = 'vehicle_card_face.stats (field, basis); vehicle_card_claims (cylinders, condition, engine_text, title_status)',
       run_id = 'card-claims-ebay-specifics-20261203'
 WHERE frame_key = '*' AND zone_key = 'bar';
