-- vehicle_card_face_live: evaluate the v CTE once. PostgreSQL inlines a single-reference CTE, so card_listing_specs(description) ran
-- once per column that reads it (about ten times a row, 6.7 s per 200 ids). MATERIALIZED computes it once per vehicle. Output is unchanged.
-- Tables touched: none. Functions: replaced vehicle_card_face_live.
BEGIN;
CREATE OR REPLACE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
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
  ), v AS MATERIALIZED (
    SELECT v.id, v.year,
           coalesce(nullif(v.horsepower, 0), public.card_listing_horsepower(v.description)) AS horsepower,
           (coalesce(v.horsepower, 0) <= 0 AND public.card_listing_horsepower(v.description) IS NOT NULL) AS hp_listed,
           v.torque, v.engine_liters, v.engine_size, v.engine_type, v.transmission, v.transmission_type, v.transmission_speeds, v.drivetrain,
           public.card_listing_specs(v.description) AS sp,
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
         CASE WHEN v.horsepower > 0 AND v.hp_listed THEN 'listing.description (stated rating)'
              WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN k.engine_text_liters > 0 THEN 'listing.engine_text'
              WHEN k.cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis, 'source', s.source))
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis, source
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), k.engine_text,
                                          CASE WHEN k.cylinders > 0 THEN k.cylinders || ' cyl' END, v.sp->>'engine'),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'engine_type'
                            WHEN k.engine_text IS NOT NULL THEN 'engine_text'
                            WHEN k.cylinders > 0 THEN 'cylinders' ELSE 'engine' END,
                       CASE WHEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), '')) IS NOT NULL THEN 'record' ELSE 'listing' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'vehicles.engine_type'
                            WHEN k.engine_text IS NULL AND NOT (k.cylinders > 0) AND v.sp ? 'engine' THEN 'listing.description (stated)' END),
                   (2, 'Trans', coalesce(nullif(btrim(v.transmission), ''),
                                         CASE WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL
                                              THEN coalesce(CASE WHEN v.transmission_speeds > 0 THEN v.transmission_speeds::text || '-Speed ' END, '') || initcap(btrim(v.transmission_type)) END,
                                         v.sp->>'transmission'),
                       CASE WHEN nullif(btrim(v.transmission), '') IS NOT NULL OR nullif(btrim(v.transmission_type), '') IS NOT NULL THEN 'transmission' ELSE 'transmission' END,
                       CASE WHEN nullif(btrim(v.transmission), '') IS NULL AND nullif(btrim(v.transmission_type), '') IS NULL AND v.sp ? 'transmission' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.transmission), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL THEN 'vehicles.transmission_type'
                            WHEN v.sp ? 'transmission' THEN 'listing.description (stated)' END),
                   (3, 'Drive', coalesce(nullif(btrim(v.drivetrain), ''), v.sp->>'drivetrain'), 'drivetrain',
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing.description (stated)' END),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END, 'mileage', 'record', NULL),
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), k.title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END, NULL),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record', NULL),
                   (7, 'Cond',   k.condition, 'condition', 'listing', NULL),
                   (8, 'Inside', nullif(btrim(v.interior_color), ''), 'interior_color', 'record', NULL),
                   (9, 'Fuel',   nullif(btrim(v.fuel_type), ''), 'fuel_type', 'record', NULL),
                   (10, 'Body',  nullif(btrim(v.body_style), ''), 'body_style', 'record', NULL),
                   (11, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END,
                        'weight_lbs', 'record', NULL)
                 ) AS t(ord, label, value, field, basis, source)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 8
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         coalesce(k.cylinders::int, (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int, (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int, (v.sp->>'cylinders')::int), k.condition, k.engine_text, coalesce(nullif(btrim(v.title_status), ''), k.title_status),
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
COMMIT;
