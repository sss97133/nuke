-- Contract for 20261201120000_vehicle_claim_verification (empty disposable PG17; dependencies stubbed, fixtures synthetic).
-- Run: psql -v ON_ERROR_STOP=1 -f this file after 20261124193900_code_reading_polarity.sql is applied on the stubs below
-- (the file applies both). Asserts: lettering / tribute / reference / negated spans are not assertions; a lettering-derived
-- engine_cid reading is excluded; a stamped non-claim block casting contradicts; a cited claim casting supports; an
-- aftermarket carb number is neutral; the VIN engine character decides factory origin; no evidence is unknown.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, vin text, description text, listing_title text,
  title text, highlights text, bat_listing_title text, equipment text, modifications text, numbers_quote text);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), content_text text, confidence_score numeric,
  structured_data jsonb, is_superseded boolean DEFAULT false);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY, comment_text text);
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY, proposed_value text);
CREATE TABLE public.vehicle_code_readings (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), kind text, code text, state text, origin_table text,
  origin_id uuid, origin_column text, match_offset int, match_text text, pattern_key text, confidence numeric);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_identifiers (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), kind text, value text, confidence numeric,
  source_image_id uuid REFERENCES public.vehicle_images (id), source_kind text, superseded_at timestamptz);
CREATE TABLE public.receipts (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.receipt_items (id uuid PRIMARY KEY, receipt_id uuid REFERENCES public.receipts (id), description text);
CREATE TABLE public.vehicle_decode_rules (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text, make text, model text, code text,
  year_min int, year_max int, qualifiers jsonb DEFAULT '{}', value jsonb, citation_url text, citation_title text, citation_locator text,
  cited_on date, superseded_at timestamptz);
CREATE TABLE public.data_set_kind_properties (set_kind text PRIMARY KEY, exclusive boolean);
INSERT INTO public.data_set_kind_properties VALUES ('engine_cid', true);
CREATE FUNCTION public.data_set_code_candidates_v1(p_vehicles uuid[], p_kinds text[] DEFAULT NULL)
RETURNS TABLE(set_kind text, code text, basis_id uuid) LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  WITH crd AS (
    SELECT r.id, r.kind, r.code
      FROM public.vehicle_code_readings r
     WHERE r.state = 'active' AND (p_kinds IS NULL OR r.kind = ANY (p_kinds))),
  keyed AS (SELECT * FROM crd WHERE true)
  SELECT k.kind, k.code, k.id FROM keyed k
$function$;
\ir ../migrations/20261124193900_code_reading_polarity.sql
-- the 20261124195200 pattern for candidates_reference_after (its model_fold_logic_key patch is not stubbed here)
UPDATE public.code_reading_polarity_rules
   SET pattern = $r$^\W*(?!with\y)(\w+\W+){0,1}(optional|available|offered)\y(?!\W+(at|here|by|on|through|for)\y)$r$
 WHERE rule_key = 'candidates_reference_after';
\ir ../migrations/20261201120000_vehicle_claim_verification.sql

-- reference rows (same codes and sources as the live cited rows)
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, year_min, year_max, value, citation_url, citation_title) VALUES
 ('vin_format', 'Pontiac', NULL, 'gm_1972_1980_car_vin_v1', 1972, 1980,
  '{"regex":"^2[A-Z][0-9]{2}[A-Z][2-9A][A-Z][0-9]{6}$","positions":{"engine":[5,1]}}', 'https://example.test/vin', 'VIN format'),
 ('vin_engine_char', 'Pontiac', 'Firebird', 'X', 1973, 1973, '{"application":"Super Duty","displacement_ci":455}', 'https://example.test/demauro', 'DeMauro 1994'),
 ('vin_engine_char', 'Pontiac', 'Firebird', 'D', 1973, 1973, '{"cylinders":6,"displacement_ci":250}', 'https://example.test/demauro', 'DeMauro 1994'),
 ('block_casting', 'Pontiac', NULL, '490132', 1973, 1973, '{"note":"SD · 4-bolt","displacement_ci":455}', 'https://example.test/butler', 'Butler'),
 ('block_casting', 'Pontiac', NULL, '9799140', 1970, 1970, '{"displacement_ci":455}', 'https://example.test/butler', 'Butler'),
 ('engine_stamp_code', 'Pontiac', NULL, 'ZJ', 1973, 1973, '{"application":"Super Duty"}', 'https://example.test/demauro', 'DeMauro 1994'),
 ('engine_stamp_code', 'Pontiac', NULL, 'YH', 1970, 1970, '{"rpo":"L-75","displacement_ci":455}', 'https://example.test/pp', 'Parts Place'),
 ('carburetor_part_number', 'Pontiac', NULL, '7043273', 1973, 1973, '{"application":"Super Duty"}', 'https://example.test/demauro', 'DeMauro 1994'),
 ('head_code', 'Pontiac', NULL, '16', 1973, 1973, '{"application":"Super Duty"}', 'https://example.test/demauro', 'DeMauro 1994'),
 ('exhaust_manifold_casting', 'Pontiac', NULL, '490802', 1973, 1973, '{"application":"Super Duty"}', 'https://example.test/demauro', 'DeMauro 1994');

