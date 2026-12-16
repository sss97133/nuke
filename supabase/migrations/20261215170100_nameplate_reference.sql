-- Cited nameplate references: vin_series_nameplates and nameplate_vehicle_types
--
-- vin_series_nameplates: pre-1981 VIN series/body prefixes -> factory nameplate (lowest priority wins), read by vin_series_nameplate().
-- nameplate_vehicle_types: cited nameplate -> canonical_vehicle_type, read by apply_nameplate_type_basis(), which types a vehicle
-- whose type was only guessed from body text or a source bucket. Both tables are small reference tables; their rows are seeded here.
--
-- Codifies objects that were applied live (watchdog, 2026-12-08..15) and never committed. Nothing here changes behaviour:
-- every statement is CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition (pg_get_functiondef), or an
-- INSERT ... ON CONFLICT DO NOTHING, so it is a no-op on production and rebuilds the objects on a fresh database.
-- Rollback: supabase/rollbacks/20261215170100_nameplate_reference_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

CREATE TABLE IF NOT EXISTS public.vin_series_nameplates (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  make_canonical text NOT NULL,
  model_year_from integer NOT NULL,
  model_year_to integer NOT NULL,
  vin_pattern text NOT NULL,
  priority integer NOT NULL DEFAULT 100,
  nameplate text NOT NULL,
  model_aliases text[] NOT NULL,
  citation text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  CONSTRAINT vin_series_nameplates_check CHECK ((model_year_from <= model_year_to)),
  CONSTRAINT vin_series_nameplates_citation_check CHECK ((length(citation) > 0)),
  CONSTRAINT vin_series_nameplates_model_aliases_check CHECK ((cardinality(model_aliases) > 0))
);
ALTER TABLE public.vin_series_nameplates ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.vin_series_nameplates IS 'vin_series_nameplates_v1_20261215: cited pre-1981 VIN series/body prefixes -> factory nameplate, so model text, listing titles and copied listings can be checked against the VIN. Lowest priority wins.';

CREATE TABLE IF NOT EXISTS public.nameplate_vehicle_types (
  id bigserial PRIMARY KEY,
  make text NOT NULL,
  model_pattern text NOT NULL,
  year_from integer,
  year_to integer,
  canonical_vehicle_type text NOT NULL REFERENCES public.canonical_vehicle_types(canonical_name),
  overrides_types text[] NOT NULL DEFAULT '{CAR}'::text[],
  source_url text NOT NULL,
  cited_rule text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  CONSTRAINT nameplate_vehicle_types_check CHECK (((year_from IS NULL) OR (year_to IS NULL) OR (year_from <= year_to)))
);
ALTER TABLE public.nameplate_vehicle_types ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.nameplate_vehicle_types IS 'Cited nameplate -> canonical_vehicle_type reference (nameplate_vehicle_types_v1_20261215). Used by apply_nameplate_type_basis to type vehicles whose type was only guessed from recorded body text (Wagon/Roadster/Convertible -> CAR), a source bucket, or nothing. Never overrides VIN factory reference, category evidence or make domain.';

