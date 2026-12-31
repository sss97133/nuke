-- Run: scripts/ci/run-db-contracts.sh test_gmc_truck_vin_layouts.sql
-- Contract for 20261230101500_gmc_truck_vin_layouts_1967_71.sql: the file applies the way the deploy runs it (psql, one
-- statement at a time, no transaction around it), lands three layouts and five character rows, and adds nothing on a
-- second run. Run 52699829515 (2026-12-30) refused it: its ON COMMIT DROP table was gone at the next statement.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_decode_rules') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;

-- The live table's columns and the checks the new rows must meet (read 2026-12-30).
CREATE TABLE public.vehicle_decode_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL, make text, model text, code text,
  year_min integer, year_max integer, qualifiers jsonb NOT NULL DEFAULT '{}', value jsonb NOT NULL,
  citation_url text, citation_title text, citation_locator text, cited_on date,
  created_at timestamptz NOT NULL DEFAULT now(), superseded_by uuid, superseded_at timestamptz,
  citation_class text NOT NULL DEFAULT 'web_reference', source_kind text, provenance_kind text NOT NULL,
  CHECK (year_min IS NULL OR year_max IS NULL OR year_min <= year_max),
  CHECK (citation_class <> 'web_reference' OR citation_url IS NOT NULL), CHECK (citation_url ~ '^https?://'),
  CHECK (provenance_kind IN ('source_document', 'repo_definition')),
  CHECK (source_kind IN ('primary', 'registry', 'secondary')));
-- A layout every make reads: the new ones must not match the serials it matches.
INSERT INTO public.vehicle_decode_rules (rule_key, code, year_min, year_max, value, citation_url, provenance_kind) VALUES
  ('truck_vin_format', 'gm_truck_1972_80', 1972, 1980, '{"regex":"^[CT][CK][A-Z][1-4][2-9][2-9A][A-Z0-9][0-9]{6}$"}',
   'https://example.org/gm-truck-vin', 'source_document');

\ir ../migrations/20261230101500_gmc_truck_vin_layouts_1967_71.sql
SELECT pg_temp.ok('the working table is gone with its transaction', to_regclass('pg_temp._gmc_rule') IS NULL);
SELECT pg_temp.ok('three layouts and five character rows landed',
  (SELECT count(*) FROM public.vehicle_decode_rules WHERE make = 'GMC' AND rule_key = 'truck_vin_format') = 3
  AND (SELECT count(*) FROM public.vehicle_decode_rules WHERE make = 'GMC' AND rule_key = 'truck_vin_char') = 5);
SELECT pg_temp.ok('each serial reads its own year''s layout',
  (SELECT array_agg((SELECT d.code FROM public.vehicle_decode_rules d WHERE d.rule_key = 'truck_vin_format'
                      AND s.vin ~ (d.value ->> 'regex')) ORDER BY s.n)
     FROM (VALUES (1, 'CE1590DPC3660A'), (2, 'CE20DZB24123'), (3, 'CE10DSA40123'), (4, 'KE134SZ74123'), (5, 'KE114S134123'),
                  (6, 'CKY246F123456')) s(n, vin))
  = ARRAY['gmc_truck_1967', 'gmc_truck_1968_69', 'gmc_truck_1968_69', 'gmc_truck_1970_71', 'gmc_truck_1970_71', 'gm_truck_1972_80']);

\ir ../migrations/20261230101500_gmc_truck_vin_layouts_1967_71.sql
SELECT pg_temp.ok('a second run adds nothing', (SELECT count(*) FROM public.vehicle_decode_rules) = 9);
