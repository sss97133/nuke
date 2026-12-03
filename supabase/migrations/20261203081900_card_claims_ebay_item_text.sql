-- The card's listing claims reach eBay, from what Nuke already holds (no new fetch), and the headline reads the
-- displacement the vehicle row's own engine text names.
--
-- Measured 2026-12-03 on the 33,827 eBay asks in classified_asks_live: 6,120 (18%) carry an item-level capture
-- (vehicle_observations kind listing, extraction_method ebay_browse_api_v1: the getItem item specifics plus the
-- seller's description as content_text); the rest hold only a search summary (title, price, "Used"), which states no
-- spec. The item specifics already land on the vehicle row (engine_size, transmission, drivetrain, mileage, colours,
-- fuel, body, trim), so the card prints them as record facts. Two gaps remained:
--   1. vehicles.engine_size is text ("5.7L V8", "2.0L I4 Turbo") while the headline read only engine_liters, so 3,377
--      eBay cars with an engine on the row still headlined their year. The headline now reads the displacement that
--      text names through card_listing_engine_phrase (same unit and conflict rules), basis vehicles.engine_size.
--   2. card_claims_run folded Craigslist (html_parse) rows only. It now also reads ebay_browse_api_v1 rows: the engine
--      phrase the seller's description names, as the seller's claim with the listing URL and time (eBay's structured
--      specifics carry no cylinder or condition key; Number of Cylinders and Vehicle Title sit only in the raw getItem
--      JSON in listing_page_snapshots, 17-170 KB a row, which this gentle fold does not read).
--   Simulated: eBay headline not the year 1,182 -> 3,618 of 33,827; engine printed 4,559 -> 4,703; on the newest 200
--   eBay asks 16 -> 25 (only 43 of those 200 have an item-level capture).
-- The walk is rewound to 4 days back once so the eBay rows already passed are read; same job, same 2-minute cadence.
--
-- Tables touched: card_claim_state (watermark rewound), card_frame_zones (figure rows restated); functions
-- card_claims_run, vehicle_card_face (same signature and columns).
SET lock_timeout = '5s';
SET statement_timeout = '60s';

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
         CASE WHEN o.extraction_method IN ('html_parse', 'ebay_browse_api_v1') THEN o.content_text END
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
     WHERE b.extraction_method IN ('html_parse', 'ebay_browse_api_v1')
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

CREATE OR REPLACE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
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

COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card: its frame (card_frames), the headline number and basis (horsepower, litres, the listing''s cylinder count, the year), up to eight stats each with its field and basis (record | listing), and the zone facts (card_frame_zones): trim and body, photos on Nuke (vehicles.image_count), times seen on the market, VIN identity, card number n / N, the listing''s claims (vehicle_card_claims) with their citation. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;

-- Rewind the walk once so the eBay item rows of the last 4 days, already passed over, are read.
UPDATE public.card_claim_state SET watermark_at = least(watermark_at, now() - interval '4 days'),
       watermark_id = '00000000-0000-0000-0000-000000000000', caught_up_at = NULL
 WHERE id AND watermark_at > now() - interval '4 days';

UPDATE public.card_frame_zones
   SET conversion = 'Horsepower; else engine litres; else the displacement the row''s engine text names; else the displacement the listing''s text names, then the cylinder count it states (the seller''s claims); else the model year. Labelled with what it is (HP, L, CI, CYL, YR).',
       reader = 'vehicle_card_face.headline_*; vehicles.engine_size; vehicle_card_claims.engine_text, cylinders',
       run_id = 'card-claims-20261203'
 WHERE frame_key = '*' AND zone_key = 'figure';
UPDATE public.card_frame_zones
   SET conversion = 'HP is horsepower when the row has it; else litres (L), else the displacement the row''s engine text or the listing''s text names (L, or CI as written), else the cylinder count the listing states (CYL); else the year (YR).',
       reader = 'vehicle_card_face.headline_*; vehicles.engine_size; vehicle_card_claims.engine_text, cylinders',
       run_id = 'card-claims-20261203'
 WHERE frame_key = 'creature' AND zone_key = 'figure';