INSERT INTO public.vin_series_nameplates (id, make_canonical, model_year_from, model_year_to, vin_pattern, priority, nameplate, model_aliases, citation, created_at, retired_at) OVERRIDING SYSTEM VALUE
VALUES
  (1, 'CHEVROLET', 1970, 1971, '^13857[0-9][A-Z0-9][0-9]{6}$', 10, 'Monte Carlo', ARRAY['monte carlo','monte-carlo','montecarlo']::text[], '[CW-CHEVELLE] macswebs.com/chevelleworld/misc/family_tree.htm (1965-71 series 131-138 Chevelle 300/300 Deluxe/Malibu/Malibu SS/Concours/SS396; 13857 Monte Carlo 1970-72)', '2026-12-15 07:25:25.673903+00', NULL),
  (2, 'CHEVROLET', 1965, 1971, '^13[1-8]80[0-9][A-Z0-9][0-9]{6}$', 20, 'El Camino', ARRAY['el camino','elcamino','el-camino']::text[], '[CAMINOWORLD] macswebs.com/caminoworld/7072/72/vin.html; chevelles.com thread 26414 (1968 El Camino VIN 136808B230640, body 80 on Chevelle series)', '2026-12-15 07:25:25.673903+00', NULL),
  (3, 'CHEVROLET', 1965, 1971, '^13[1-8][0-9]{2}[0-9][A-Z0-9][0-9]{6}$', 30, 'Chevelle', ARRAY['chevelle','malibu','ss 396','ss396','concours','nomad','greenbrier','300 deluxe']::text[], '[CW-CHEVELLE] macswebs.com/chevelleworld/misc/family_tree.htm (1965-71 series 131-138 Chevelle 300/300 Deluxe/Malibu/Malibu SS/Concours/SS396; 13857 Monte Carlo 1970-72)', '2026-12-15 07:25:25.673903+00', NULL),
  (4, 'CHEVROLET', 1967, 1971, '^12[34][0-9]{2}[0-9][A-Z0-9][0-9]{6}$', 30, 'Camaro', ARRAY['camaro','z28','z/28','z-28']::text[], '[CW-CAMARO] macswebs.com/chevyworld/decode/vin/camaro_6769_vin_decode.html (1 Chevrolet; 23 Camaro L6, 24 Camaro V8; e.g. 124377N123456)', '2026-12-15 07:25:25.673903+00', NULL),
  (5, 'CHEVROLET', 1965, 1971, '^11[1-8][0-9]{2}[0-9][A-Z0-9][0-9]{6}$', 30, 'Chevy II / Nova', ARRAY['nova','chevy ii','chevy 2','chevy-ii','chevyii','yenko deuce','deuce']::text[], '[JOLT-NOVA] joltparts.com/pages/nova-impala-vin-decoder (1965-71: pos1 1=Chevrolet; pos2-3 series 11/13/14 Chevy II-Nova, 15/16 Nova, 17/18 Nova SS; full-size 53-56 Biscayne/Bel Air, 63-68 Impala/Impala SS/Caprice)', '2026-12-15 07:25:25.673903+00', NULL),
  (6, 'CHEVROLET', 1965, 1971, '^1(5[3-6]|6[3-8])[0-9]{2}[0-9][A-Z0-9][0-9]{6}$', 30, 'Full-size Chevrolet (Biscayne/Bel Air/Impala/Caprice)', ARRAY['impala','bel air','belair','bel-air','biscayne','caprice','kingswood','townsman','brookwood','ss 427','ss427']::text[], '[JOLT-NOVA] joltparts.com/pages/nova-impala-vin-decoder (1965-71: pos1 1=Chevrolet; pos2-3 series 11/13/14 Chevy II-Nova, 15/16 Nova, 17/18 Nova SS; full-size 53-56 Biscayne/Bel Air, 63-68 Impala/Impala SS/Caprice)', '2026-12-15 07:25:25.673903+00', NULL),
  (7, 'CHEVROLET', 1968, 1971, '^194[0-9]{2}[0-9][A-Z0-9][0-9]{6}$', 30, 'Corvette', ARRAY['corvette','stingray','sting ray','sting-ray']::text[], '[VETTEFACTS] vettefacts.com/VINDecoder (1968-72 Corvette serial e.g. 194377S100001: 1 Chevrolet, 94 Corvette)', '2026-12-15 07:25:25.673903+00', NULL)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.nameplate_vehicle_types (id, make, model_pattern, year_from, year_to, canonical_vehicle_type, overrides_types, source_url, cited_rule, run_id, created_at, retired_at)
