-- Undo of 20261230235850_card_headline_cylinders: the headline and the parser as they were.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

DO $hyphen$
DECLARE
  target regprocedure;
  body text;
BEGIN
  FOREACH target IN ARRAY ARRAY['public.card_listing_engine_phrase(text,text)'::regprocedure] LOOP
    body := pg_get_functiondef(target);
    CONTINUE WHEN position('((?:[1-9]\.[0-9])[\s-]?(?:l|liter|litre|ltr)\y' IN body) = 0;
    IF cardinality(string_to_array(body, $a$((?:[1-9]\.[0-9])[\s-]?(?:l|liter|litre|ltr)\y$a$)) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this change', target;
    END IF;
    body := replace(body, $a$((?:[1-9]\.[0-9])[\s-]?(?:l|liter|litre|ltr)\y$a$, $b$((?:[1-9]\.[0-9])\s?(?:l|liter|litre|ltr)\y$b$);
    EXECUTE body;
  END LOOP;
END
$hyphen$;

DO $headline$
DECLARE
  target regprocedure;
  body text;
BEGIN
  FOREACH target IN ARRAY ARRAY['public.vehicle_card_face_fold_compute(uuid[])'::regprocedure, 'public.vehicle_card_face_live(uuid[])'::regprocedure] LOOP
    body := pg_get_functiondef(target);
    CONTINUE WHEN position('type_cylinders' IN body) = 0;
    IF cardinality(string_to_array(body, $a$           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed,
           coalesce((substring(btrim(v0.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int,
                    (substring(btrim(v0.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int) AS type_cylinders
      FROM v0
$a$)) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this change', target;
    END IF;
    body := replace(body, $a$           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed,
           coalesce((substring(btrim(v0.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int,
                    (substring(btrim(v0.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int) AS type_cylinders
      FROM v0
$a$, $b$           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed
      FROM v0
$b$);
    IF cardinality(string_to_array(body, $a$              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              WHEN v.type_cylinders > 0 THEN v.type_cylinders::text
              WHEN (v.sp->>'cylinders')::int > 0 THEN v.sp->>'cylinders'
              ELSE v.year::text END,
$a$)) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this change', target;
    END IF;
    body := replace(body, $a$              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              WHEN v.type_cylinders > 0 THEN v.type_cylinders::text
              WHEN (v.sp->>'cylinders')::int > 0 THEN v.sp->>'cylinders'
              ELSE v.year::text END,
$a$, $b$              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              ELSE v.year::text END,
$b$);
    IF cardinality(string_to_array(body, $a$              WHEN v.k_cylinders > 0 OR v.type_cylinders > 0 OR (v.sp->>'cylinders')::int > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
$a$)) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this change', target;
    END IF;
    body := replace(body, $a$              WHEN v.k_cylinders > 0 OR v.type_cylinders > 0 OR (v.sp->>'cylinders')::int > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
$a$, $b$              WHEN v.k_cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
$b$);
    IF cardinality(string_to_array(body, $a$              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.type_cylinders > 0 THEN 'vehicles.engine_type'
              WHEN (v.sp->>'cylinders')::int > 0 THEN 'listing.description (stated)'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
$a$)) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this change', target;
    END IF;
    body := replace(body, $a$              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.type_cylinders > 0 THEN 'vehicles.engine_type'
              WHEN (v.sp->>'cylinders')::int > 0 THEN 'listing.description (stated)'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
$a$, $b$              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
$b$);
    EXECUTE body;
  END LOOP;
END
$headline$;
COMMIT;
