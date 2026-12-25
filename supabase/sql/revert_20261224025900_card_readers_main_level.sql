-- Undo of 20261224025900_card_readers_main_level: main's bodies back, only from the bodies that file installs. A database that already ran
-- 20261224030000 (production included) is refused: undo that file first. Never needed on production, where nothing was changed.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '60s';
SET LOCAL search_path = "$user", public, extensions;  -- pg_get_functiondef's text, and so its md5, depends on this

-- Every md5 below is of pg_get_functiondef, so settings are part of it. A body in p_skip or already at p_to is left alone; any other but
-- p_from is refused. Owner, grants, volatility and security mode must come out as they went in.
CREATE OR REPLACE FUNCTION pg_temp.level(p_fn text, p_from text, p_to text, p_skip text[], p_definition text) RETURNS void
LANGUAGE plpgsql AS $level$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
  v_was pg_proc;
BEGIN
  IF v_now = p_to OR v_now = ANY (p_skip) THEN RETURN; END IF;
  IF v_now IS DISTINCT FROM p_from THEN
    RAISE EXCEPTION '% is not a body this file knows (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  SELECT * INTO v_was FROM pg_proc WHERE oid = v_oid;
  EXECUTE p_definition;
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid = v_oid AND md5(pg_get_functiondef(p.oid)) = p_to
      AND p.proacl IS NOT DISTINCT FROM v_was.proacl AND p.proowner = v_was.proowner
      AND p.provolatile = v_was.provolatile AND p.prosecdef = v_was.prosecdef) THEN
    RAISE EXCEPTION '% did not become the expected body', p_fn;
  END IF;
END $level$;

DO $drop$
BEGIN
  IF to_regprocedure('public.vehicle_card_face_fold_compute(uuid[])') IS NULL THEN RETURN; END IF;
  IF md5(pg_get_functiondef('public.vehicle_card_face_fold_compute(uuid[])'::regprocedure)) <> 'ccacbdc95a6b9e24ca8227545efe7ef9' THEN
    RAISE EXCEPTION 'vehicle_card_face_fold_compute(uuid[]) is not a body this file knows (md5 %)',
      md5(pg_get_functiondef('public.vehicle_card_face_fold_compute(uuid[])'::regprocedure));
  END IF;
  DROP FUNCTION public.vehicle_card_face_fold_compute(uuid[]);
END $drop$;

SELECT pg_temp.level('public.nuke_build_class(uuid)', 'ec6a78bd7adfc06391f2c459734564e5', '9a7242506ea230b4540b2631e5bcd63d', ARRAY[]::text[], -- gitleaks:allow (function-definition fingerprint, not a secret)
  replace(pg_get_functiondef(to_regprocedure('public.nuke_build_class(uuid)')),
    $e$AND superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(document_kind);$e$,
    $e$AND superseded_at IS NULL;$e$));

SELECT pg_temp.level('public.get_class_stratified_price(uuid)', 'e27ca0b9db180b8a21546024c9868996', '1d496b31b259a28bc32c68ce0228ebd1', ARRAY[]::text[], $body$
CREATE OR REPLACE FUNCTION public.get_class_stratified_price(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_year int; v_make text; v_model text; v_canon text;
  v_subject uuid; v_ids uuid[]; v_bc jsonb; v_coarse text;
  v_n int; v_median numeric; v_p25 numeric; v_p75 numeric; v_min_comps int := 5;
BEGIN
  SELECT year, make, model INTO v_year, v_make, v_model FROM vehicles WHERE id = p_vehicle_id;
  IF v_year IS NULL OR v_make IS NULL THEN
    RETURN jsonb_build_object('comp_method','blocked','reason','vehicle missing year/make');
  END IF;

  -- subject's coarse build class
  v_bc := public.nuke_build_class(p_vehicle_id);
  v_coarse := CASE WHEN v_bc->>'build_class' IN ('documented_build','modified') THEN 'build'
                   WHEN v_bc->>'build_class' = 'stock' THEN 'stock' ELSE 'unknown' END;
  IF v_coarse = 'unknown' THEN
    RETURN jsonb_build_object('comp_method','blocked', 'reason',
      'subject build class unknown — needs vision; not priced (intake gap, not a verdict)',
      'subject_build_class', v_bc->>'build_class');
  END IF;

  -- resolve the vehicle's year-grain cohort (canonical model alias resolution)
  SELECT cm.canonical_model INTO v_canon FROM public.canonical_models cm
   WHERE lower(cm.make)=lower(v_make)
     AND (lower(cm.canonical_model)=lower(v_model) OR lower(v_model)=any(select lower(a) from unnest(cm.aliases) a))
   LIMIT 1;
  v_canon := coalesce(v_canon, v_model);
  SELECT subject_id INTO v_subject FROM public.make_model_profiles
   WHERE lower(canonical_make)=lower(v_make) AND lower(canonical_model)=lower(v_canon)
     AND grain='year' AND year=v_year LIMIT 1;
  IF v_subject IS NULL THEN
    RETURN jsonb_build_object('comp_method','blocked','reason','no registered cohort for this year-make-model');
  END IF;
  SELECT array_agg(vehicle_id) INTO v_ids FROM public.cohort_members(v_subject);

  -- class-matched priced comps: same coarse class as the subject, excluding the subject
  WITH comps AS (
    SELECT m AS vid,
           CASE WHEN public.nuke_build_class(m)->>'build_class' IN ('documented_build','modified') THEN 'build'
                WHEN public.nuke_build_class(m)->>'build_class' = 'stock' THEN 'stock' ELSE 'unknown' END AS cc,
           (SELECT max(final_price) FROM public.comp_eligible_vehicle_events ve WHERE ve.vehicle_id=m AND ve.final_price>0) AS px
    FROM unnest(v_ids) m
    WHERE m <> p_vehicle_id
  )
  SELECT count(*) FILTER (WHERE px IS NOT NULL),
         percentile_cont(0.5) WITHIN GROUP (ORDER BY px),
         percentile_cont(0.25) WITHIN GROUP (ORDER BY px),
         percentile_cont(0.75) WITHIN GROUP (ORDER BY px)
    INTO v_n, v_median, v_p25, v_p75
  FROM comps WHERE cc = v_coarse AND px IS NOT NULL;

  IF coalesce(v_n,0) < v_min_comps THEN
    RETURN jsonb_build_object('comp_method','blocked',
      'reason', format('only %s class-matched priced comps (need %s) — not defensibly priceable yet', coalesce(v_n,0), v_min_comps),
      'subject_class', v_coarse, 'n_class_matched', coalesce(v_n,0));
  END IF;

  RETURN jsonb_build_object(
    'comp_method', 'class_stratified',
    'subject_class', v_coarse,
    'subject_build_class', v_bc->>'build_class',
    'n_class_matched_priced', v_n,
    'value', round(v_median),
    'value_low', round(v_p25), 'value_high', round(v_p75),
    'basis', format('median of %s class-matched (%s) priced comps in the %s %s %s cohort', v_n, v_coarse, v_year, v_make, v_canon),
    'note', 'A build priced against builds, not the class-blind cohort median. UNKNOWN comps excluded until vision classifies them.'
  );
END;
$function$
$body$);

SELECT pg_temp.level('public.vehicle_card_face_live(uuid[])', 'e13b993d88f9b2df1cc6258d96e00c0c', '1b7b0fcec5db1a60db743715948bf0aa', ARRAY[]::text[], $body$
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
$function$
$body$);

COMMIT;
