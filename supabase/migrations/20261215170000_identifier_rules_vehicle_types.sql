-- identifier_rules.vehicle_types and the rule lookup that honours it
--
-- A serial format can belong to one vehicle type (a truck VIN is not judged by car rules).
-- identifier_rule_for_vehicle takes the type; identifier_rule_for_year is its type-blind wrapper.
-- Rules 93-99 are the truck/SUV/van serial formats (Ford 1967-79, Chevrolet 1960-72, Chevrolet/GMC 1972-80, Dodge 1963-71).
-- land_identifier_claims is the live definition, which calls the typed lookup.
--
-- Codifies objects that were applied live (watchdog, 2026-12-08..15) and never committed. Nothing here changes behaviour:
-- every statement is CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition (pg_get_functiondef), or an
-- INSERT ... ON CONFLICT DO NOTHING, so it is a no-op on production and rebuilds the objects on a fresh database.
-- Rollback: supabase/rollbacks/20261215170000_identifier_rules_vehicle_types_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

ALTER TABLE public.identifier_rules ADD COLUMN IF NOT EXISTS vehicle_types text[];

DO $c$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.identifier_rules'::regclass AND conname = 'identifier_rules_vehicle_types_check') THEN
    ALTER TABLE public.identifier_rules ADD CONSTRAINT identifier_rules_vehicle_types_check CHECK (((vehicle_types IS NULL) OR (vehicle_types <@ ARRAY['CAR'::text, 'TRUCK'::text, 'SUV'::text, 'VAN'::text, 'MINIVAN'::text, 'RV'::text, 'MOTORCYCLE'::text, 'ATV'::text, 'BUS'::text, 'OTHER'::text])));
  END IF;
END
$c$;

COMMENT ON COLUMN public.identifier_rules.vehicle_types IS 'canonical_vehicle_type values this serial format applies to (e.g. {TRUCK,SUV,VAN}); NULL = any. Truck and car lines of one make/year used different serial formats, so an unscoped truck rule would wrongly judge car serials.';

