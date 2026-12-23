-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_held_vin_edge -f this-file.sql
-- Contract for 20261223140000_held_vin_evidence_files_a_pair.sql. Synthetic rows only; never production.
--   * evidence for a VIN another live vehicle holds files one pair, blank first, open for the held-VIN reader;
--   * no pair for: a free VIN, a vehicle that has a VIN, a deleted or merged holder or blank, a short number, rejected
--     evidence, another field, or two vehicles proposed before in either direction;
--   * a second source for the same VIN files nothing more; a failure while filing never loses the evidence row;
--   * the call by vehicle does the same for evidence already stored, at most 500 a call; service_role only.
-- guardrail-allow(center-key-fk): merge_proposals: stand-in for a live table, its foreign keys are not under test
-- guardrail-allow(center-key-fk): field_evidence: stand-in for a live table, its foreign keys are not under test
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, vin text, status text DEFAULT 'active',
  deleted_at timestamptz, merged_into_vehicle_id uuid);
CREATE UNIQUE INDEX vehicles_vin ON public.vehicles (vin) WHERE status IS DISTINCT FROM 'merged';
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, field_name text NOT NULL,
  proposed_value text NOT NULL, source_type text NOT NULL, status text DEFAULT 'pending', created_at timestamptz DEFAULT now(),
  UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.merge_proposals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_a_id uuid NOT NULL, vehicle_b_id uuid NOT NULL,
  detection_source text NOT NULL, ai_decision text NOT NULL, status text DEFAULT 'pending', match_tier int, confidence numeric,
  ai_verified boolean, human_verified boolean, proposed_by text, evidence jsonb, UNIQUE (vehicle_a_id, vehicle_b_id));

CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.vin(n int) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT '1ZZZZ00004Z' || lpad(n::text, 6, '0') $$;
CREATE FUNCTION pg_temp.pairs(n int) RETURNS bigint LANGUAGE sql AS $$
  SELECT count(*) FROM merge_proposals WHERE pg_temp.v(n) IN (vehicle_a_id, vehicle_b_id) AND proposed_by = 'file_held_vin_pairs' $$;
CREATE FUNCTION pg_temp.state(n int, val text, src text DEFAULT 'bonhams', st text DEFAULT 'pending', f text DEFAULT 'vin') RETURNS void LANGUAGE sql AS $$
  INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type, status) VALUES (pg_temp.v(n), f, val, src, st)
  ON CONFLICT DO NOTHING $$;

-- Holder v(k) has VIN k, blank v(100+k) has none.
INSERT INTO vehicles (id, year, make, vin) SELECT pg_temp.v(k), 2004, 'Ford', pg_temp.vin(k) FROM generate_series(1, 12) k;
INSERT INTO vehicles (id, year, make) SELECT pg_temp.v(100 + k), 2004, 'Ford' FROM generate_series(1, 13) k;
SELECT pg_temp.state(112, pg_temp.vin(12));  -- stored before the trigger exists

\ir ../migrations/20261223140000_held_vin_evidence_files_a_pair.sql
RESET statement_timeout;
RESET lock_timeout;

SELECT pg_temp.state(101, lower(pg_temp.vin(1)));
SELECT pg_temp.ok('a held VIN files one open pair, blank first', (SELECT count(*) = 1 AND bool_and(vehicle_a_id = pg_temp.v(101)
  AND vehicle_b_id = pg_temp.v(1) AND detection_source = 'field_evidence_pending_vin' AND ai_decision = 'REVIEW' AND status = 'pending'
  AND match_tier = 1 AND evidence ->> 'vin' = pg_temp.vin(1) AND evidence ->> 'stated_by' = 'bonhams') FROM merge_proposals));
SELECT pg_temp.state(101, pg_temp.vin(1), 'mecum');
SELECT pg_temp.ok('a second source files nothing more', pg_temp.pairs(101) = 1);

SELECT pg_temp.state(113, pg_temp.vin(99));
SELECT pg_temp.ok('a free VIN files nothing', pg_temp.pairs(113) = 0);
SELECT pg_temp.state(2, pg_temp.vin(3));
SELECT pg_temp.ok('a vehicle that has a VIN files nothing', pg_temp.pairs(2) = 0);
UPDATE vehicles SET deleted_at = now() WHERE id IN (pg_temp.v(4), pg_temp.v(105));
UPDATE vehicles SET status = 'merged', merged_into_vehicle_id = pg_temp.v(1) WHERE id IN (pg_temp.v(6), pg_temp.v(107));
SELECT pg_temp.state(100 + k, pg_temp.vin(k)) FROM unnest('{4,5,6,7}'::int[]) k;
SELECT pg_temp.ok('a deleted or merged holder or blank files nothing', (SELECT sum(pg_temp.pairs(100 + k)) = 0 FROM unnest('{4,5,6,7}'::int[]) k));
UPDATE vehicles SET vin = 'SHORT123' WHERE id = pg_temp.v(8);
SELECT pg_temp.state(108, 'SHORT123');
SELECT pg_temp.ok('a short number files nothing', pg_temp.pairs(108) = 0);
SELECT pg_temp.state(109, pg_temp.vin(9), 'bonhams', 'rejected'), pg_temp.state(109, pg_temp.vin(9), 'bonhams', 'pending', 'engine_number');
SELECT pg_temp.ok('rejected evidence and other fields file nothing', pg_temp.pairs(109) = 0);

INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision) VALUES
  (pg_temp.v(110), pg_temp.v(10), 'another_detector', 'SKIP'), (pg_temp.v(11), pg_temp.v(111), 'another_detector', 'SKIP');
SELECT pg_temp.state(110, pg_temp.vin(10)), pg_temp.state(111, pg_temp.vin(11));
SELECT pg_temp.ok('a pair proposed before, either way round, is not filed again', pg_temp.pairs(110) + pg_temp.pairs(111) = 0);

SELECT pg_temp.ok('evidence stored earlier has no pair yet', pg_temp.pairs(112) = 0);
SELECT pg_temp.ok('the call files it, and only once', file_held_vin_pairs(ARRAY[pg_temp.v(112), pg_temp.v(112), pg_temp.v(101)]) = 1
  AND file_held_vin_pairs(ARRAY[pg_temp.v(112)]) = 0 AND pg_temp.pairs(112) = 1);
DO $$ BEGIN
  PERFORM file_held_vin_pairs(array_agg(gen_random_uuid())) FROM generate_series(1, 501);
  RAISE EXCEPTION 'Contract failed: over 500 accepted';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS over 500 vehicles is refused'; END $$;

ALTER TABLE merge_proposals ADD CONSTRAINT broken CHECK (vehicle_a_id <> '00000000-0000-4000-8000-000000000103');
SELECT pg_temp.state(103, pg_temp.vin(3));
SELECT pg_temp.ok('a failure while filing keeps the evidence row', pg_temp.pairs(103) = 0
  AND EXISTS (SELECT 1 FROM field_evidence WHERE vehicle_id = pg_temp.v(103)));

SELECT pg_temp.ok('service_role only', has_function_privilege('service_role', 'public.file_held_vin_pairs(uuid[])', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.file_held_vin_pairs(uuid[])', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.file_held_vin_pairs(uuid[])', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.field_evidence_files_held_vin_pair()', 'EXECUTE'));
