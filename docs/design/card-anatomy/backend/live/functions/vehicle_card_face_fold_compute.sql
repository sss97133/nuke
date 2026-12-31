-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_face_fold_compute(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_make_key text, card_model_key text, card_n integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH ids AS MATERIALIZED (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), v_raw AS (
    -- Single-detoast barrier (OFFSET 0): fetch v.description at most once per vehicle
    -- only when either horsepower or spec extraction needs it.
    SELECT v.id, v.year, v.model,
           nullif(v.horsepower, 0) AS row_hp,
           v.torque, v.engine_liters, v.engine_size, v.engine_type, v.transmission, v.transmission_type, v.transmission_speeds, v.drivetrain,
           v.mileage, v.color, v.interior_color, v.body_style, v.weight_lbs, v.trim, v.canonical_body_style,
           v.fuel_type, v.title_status, v.vin, v.vin_confidence, v.image_count,
           k.cylinders AS k_cylinders,
           k.condition AS k_condition,
           k.engine_text AS k_engine_text,
           k.engine_text_liters AS k_engine_text_liters,
           k.title_status AS k_title_status,
           k.observation_id AS k_observation_id,
           k.source_url AS k_source_url,
           k.observed_at AS k_observed_at,
           k.trust AS k_trust,
           k.seller_type AS k_seller_type,
           NOT (
             coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), k.engine_text) IS NOT NULL
             AND coalesce(nullif(btrim(v.transmission), ''), nullif(btrim(v.transmission_type), '')) IS NOT NULL
             AND nullif(btrim(v.drivetrain), '') IS NOT NULL
             AND (k.cylinders IS NOT NULL
                  OR (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl')) IS NOT NULL
                  OR (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M')) IS NOT NULL)
           ) AS need_specs,
           CASE
             WHEN coalesce(v.horsepower, 0) <= 0
               OR NOT (
                 coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), k.engine_text) IS NOT NULL
                 AND coalesce(nullif(btrim(v.transmission), ''), nullif(btrim(v.transmission_type), '')) IS NOT NULL
                 AND nullif(btrim(v.drivetrain), '') IS NOT NULL
                 AND (k.cylinders IS NOT NULL
                      OR (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl')) IS NOT NULL
                      OR (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M')) IS NOT NULL)
               )
             -- W87A: read v.description directly from the already-fetched vehicles row instead of 200 extra vehicles_pkey lookups/chunk.
             THEN v.description
           END AS desc_txt
      FROM public.vehicles v
      JOIN ids ON ids.id = v.id
      LEFT JOIN public.vehicle_card_claims k ON k.vehicle_id = v.id
     WHERE v.deleted_at IS NULL
    OFFSET 0
  ), v0 AS MATERIALIZED (
    SELECT r.id, r.year, r.row_hp,
           CASE WHEN r.row_hp IS NULL THEN public.card_listing_horsepower(r.desc_txt) END AS desc_hp,
           r.torque, r.engine_liters, r.engine_size, r.engine_type, r.transmission, r.transmission_type, r.transmission_speeds, r.drivetrain,
           r.mileage, r.color, r.interior_color, r.body_style, r.weight_lbs, r.trim, r.canonical_body_style,
           r.fuel_type, r.title_status, r.vin, r.vin_confidence, r.image_count,
           CASE WHEN nullif(btrim(r.engine_size), '') IS NOT NULL
                THEN public.card_listing_engine_phrase(r.engine_size, r.model) END AS rowp,
           r.k_cylinders, r.k_condition, r.k_engine_text, r.k_engine_text_liters, r.k_title_status,
           r.k_observation_id, r.k_source_url, r.k_observed_at, r.k_trust, r.k_seller_type,
           CASE
             WHEN r.desc_txt IS NULL OR NOT r.need_specs THEN '{}'::jsonb
             ELSE public.card_listing_specs(r.desc_txt)
           END AS sp
      FROM v_raw r
  ), v AS (
    SELECT v0.*,
           coalesce(v0.row_hp, v0.desc_hp) AS horsepower,
           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed,
           coalesce((substring(btrim(v0.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int,
                    (substring(btrim(v0.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int) AS type_cylinders
      FROM v0
  ), ev AS (
    SELECT e.vehicle_id, count(*)::int AS n
      FROM public.vehicle_events e JOIN ids ON ids.id = e.vehicle_id
     GROUP BY 1
  )
  SELECT v.id,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN substring(v.rowp->>'phrase' FROM '^([2-4][0-9]{2})')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN v.k_engine_text ~ '^[2-4][0-9]{2}' THEN substring(v.k_engine_text FROM '^([2-4][0-9]{2})')
              WHEN v.k_engine_text_liters > 0 THEN to_char(v.k_engine_text_liters, 'FM90.0')
              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              WHEN v.type_cylinders > 0 THEN v.type_cylinders::text
              WHEN (v.sp->>'cylinders')::int > 0 THEN v.sp->>'cylinders'
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN v.k_engine_text ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN v.k_engine_text_liters > 0 THEN 'L'
              WHEN v.k_cylinders > 0 OR v.type_cylinders > 0 OR (v.sp->>'cylinders')::int > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 AND v.hp_listed THEN 'listing.description (stated rating)'
              WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN v.k_engine_text_liters > 0 THEN 'listing.engine_text'
              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.type_cylinders > 0 THEN 'vehicles.engine_type'
              WHEN (v.sp->>'cylinders')::int > 0 THEN 'listing.description (stated)'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis, 'source', s.source))
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis, source
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), v.k_engine_text,
                                          CASE WHEN v.k_cylinders > 0 THEN v.k_cylinders || ' cyl' END, v.sp->>'engine'),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'engine_type'
                            WHEN v.k_engine_text IS NOT NULL THEN 'engine_text'
                            WHEN v.k_cylinders > 0 THEN 'cylinders' ELSE 'engine' END,
                       CASE WHEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), '')) IS NOT NULL THEN 'record' ELSE 'listing' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'vehicles.engine_type'
                            WHEN v.k_engine_text IS NULL AND NOT (v.k_cylinders > 0) AND v.sp ? 'engine' THEN 'listing.description (stated)' END),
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
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), v.k_title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END, NULL),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record', NULL),
                   (7, 'Cond',   v.k_condition, 'condition', 'listing', NULL),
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
         cn.make_key, cn.model_key, cn.n,
         coalesce(v.k_cylinders::int, (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int, (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int, (v.sp->>'cylinders')::int),
         v.k_condition, v.k_engine_text, coalesce(nullif(btrim(v.title_status), ''), v.k_title_status),
         nullif(btrim(v.fuel_type), ''),
         nullif(btrim(v.interior_color), ''),
         v.k_observation_id, v.k_source_url, v.k_observed_at, v.k_trust, v.k_seller_type
    FROM v
    LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = v.id
    LEFT JOIN ev ON ev.vehicle_id = v.id;
END;
$function$