VALUES
  (1, 'Ford', '^bronco( |$|-|ii)', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_Bronco', 'Ford Bronco (1966-96, 2021-) and Bronco II/Sport are sport utility vehicles; body text Wagon/Roadster/Convertible names the Bronco top configuration, not a passenger car', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (2, 'Chevrolet', '^suburban\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_Suburban', 'Chevrolet Suburban is a truck-based carryall/SUV line since 1935; Wagon body text is its carryall body, not a passenger car (Plymouth Suburban excluded by make)', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (3, 'GMC', '^suburban\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_Suburban', 'GMC Suburban is the GMC-badged Suburban carryall/SUV (covered in the Chevrolet Suburban article)', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (4, 'Chevrolet', '^(k-?5 )?blazer\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet (K5) Blazer is a sport utility vehicle; its removable-top body is sometimes listed as Convertible', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (5, 'Ford', '^(e-?series|e-?(100|150|250|350)|econoline)\y', NULL, NULL, 'VAN', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_E-Series', 'Ford Econoline/E-Series is a van line; Wagon body text is its passenger-van body (Econoline pickups list as Pickup/Truck and are not overridden)', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (6, 'Ford', '^f-? ?(1|2|3)(00|50)\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_F-Series', 'Ford F-100/F-150/F-250/F-350 are F-Series trucks', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (7, 'Chevrolet', '^(c|k)-? ?(10|20|30|1500|2500|3500)\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K 10-30 / 1500-3500 are C/K series trucks', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (8, 'Jeep', '^(grand )?wagoneer\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Jeep_Wagoneer_(SJ)', 'Jeep (Grand) Wagoneer is a sport utility vehicle; Wagon body text is its body, not a passenger car', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (9, 'International', '^scout\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/International_Harvester_Scout', 'International Harvester Scout is an off-road/sport utility vehicle', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (10, 'Toyota', '^(fj ?(40|45|55|60|62|80)\y|land cruiser)', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Toyota_Land_Cruiser', 'Toyota Land Cruiser (incl. FJ40/45/55/60/62/80) is a four-wheel-drive sport utility line', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (11, 'Dodge', '^power wagon\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Dodge_Power_Wagon', 'Dodge Power Wagon is a four-wheel-drive truck line', 'nameplate_vehicle_types_v1_20261215', '2026-12-15 09:02:56.194738+00', NULL),
  (12, 'Chevrolet', '^tahoe\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe is a full-size SUV', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (13, 'Chevrolet', '^s-? ?10\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_S-10', 'Chevrolet S-10 is a compact pickup truck (S-10 Blazer matched by the Blazer rule first only when model starts with Blazer)', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (14, 'Chevrolet', '^silverado\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado is a pickup truck line', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (15, 'GMC', '^sierra\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/GMC_Sierra', 'GMC Sierra is a pickup truck line', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (16, 'GMC', '^(k-?5 )?jimmy\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/GMC_Jimmy', 'GMC Jimmy is the GMC sport utility vehicle (K5/S-15)', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (17, 'GMC', '^yukon\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/GMC_Yukon', 'GMC Yukon is a full-size SUV', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (18, 'Ford', '^ranger\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_Ranger', 'Ford Ranger is a pickup truck (Edsel Ranger is a different make)', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (19, 'Ford', '^explorer\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_Explorer', 'Ford Explorer is a sport utility vehicle (Explorer Sport Trac pickup listed as Pickup is not overridden)', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (20, 'Ford', '^expedition\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ford_Expedition', 'Ford Expedition is a full-size SUV', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (21, 'Dodge', '^ramcharger\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Dodge_Ramcharger', 'Dodge Ramcharger is a sport utility vehicle', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (22, 'Dodge', '^(ram (1500|2500|3500)|d-? ?(100|150|200|250|300|350))\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Ram_pickup', 'Dodge Ram 1500-3500 and D-series are pickup trucks (Ram Van/Wagon excluded)', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (23, 'Jeep', '^(cj-? ?[2-8][a-z]?|wrangler|scrambler)\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Jeep_CJ', 'Jeep CJ, Scrambler and Wrangler are off-road utility vehicles (SUV); Roadster/Convertible body text is the open body', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (24, 'Jeep', '^(grand )?cherokee\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Jeep_Cherokee', 'Jeep (Grand) Cherokee is a sport utility vehicle', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (25, 'Toyota', '^4-?runner\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Toyota_4Runner', 'Toyota 4Runner is a sport utility vehicle', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (26, 'Land Rover', '^defender\y', NULL, NULL, 'SUV', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Land_Rover_Defender', 'Land Rover Defender is a four-wheel-drive off-road utility vehicle', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (27, 'Toyota', '^tacoma\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Toyota_Tacoma', 'Toyota Tacoma is a pickup truck', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (28, 'Toyota', '^tundra\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Toyota_Tundra', 'Toyota Tundra is a full-size pickup truck', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL),
  (29, 'Toyota', '^hilux\y', NULL, NULL, 'TRUCK', ARRAY['CAR']::text[], 'https://en.wikipedia.org/wiki/Toyota_Hilux', 'Toyota Hilux is a pickup truck line', 'nameplate_vehicle_types_v2_20261215', '2026-12-15 09:25:06.309582+00', NULL)
ON CONFLICT (id) DO NOTHING;

DO $sv$
DECLARE m bigint; s record;
BEGIN
  SELECT coalesce(max(id),0) INTO m FROM public.nameplate_vehicle_types;
  SELECT last_value, is_called INTO s FROM public.nameplate_vehicle_types_id_seq;
  IF m > 0 AND (s.last_value < m OR (s.last_value = m AND NOT s.is_called)) THEN PERFORM setval('public.nameplate_vehicle_types_id_seq', m, true); END IF;
END
$sv$;

DO $sv$
DECLARE m bigint; s record;
BEGIN
  SELECT coalesce(max(id),0) INTO m FROM public.vin_series_nameplates;
  SELECT last_value, is_called INTO s FROM public.vin_series_nameplates_id_seq;
  IF m > 0 AND (s.last_value < m OR (s.last_value = m AND NOT s.is_called)) THEN PERFORM setval('public.vin_series_nameplates_id_seq', m, true); END IF;
END
$sv$;

CREATE OR REPLACE FUNCTION public.vin_series_nameplate(p_make text, p_vin text, p_year integer)
 RETURNS TABLE(id bigint, nameplate text, model_aliases text[])
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT n.id, n.nameplate, n.model_aliases FROM public.vin_series_nameplates n
   WHERE n.retired_at IS NULL AND n.make_canonical = upper(public.normalize_make(p_make))
     AND (p_year IS NULL OR p_year BETWEEN n.model_year_from - 1 AND n.model_year_to + 1)
     AND upper(regexp_replace(coalesce(p_vin,''), '[\s\-/.]', '', 'g')) ~ n.vin_pattern
   ORDER BY n.priority, n.id LIMIT 1 $function$;

CREATE OR REPLACE FUNCTION public.text_names_nameplate(p_text text, p_aliases text[])
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT EXISTS (SELECT 1 FROM unnest(p_aliases) a WHERE lower(coalesce(p_text,'')) LIKE '%' || a || '%') $function$;

CREATE OR REPLACE FUNCTION public.apply_nameplate_type_basis(p_vehicle_id uuid, r jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
-- nameplate_type_basis_v1_20261215: a cited nameplate reference (nameplate_vehicle_types) types a vehicle whose type was only
-- guessed from recorded body text, a source bucket, or nothing. Never overrides vin_factory_reference, category_evidence or
-- make_domain. The body style is kept; a remaining body/type disagreement is left visible for the body/type assay.
DECLARE v record; n record;
BEGIN
  IF coalesce(r->>'type_basis','unavailable') NOT IN ('recorded_body_style','source_listing_bucket','unavailable') THEN RETURN r; END IF;
  SELECT make, model, year INTO v FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND OR nullif(btrim(v.model),'') IS NULL THEN RETURN r; END IF;
  SELECT * INTO n FROM public.nameplate_vehicle_types x
   WHERE x.retired_at IS NULL AND lower(btrim(coalesce(v.make,''))) = lower(x.make) AND btrim(v.model) ~* x.model_pattern
     AND (x.year_from IS NULL OR v.year >= x.year_from) AND (x.year_to IS NULL OR v.year <= x.year_to)
     AND (r->>'canonical_vehicle_type' IS NULL OR r->>'canonical_vehicle_type' = ANY(x.overrides_types))
   ORDER BY x.id LIMIT 1;
  IF NOT FOUND OR n.canonical_vehicle_type IS NOT DISTINCT FROM r->>'canonical_vehicle_type' THEN RETURN r; END IF;
  RETURN r || jsonb_build_object('canonical_vehicle_type', n.canonical_vehicle_type, 'type_basis', 'nameplate_reference',
    'nameplate_basis', jsonb_build_object('rule_id', n.id, 'make', n.make, 'model_pattern', n.model_pattern, 'source_url', n.source_url,
      'cited_rule', n.cited_rule, 'run_id', n.run_id, 'table', 'nameplate_vehicle_types',
      'superseded_type', r->>'canonical_vehicle_type', 'superseded_basis', r->>'type_basis', 'policy', 'nameplate_type_basis_v1_20261215'));
END $function$;

COMMIT;