INSERT INTO public.identifier_rules (id, make_canonical, model_prefix, kind, series, body_style, coachbuilder, model_year_from, model_year_to, pattern, range_lo, range_hi, citation, created_at, vehicle_types)
VALUES
  (93, 'FORD', '', 'vin', 'Ford truck 11-char 1967-79', NULL, NULL, 1967, 1979, '^[A-Z][0-9]{2}[A-Z0-9][A-Z][A-Z][A-Z0-9][0-9]{4}$', NULL, NULL, '[FDF] fordification.com/tech/VIN67.htm, VIN68.htm, VIN72.htm; fordification.net/tech/vin.htm (src: 1973-1979 Ford Truck Master Parts Catalog, Oct 1979): series 3 (F10/F11/F25/F26/F35/F37, U15 Bronco), engine 1, plant letter 1, 6-char consecutive unit no. (letter + 5 digits; two letters + 4 digits from 1978)', '2026-12-15 03:58:29.980639+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (94, 'CHEVROLET', '', 'vin', 'Chevrolet truck 12-char 1967-72', NULL, NULL, 1967, 1972, '^[CKP][ES][0-9]{2}[0-9][A-Z0-9][0-9]{6}$', NULL, NULL, '[GMCP] gmcpauls.com/1967-1972-chevrolet-vin-number-codes; [JOLT] joltparts.com/pages/chevy-gmc-truck-vin-decoder: chassis C/K/P, engine E/S, GVW 1, model 1, model-year digit (pos 5), plant, 6-digit sequence from 100001', '2026-12-15 03:58:29.980639+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (95, 'CHEVROLET', '', 'vin', 'Chevrolet/GMC truck 13-char 1972-80', NULL, NULL, 1972, 1980, '^C[CKP][A-Z][0-9][0-9][0-9A][A-Z0-9][0-9]{6}$', NULL, NULL, '[GMCP] 1972 VINs begin CC/CK; [JOLT] 1973-80: make C, chassis C/K, engine code, series, body, model year (pos 6, A=1980), plant, 6-digit sequence', '2026-12-15 03:58:29.980639+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (96, 'GMC', '', 'vin', 'Chevrolet/GMC truck 13-char 1973-80', NULL, NULL, 1973, 1980, '^T[CKP][A-Z][0-9][0-9][0-9A][A-Z0-9][0-9]{6}$', NULL, NULL, '[JOLT] joltparts.com/pages/chevy-gmc-truck-vin-decoder 1973-80: make T=GMC, chassis C/K, engine code, series, body, model year (pos 6, A=1980), plant, 6-digit sequence', '2026-12-15 03:58:29.980639+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (97, 'CHEVROLET', '', 'vin', 'Chevrolet truck 12-char 1960-64', NULL, NULL, 1960, 1964, '^[0-9][CKP][0-9]{3}[A-Z0-9][0-9]{6}$', NULL, NULL, '[LSF] lsfab.com/chevy-truck-vin-decoder: 1960-64 e.g. 2C154L100001, model-year digit first (2=1962), chassis C/K, series 3, plant, 6-digit sequence', '2026-12-15 04:53:41.525721+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (98, 'CHEVROLET', '', 'vin', 'Chevrolet truck 12-char 1965-66', NULL, NULL, 1965, 1966, '^[CKP][0-9]{3}[56][A-Z0-9][0-9]{6}$', NULL, NULL, '[LSF] lsfab.com/chevy-truck-vin-decoder: 1965-66 e.g. C1545Z100001, chassis, series 3, model-year digit (pos 5, 5=1965), plant, 6-digit sequence', '2026-12-15 04:53:41.525721+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[]),
  (99, 'DODGE', '', 'vin', 'Dodge truck 10-digit 1963-71', NULL, NULL, 1963, 1971, '^[123][0-9][68][0-9]{7}$', NULL, NULL, '[SWL] sweptlinetruck.com/vindata.php (Standard Catalog data): 1963-71 10-digit serial = model code 2 (D100 11..D300 13, W100 21..WM300 24, P 30-32), cylinders 6/8, 7-digit sequence (1969+ pos 4 = plant) | scoped by vehicle_types {TRUCK,SUV,VAN} so Dodge car serials are not judged', '2026-12-15 04:53:41.525721+00', ARRAY['TRUCK','SUV','VAN','MINIVAN','RV']::text[])
ON CONFLICT (id) DO NOTHING;

DO $sv$
DECLARE m bigint; s record;
BEGIN
  SELECT coalesce(max(id),0) INTO m FROM public.identifier_rules;
  SELECT last_value, is_called INTO s FROM public.identifier_rules_id_seq;
  IF m > 0 AND (s.last_value < m OR (s.last_value = m AND NOT s.is_called)) THEN PERFORM setval('public.identifier_rules_id_seq', m, true); END IF;
END
$sv$;

CREATE OR REPLACE FUNCTION public.identifier_rule_for_vehicle(p_make text, p_model text, p_kind text, p_value text, p_year integer, p_vehicle_type text)
 RETURNS TABLE(rule_id bigint, rule_status text, series text, body_style text, coachbuilder text, model_year_from integer, model_year_to integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  -- Only rules whose model-year span covers p_year (or is within one year: listing year mixes model and build year)
  -- and whose vehicle_types include the vehicle's canonical type (NULL either side = no constraint) judge a value.
  -- Exact-span rules win; no applicable rule -> no_rule (unknown), not out_of_range.
  WITH v AS (SELECT upper(regexp_replace(coalesce(p_value,''), '[\s\-/.]', '', 'g')) AS n),
  r AS (SELECT ir.*, CASE WHEN p_year IS NULL OR p_year BETWEEN coalesce(ir.model_year_from,-1) AND coalesce(ir.model_year_to,9999) THEN 0 ELSE 1 END AS edge
        FROM identifier_rules ir
        WHERE ir.make_canonical = upper(public.normalize_make(p_make)) AND ir.kind = p_kind
          AND lower(coalesce(p_model,'')) LIKE ir.model_prefix || '%'
          AND (ir.vehicle_types IS NULL OR p_vehicle_type IS NULL OR upper(p_vehicle_type) = ANY(ir.vehicle_types))
          AND (p_year IS NULL OR p_year BETWEEN coalesce(ir.model_year_from, -1) - 1 AND coalesce(ir.model_year_to, 9999) + 1)),
  hit AS (SELECT r.* FROM r, v WHERE v.n ~ r.pattern AND (r.range_lo IS NULL OR (v.n ~ '^[0-9]+$' AND v.n::bigint BETWEEN r.range_lo AND r.range_hi)))
  (SELECT hit.id, 'in_range'::text, hit.series, hit.body_style, hit.coachbuilder, hit.model_year_from, hit.model_year_to FROM hit ORDER BY hit.edge, hit.id LIMIT 1)
  UNION ALL
  SELECT NULL::bigint, CASE WHEN EXISTS (SELECT 1 FROM r WHERE r.edge = 0) THEN 'out_of_range' ELSE 'no_rule' END, NULL, NULL, NULL, NULL, NULL
  WHERE NOT EXISTS (SELECT 1 FROM hit)
$function$;

CREATE OR REPLACE FUNCTION public.identifier_rule_for_year(p_make text, p_model text, p_kind text, p_value text, p_year integer)
 RETURNS TABLE(rule_id bigint, rule_status text, series text, body_style text, coachbuilder text, model_year_from integer, model_year_to integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$ SELECT * FROM public.identifier_rule_for_vehicle(p_make, p_model, p_kind, p_value, p_year, NULL) $function$;

CREATE OR REPLACE FUNCTION public.land_identifier_claims(p_vehicle_id uuid, p_read jsonb, p_source_url text, p_extractor text, p_source_kind text DEFAULT 'listing_text'::text, p_source_image_id uuid DEFAULT NULL::uuid, p_run_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v record; c jsonb; n int := 0; rr record; v_rule_body text; v_body text;
  image_row record; cited jsonb := p_read->'cited_vin'; yr_index integer; vin_read jsonb;
  fields_written integer := 0; identifiers_written integer := 0;
BEGIN
  -- The source attachment and both evidence writes share one transaction. A
  -- concurrent unfile/reassignment must acquire this same image row lock.
  -- Lock photo before vehicle, matching attribution and image bookkeeping.
  IF p_source_kind = 'photo' THEN
    SELECT id, vehicle_id, image_url, is_superseded INTO image_row
      FROM vehicle_images WHERE id=p_source_image_id FOR UPDATE;
    IF image_row.id IS NULL OR image_row.vehicle_id IS DISTINCT FROM p_vehicle_id
       OR image_row.is_superseded IS TRUE
       OR ((p_source_url IS NOT NULL OR cited IS NOT NULL) AND image_row.image_url IS DISTINCT FROM p_source_url) THEN
      RETURN jsonb_build_object('status','source_image_changed');
    END IF;
    -- photo_land_classification historically omits its URL. Bind that existing
    -- caller to the locked source for future reads; cited_vin still requires its
    -- original URL above so stale classifier text cannot cite a replacement.
    p_source_url := image_row.image_url;
  END IF;
  SELECT id, make, model, year, vin, canonical_vehicle_type FROM vehicles WHERE id = p_vehicle_id FOR UPDATE INTO v;
  IF v.id IS NULL THEN RETURN jsonb_build_object('status','no_vehicle'); END IF;
  IF cited IS NOT NULL THEN
    -- Optional, bounded input to this existing writer, currently only for the
    -- new pre-1981 physical-VIN path. Legacy callers retain their old envelope.
    IF p_source_kind IS DISTINCT FROM 'photo' OR jsonb_typeof(cited) IS DISTINCT FROM 'object'
       OR jsonb_typeof(p_read->'identifiers') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_read->'identifiers') <> 1 THEN
      RETURN jsonb_build_object('status','invalid_vin_citation');
    END IF;
    vin_read := p_read->'identifiers'->0;
    IF vin_read->>'kind' IS DISTINCT FROM 'vin'
       OR cited->>'admission_basis' IS DISTINCT FROM 'pre1981_physical_plate'
       OR cited->>'evidence_role' NOT IN ('vehicle_vin_plate','vehicle_vin_stamp')
       OR coalesce(cited->>'evidence_role','')=''
       OR cited->'checksum_ok' IS DISTINCT FROM 'null'::jsonb
       OR cited->>'checksum_status' IS DISTINCT FROM 'not_applicable_pre1981'
       OR jsonb_typeof(cited->'confidence') IS DISTINCT FROM 'number'
       OR (cited->>'confidence')::numeric NOT BETWEEN 0.9 AND 1
       OR coalesce(length(vin_read->>'value'),0) NOT BETWEEN 5 AND 16
       OR NOT ((vin_read->>'value') = ANY(regexp_split_to_array(upper(coalesce(vin_read->>'quote','')), '[^A-Z0-9]+')))
       OR length(coalesce(vin_read->>'quote','')) > 400 THEN
      RETURN jsonb_build_object('status','invalid_vin_citation');
    END IF;
    SELECT * INTO rr FROM identifier_rule_for(v.make,v.model,'vin',vin_read->>'value');
    -- Same registered layouts as 20261023000700_identifier_rules_pre1981_seed.
    yr_index := CASE rr.series WHEN 'GM 13-char 1965-71' THEN 6 WHEN 'GM 13-char 1971' THEN 6
      WHEN 'GM 13-char 1972-80' THEN 6 WHEN 'Chevrolet 12-char 1960-64' THEN 1
      WHEN 'Ford 11-char 1960-80' THEN 1 WHEN 'Mopar 13-char 1966-80' THEN 6 END;
    IF v.year IS NULL OR v.year NOT BETWEEN 1886 AND 1980
       OR rr.rule_status IS DISTINCT FROM 'in_range' OR yr_index IS NULL
       OR rr.model_year_from IS NULL OR rr.model_year_to IS NULL
       OR v.year NOT BETWEEN rr.model_year_from AND rr.model_year_to
       OR substring(vin_read->>'value',yr_index,1) IS DISTINCT FROM (v.year % 10)::text
       OR cited->>'model_year_context' IS DISTINCT FROM v.year::text
       OR cited->>'identifier_rule_id' IS DISTINCT FROM rr.rule_id::text
       OR cited->>'identifier_rule_series' IS DISTINCT FROM rr.series
       OR (nullif(btrim(v.vin),'') IS NOT NULL
           AND regexp_replace(upper(v.vin),'[[:space:]/.\-]','','g') IS DISTINCT FROM vin_read->>'value') THEN
      RETURN jsonb_build_object('status','vin_context_changed');
    END IF;
    INSERT INTO field_evidence(vehicle_id,field_name,proposed_value,source_type,source_confidence,extraction_context,raw_extraction_data)
    VALUES(p_vehicle_id,'vin',vin_read->>'value','ai_visual',79,
      left('photo-pipeline VIN (pre1981_physical_plate): '||(vin_read->>'quote'),400),
      jsonb_build_object('photo_id',p_source_image_id,'image_id',p_source_image_id,'image_url',image_row.image_url,
        'quote',vin_read->>'quote','confidence',cited->'confidence','checksum_ok',NULL,
        'checksum_status','not_applicable_pre1981','identifier_kind','vin','evidence_role',cited->>'evidence_role',
        'admission_basis','pre1981_physical_plate','model_year_context',v.year,'model_year_basis','vehicles.year',
        'identifier_rule_id',rr.rule_id,'identifier_rule_series',rr.series,'extractor',p_extractor,
        'prompt_version',left(cited->>'prompt_version',80)))
    ON CONFLICT (vehicle_id,field_name,source_type,proposed_value) DO NOTHING;
    GET DIAGNOSTICS fields_written = ROW_COUNT;
  END IF;
  FOR c IN SELECT * FROM jsonb_array_elements(coalesce(p_read->'identifiers','[]')) LOOP
    SELECT * INTO rr FROM identifier_rule_for_vehicle(v.make, v.model, c->>'kind', c->>'value', v.year, v.canonical_vehicle_type); -- watchdog 2026-12-15: rules scoped by vehicle_types -- watchdog 2026-12-14: judge only by rules covering the car's model year
    INSERT INTO vehicle_identifiers (vehicle_id, kind, value, make_canonical, source_kind, source_url, source_image_id, quote,
      extractor, run_id, confidence, rule_id, rule_status)
    VALUES (p_vehicle_id, c->>'kind', c->>'value', upper(normalize_make(v.make)), p_source_kind, p_source_url, p_source_image_id,
      left(c->>'quote', 400), p_extractor, p_run_id,
      least(1, greatest(0, (c->>'confidence')::numeric + CASE WHEN rr.rule_status = 'in_range' THEN 0.1 WHEN rr.rule_status = 'out_of_range' THEN -0.3 ELSE 0 END)),
      rr.rule_id, CASE WHEN c->>'value' IS NULL THEN 'unchecked' ELSE rr.rule_status END)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n = ROW_COUNT;
    identifiers_written := identifiers_written + n;
    IF c->>'kind' = 'chassis' AND rr.rule_status = 'in_range' THEN v_rule_body := coalesce(v_rule_body, rr.body_style); END IF;
  END LOOP;
  -- Body-style precedence: title, then the chassis rule range, then description text.
  v_body := CASE WHEN p_read->>'body_style_basis' = 'title' THEN p_read->>'body_style'
                 ELSE coalesce(v_rule_body, p_read->>'body_style') END;
  -- Vehicle labels: fill only when empty; never overwrite a human or earlier value.
  UPDATE vehicles SET
    is_replica = coalesce(is_replica, CASE WHEN (p_read->>'is_replica')::boolean THEN true END),
    replica_quote = coalesce(replica_quote, p_read->>'replica_quote'),
    numbers_state = coalesce(numbers_state, p_read->>'numbers_claim'),
    numbers_quote = coalesce(numbers_quote, p_read->>'numbers_quote'),
    numbers_documented_by = coalesce(numbers_documented_by, nullif(ARRAY(SELECT jsonb_array_elements_text(p_read->'documented_by')), '{}')),
    canonical_body_style = coalesce(canonical_body_style, CASE WHEN (p_read->>'is_replica')::boolean THEN NULL ELSE v_body END),
    body_style_quote = coalesce(body_style_quote, p_read->>'body_style_quote')
  WHERE id = p_vehicle_id;
  RETURN jsonb_build_object('status','ok','field_evidence',fields_written,'identifiers',identifiers_written);
END $function$;

COMMIT;
