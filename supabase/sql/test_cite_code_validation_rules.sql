-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_cite_code_validation_rules.sql
-- Contract for 20261216073000_cite_code_validation_rules.sql: the 32 rows with a readable source get a citation with a
-- quoted source and provenance_kind source_document; rows without one stay NULL; the rollback restores the uncited state.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

CREATE TABLE public.code_validation_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_type text NOT NULL, manufacturer text NOT NULL, code_a text NOT NULL,
  code_b text, year_start smallint, year_end smallint, makes text[], models text[], description text NOT NULL,
  severity text NOT NULL, action text NOT NULL, detail text, created_at timestamptz DEFAULT now(),
  citation text, provenance_kind text, provenance_ref text,
  CONSTRAINT code_validation_rules_provenance_cited_chk CHECK (provenance_kind IS NULL OR ((provenance_kind = ANY (ARRAY['generated','unknown'])) = (citation IS NULL))),
  CONSTRAINT code_validation_rules_provenance_kind_chk CHECK (provenance_kind IS NULL OR provenance_kind = ANY (ARRAY['source_document','repo_definition','live_migration','generated','unknown'])),
  CONSTRAINT code_validation_rules_provenance_ref_chk CHECK ((provenance_kind IS DISTINCT FROM 'generated' OR provenance_ref ~ '^generated_by:[^@ ]+@[0-9a-f]{7,40}( |$)') AND (provenance_kind IS DISTINCT FROM 'unknown' OR length(btrim(coalesce(provenance_ref, ''))) >= 20))
);
INSERT INTO public.code_validation_rules (id, rule_type, manufacturer, code_a, description, severity, action, provenance_kind, provenance_ref) VALUES
  ('d324eaea-68a2-484f-a253-144e8b8bd524','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('67379c2b-cb2d-4b25-a542-a207a55fceae','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('8a7e1f9f-d886-4856-94f8-f0a5b459f6f0','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('a743a038-bdd2-4bc0-a22c-33b81d89c852','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('8f437fa0-9a88-419d-9d4f-60e219436eba','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('59c447e1-b78e-4a9d-b529-c16031cf674b','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('aae35b53-9ae0-4ef1-956a-39379c1bc545','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('c0a06c4a-fed7-45b5-8c59-2ade87fa9b3d','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('6001df58-7602-4564-b319-336e3d0aa80b','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('a1a608e1-f165-4862-998c-6a1916f8fc13','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('2537838a-2953-4355-855d-d9eb2f1b4459','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('b4c8beb3-3398-4e92-9f3d-3fd30632a379','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('625a1170-39e0-4268-8a6c-247799bdacac','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('c452ab57-c3b6-49de-89fc-cd167b95e3a5','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('7820bbbb-a5dc-4a1a-b139-fc6747673ea6','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('2f57ce71-827c-4db7-a7d3-5bbf5dffee9c','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('2e34caf2-6c2b-49ba-a5ac-2eeb1bdfe753','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('495d98d8-cc63-4295-8c6b-f16e4a467d82','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('f55f2f41-a0ca-4605-af18-77bf12b3a93c','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('39226423-2758-4d46-bafa-dae6561f7142','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('1e63dd75-3038-4b5b-9ad8-4c2d2be1327b','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('61d92638-6116-4c3f-8c6d-16a5662f1726','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('6cad29b4-1320-4ee5-bc53-e0254b416a8e','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('cdca7f35-0fe1-47be-a902-c99e8c5cce14','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('dd63e3e4-0331-4c35-9080-31619909e84d','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('baf95bdc-4a03-4006-bc40-325dc9785267','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('23421ab3-f00d-45af-bfdf-9d2e8ca3bae6','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('5ed6e67d-5103-4c43-bdd5-0f2ee227cb4e','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('6685eb48-5018-491b-86c4-bdd1337e0e58','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('33122458-815f-449f-a8c3-97788610736b','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('1e00a509-bd6d-469f-ba3a-27dd128ef3ca','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('2f69e343-b9fe-4808-ada2-bea9a7d81f62','hp_range','GM','X','fixture','info','flag','unknown','unknown: fixture row with an unknown writer recorded here'),
  ('00000000-0000-4000-8000-000000000001','hp_range','GM','UNSOURCED','fixture row left uncited','info','flag','unknown','unknown: fixture row with an unknown writer recorded here');

\ir ../migrations/20261216073000_cite_code_validation_rules.sql

SELECT pg_temp.ok('32 rows are cited', (SELECT count(*) = 32 FROM public.code_validation_rules WHERE citation IS NOT NULL));
SELECT pg_temp.ok('cited rows are source_document', (SELECT bool_and(provenance_kind = 'source_document') FROM public.code_validation_rules WHERE citation IS NOT NULL));
SELECT pg_temp.ok('every citation names a URL, the read date and a quote', (SELECT bool_and(citation ~ '^https://' AND citation LIKE '%(read 2026-12-16, secondary%' AND citation LIKE '%): "%'  AND citation LIKE '%"%"%') FROM public.code_validation_rules WHERE citation IS NOT NULL));
SELECT pg_temp.ok('the row without a source stays NULL', (SELECT citation IS NULL AND provenance_kind = 'unknown' FROM public.code_validation_rules WHERE id = '00000000-0000-4000-8000-000000000001'));
SELECT pg_temp.ok('a source_document row cannot drop its citation', pg_temp.fails($$UPDATE public.code_validation_rules SET citation = NULL WHERE id = 'd324eaea-68a2-484f-a253-144e8b8bd524'$$, '23514'));

\ir ../rollbacks/20261216073000_cite_code_validation_rules_down.sql

SELECT pg_temp.ok('rollback clears the citations', (SELECT count(*) = 0 FROM public.code_validation_rules WHERE citation IS NOT NULL));
SELECT pg_temp.ok('rollback restores provenance_kind unknown', (SELECT count(*) = 33 FROM public.code_validation_rules WHERE provenance_kind = 'unknown'));
SELECT 'cite code_validation_rules contract: ok';