-- vehicle A: tribute (base VIN, 1970 block, SD lettering); vehicle B: real casting reading; vehicle C: nothing
INSERT INTO public.vehicles (id, year, make, model, vin) VALUES
 ('a0000000-0000-0000-0000-000000000001', 1973, 'Pontiac', 'Firebird', '2S87D3N100001'),
 ('b0000000-0000-0000-0000-000000000001', 1973, 'Pontiac', 'Firebird', '2V87X3N100002'),
 ('c0000000-0000-0000-0000-000000000001', 1973, 'Pontiac', 'Firebird', NULL);
INSERT INTO public.vehicle_images VALUES ('e0000000-0000-0000-0000-000000000009');
INSERT INTO public.vehicle_identifiers VALUES
 ('d0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'vin', '2S87D3N100001', 1.0, 'e0000000-0000-0000-0000-000000000009', 'photo', NULL);
INSERT INTO public.vehicle_observations (id, vehicle_id, content_text, confidence_score, structured_data) VALUES
 ('0a000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001',
  'Block casting 9799140 is a 1970 Pontiac 455 block (casting guide); the 1973-74 SD-455 block is 490132, so this is not an SD block.', 0.6,
  '{"image_id":"e0000000-0000-0000-0000-000000000001","visual_relation":"direct_code"}'),
 ('0a000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001',
  'A close side view shows SD-455 lettering on the red shaker. The hood carries an SD-455-lettered scoop.', 0.6,
  '{"image_id":"e0000000-0000-0000-0000-000000000002"}'),
 ('0a000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000001',
  'An engine pad shows a readable YH stamp below a faint numeric line. The ID stamp is unreadable.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000003"}'),
 ('0a000000-0000-0000-0000-000000000004', 'a0000000-0000-0000-0000-000000000001',
  'The mounted carburetor bears a UREMCO 14-4164 remanufactured label.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000004"}'),
 ('0a000000-0000-0000-0000-000000000005', 'a0000000-0000-0000-0000-000000000001',
  'The installed exhaust manifold carries raised 9796992 beside the block.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000005"}'),
 ('0b000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001',
  'Block casting 490132 is cast on the rear of the block.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000011","visual_relation":"direct_code"}'),
 ('0b000000-0000-0000-0000-000000000002', 'b0000000-0000-0000-0000-000000000001',
  'A second photo: block casting 490132 cast near the distributor.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000012"}'),
 ('0b000000-0000-0000-0000-000000000003', 'b0000000-0000-0000-0000-000000000001',
  'Heads casting number 16 visible above the center exhaust ports. Seller calls it an SD-455 tribute.', 0.6, '{"image_id":"e0000000-0000-0000-0000-000000000013"}');
INSERT INTO public.vehicle_code_readings VALUES
 ('c1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'engine_cid', '455', 'active', 'vehicle_observations',
  '0a000000-0000-0000-0000-000000000001', 'content_text', 79, 'SD-455', 'cid_sd_prefix', 0.55),
 ('c1000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001', 'engine_block_casting', '9799140', 'active', 'vehicle_observations',
  '0a000000-0000-0000-0000-000000000001', 'content_text', 0, 'Block casting 9799140', 'block_casting_no', 0.6),
 ('c1000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000001', 'engine_cid', '455', 'active', 'vehicle_observations',
  '0a000000-0000-0000-0000-000000000002', 'content_text', 24, 'SD-455', 'cid_sd_prefix', 0.55);
INSERT INTO public.receipts VALUES ('f0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001');
INSERT INTO public.receipt_items VALUES ('f1000000-0000-0000-0000-000000000001', 'f0000000-0000-0000-0000-000000000001', '73-74 SD455 HOOD DECAL BLACK'),
 ('f1000000-0000-0000-0000-000000000002', 'f0000000-0000-0000-0000-000000000001', '73 S.D. 455 EMISSION DECL (PL)');

DO $t$
DECLARE r record; n int;
BEGIN
  -- polarity rules
  IF public.claim_text_span_polarity_v1('a shaker scoop lettered SD-455 here', 25, 6) <> 'lettering' THEN RAISE EXCEPTION 'lettering_before'; END IF;
  IF public.claim_text_span_polarity_v1('shows SD-455 scoop lettering', 7, 6) <> 'lettering' THEN RAISE EXCEPTION 'lettering_after'; END IF;
  IF public.claim_text_span_polarity_v1('an SD-455-lettered scoop', 4, 6) <> 'lettering' THEN RAISE EXCEPTION 'lettering_hyphen'; END IF;
  IF public.claim_text_span_polarity_v1('it is a tribute SD-455 car', 17, 6, true) <> 'tribute' THEN RAISE EXCEPTION 'tribute_before'; END IF;
  IF public.claim_text_span_polarity_v1('a Trans Am-style coupe', 3, 8, true) <> 'tribute' THEN RAISE EXCEPTION 'tribute_after style'; END IF;
  IF public.claim_text_span_polarity_v1('Yenko Replica Highlights: 454 CI here', 27, 6) <> 'asserted' THEN RAISE EXCEPTION 'tribute must not touch the car''s own facts'; END IF;
  IF public.claim_text_span_polarity_v1('the 1973-74 SD-455 block is 490132, so', 13, 6) <> 'reference' THEN RAISE EXCEPTION 'reference_after'; END IF;
  IF public.claim_text_span_polarity_v1('so this is not an SD block', 19, 2) <> 'negated' THEN RAISE EXCEPTION 'negated'; END IF;
  IF public.claim_text_span_polarity_v1('it runs an SD-455 now', 11, 6) <> 'asserted' THEN RAISE EXCEPTION 'asserted'; END IF;
  IF public.claim_text_span_polarity_v1('the tag reads 2FS87 plainly', 15, 5) <> 'asserted' THEN RAISE EXCEPTION 'reads must stay asserted'; END IF;
  IF public.claim_text_span_polarity_v1('This does not establish a Super Duty engine', 27, 10) <> 'unestablished' THEN RAISE EXCEPTION 'unestablished'; END IF;
  IF public.claim_text_span_polarity_v1('the SD-455-marked shaker', 5, 6) <> 'lettering' THEN RAISE EXCEPTION 'marked'; END IF;
  IF public.claim_text_span_polarity_v1('with SD-455 and TRANS AM lettering visible', 6, 6) <> 'lettering' THEN RAISE EXCEPTION 'lettering 3 words'; END IF;
  -- the existing reading function now excludes the lettering-derived engine_cid readings from the fold
  IF public.code_reading_polarity_v1('c1000000-0000-0000-0000-000000000001') <> 'reference' THEN RAISE EXCEPTION 'cid_sd_prefix reference: %', public.code_reading_polarity_v1('c1000000-0000-0000-0000-000000000001'); END IF;
  IF public.code_reading_polarity_v1('c1000000-0000-0000-0000-000000000003') <> 'lettering' THEN RAISE EXCEPTION 'cid_sd_prefix lettering'; END IF;
  SELECT count(*) INTO n FROM public.data_set_code_candidates_v1(ARRAY['a0000000-0000-0000-0000-000000000001'::uuid], ARRAY['engine_cid']);
  IF n <> 0 THEN RAISE EXCEPTION 'fold still admits lettering engine_cid: %', n; END IF;

  -- vehicle A
  FOR r IN SELECT * FROM public.verify_vehicle_claim('a0000000-0000-0000-0000-000000000001', 'SD-455') LOOP
    RAISE NOTICE 'A % % % %', r.component, r.verdict, r.confidence, r.note;
    IF r.component = 'vin_engine_char' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A vin'; END IF;
    IF r.component = 'block_casting' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A block'; END IF;
    IF r.component = 'engine_stamp_code' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A code'; END IF;
    IF r.component = 'exhaust_manifold_casting' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A manifold'; END IF;
    IF r.component = 'carburetor_part_number' AND r.verdict <> 'unknown' THEN RAISE EXCEPTION 'A carb must be unknown'; END IF;
    IF r.component = 'head_code' AND r.verdict <> 'unknown' THEN RAISE EXCEPTION 'A head'; END IF;
    IF r.component = 'claim_mention' AND (r.supporting IS NOT NULL) THEN RAISE EXCEPTION 'A lettering counted as support'; END IF;
    IF r.component = 'overall:installed_hardware' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A overall'; END IF;
    IF r.component = 'overall:factory_origin' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'A factory'; END IF;
  END LOOP;
  -- vehicle B: two independent stamped photos of 490132 -> proven block; head 16 likely; VIN X supports factory; tribute mention contradicts testimony
  FOR r IN SELECT * FROM public.verify_vehicle_claim('b0000000-0000-0000-0000-000000000001', 'pontiac_sd455') LOOP
    RAISE NOTICE 'B % % % %', r.component, r.verdict, r.confidence, r.note;
    IF r.component = 'block_casting' AND r.verdict <> 'proven' THEN RAISE EXCEPTION 'B block'; END IF;
    IF r.component = 'head_code' AND r.verdict <> 'likely' THEN RAISE EXCEPTION 'B head'; END IF;
    IF r.component = 'claim_mention' AND r.verdict <> 'contradicts' THEN RAISE EXCEPTION 'B tribute'; END IF;
    IF r.component = 'overall:installed_hardware' AND r.verdict <> 'likely' THEN RAISE EXCEPTION 'B overall'; END IF;
  END LOOP;
  -- vehicle C: nothing -> unknown everywhere
  SELECT count(*) INTO n FROM public.verify_vehicle_claim('c0000000-0000-0000-0000-000000000001', 'SD-455') WHERE verdict <> 'unknown';
  IF n <> 0 THEN RAISE EXCEPTION 'C must be all unknown'; END IF;
  -- producer: dry run writes nothing; apply then revert backs up and deletes
  PERFORM public.vehicle_claim_verdicts_produce_v1(ARRAY['a0000000-0000-0000-0000-000000000001'::uuid]);
  IF EXISTS (SELECT 1 FROM public.vehicle_claim_verdicts) THEN RAISE EXCEPTION 'dry run wrote'; END IF;
  PERFORM public.vehicle_claim_verdicts_produce_v1(ARRAY['a0000000-0000-0000-0000-000000000001'::uuid], NULL, false, 'test_run');
  SELECT count(*) INTO n FROM public.vehicle_claim_verdicts WHERE run_id = 'test_run';
  IF n = 0 THEN RAISE EXCEPTION 'apply wrote nothing'; END IF;
  PERFORM public.vehicle_claim_verdicts_revert_v1('test_run');
  IF EXISTS (SELECT 1 FROM public.vehicle_claim_verdicts) OR NOT EXISTS (SELECT 1 FROM public.vehicle_claim_verdicts_backup) THEN RAISE EXCEPTION 'revert'; END IF;
  RAISE NOTICE 'test_vehicle_claim_verification: ok';
END $t$;
-- idempotent
\ir ../migrations/20261201120000_vehicle_claim_verification.sql
