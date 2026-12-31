-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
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
  ), base AS (
  SELECT d.vehicle_id, fr.key, fr.name, fr.rule,
         d.headline_value, d.headline_label, d.headline_basis, d.horsepower, d.torque, d.stats, d."trim", d.body,
         d.photos, d.seen, d.vin_present, d.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN d.card_n END AS card_no,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END AS card_total,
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
   CROSS JOIN LATERAL public.vehicle_card_face_live(m.a) l
  ), dress AS (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.frame_key
      FROM ids JOIN public.card_cohorts_with_current_production(p_vehicle_ids) c ON c.vehicle_id = ids.id
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  -- The frame is the card's earned dress (vehicle_card_cohort, card_dress_tiers) when it has one; the hash pick only
  -- for a car the cohort fold has not reached.
  SELECT b.vehicle_id, coalesce(cfr.key, b.key), coalesce(cfr.name, b.name), coalesce(cfr.rule, b.rule),
         b.headline_value, b.headline_label, b.headline_basis, b.horsepower, b.torque, b.stats, b."trim", b.body,
         b.photos, b.seen, b.vin_present, b.vin_confidence, b.card_no, b.card_total,
         b.cylinders, b.condition, b.engine_text, b.title_status, b.fuel, b.interior,
         b.claim_observation_id, b.claim_url, b.claim_at, b.claim_trust, b.seller_type
    FROM base b
    LEFT JOIN dress dr ON dr.vehicle_id = b.vehicle_id
    LEFT JOIN public.card_frames cfr ON cfr.key = dr.frame_key AND cfr.retired_at IS NULL;
$function$
