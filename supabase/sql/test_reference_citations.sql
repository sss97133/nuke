-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_reference_citations.sql
-- Contract for 20261215204500_reference_citations.sql (rule 3: reference tables cite their sources).
-- A registered reference table has a NOT NULL citation column and a validated CHECK that rejects blank values; a table whose
-- name looks like a reference/rule table must be registered; and the migrations in this repo may not create one unregistered.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.ok(text, boolean), pg_temp.fails(text, text) TO PUBLIC;

\ir ../migrations/20261215204500_reference_citations.sql
\ir ../migrations/20261215204500_reference_citations.sql

-- 1. The registry is closed to API roles.
SELECT pg_temp.ok('API roles cannot read or write the registry', NOT has_table_privilege('anon', 'public.reference_table_registry', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.reference_table_registry', 'INSERT') AND has_table_privilege('service_role', 'public.reference_table_registry', 'SELECT'));
SELECT pg_temp.ok('API roles cannot register tables', NOT has_function_privilege('anon', 'public.register_reference_table(text,text,text,text,text,text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.register_reference_table(text,text,text,text,text,text)', 'EXECUTE'));
SELECT pg_temp.ok('a clean database has no violations', (SELECT count(*) FROM public.reference_table_registry_violations()) = 0);

-- 2. A new table in the naming scope must be registered.
CREATE TABLE public.zz_nameplate_rules (id int PRIMARY KEY, citation text);
CREATE TABLE public.zz_engine_reference (id int PRIMARY KEY, source_url text NOT NULL, cited_on date, source_kind text);
CREATE TABLE public.zz_thing_map (id int PRIMARY KEY);
CREATE TABLE public.zz_not_in_scope (id int PRIMARY KEY);
SELECT pg_temp.ok('three unregistered in-scope tables are reported, the other is not',
  (SELECT array_agg(table_name ORDER BY table_name) FROM public.reference_table_registry_violations()) = ARRAY['zz_engine_reference', 'zz_nameplate_rules', 'zz_thing_map']);
SELECT pg_temp.ok('the hourly assay fails while a table is unregistered', pg_temp.fails($$SELECT public.assay_reference_table_registry()$$, 'P0001'));

-- 3. Registering enforced makes the column NOT NULL and non-blank (NOT VALID, then VALIDATE).
INSERT INTO public.zz_nameplate_rules VALUES (1, 'NHTSA vPIC https://vpic.nhtsa.dot.gov/api/'), (2, 'FMVSS 115 s.4.1');
SELECT public.register_reference_table('zz_nameplate_rules', 'enforced', 'policy', 'citation');
SELECT pg_temp.ok('a nullable citation column became NOT NULL', (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.zz_nameplate_rules'::regclass AND attname = 'citation'));
SELECT pg_temp.ok('the CHECK exists and is validated', (SELECT convalidated FROM pg_constraint WHERE conrelid = 'public.zz_nameplate_rules'::regclass AND conname = 'zz_nameplate_rules_cited_chk'));
SELECT pg_temp.ok('NULL is rejected', pg_temp.fails($$INSERT INTO public.zz_nameplate_rules VALUES (3, NULL)$$, '23502'));
SELECT pg_temp.ok('empty and space-only values are rejected', pg_temp.fails($$INSERT INTO public.zz_nameplate_rules VALUES (3, '')$$, '23514')
  AND pg_temp.fails($$INSERT INTO public.zz_nameplate_rules VALUES (3, '    ')$$, '23514') AND pg_temp.fails($$UPDATE public.zz_nameplate_rules SET citation = ' ' WHERE id = 1$$, '23514'));
SELECT pg_temp.ok('registering twice is a no-op', (SELECT count(*) FROM public.reference_table_registry WHERE table_name = 'zz_nameplate_rules') = 1
  AND (SELECT set_not_null FROM public.reference_table_registry WHERE table_name = 'zz_nameplate_rules'));
SELECT public.register_reference_table('zz_nameplate_rules', 'enforced', 'policy', 'citation');
SELECT pg_temp.ok('a second registration keeps what the first one added', (SELECT set_not_null FROM public.reference_table_registry WHERE table_name = 'zz_nameplate_rules'));

-- 4. A table that already has a blank citation cannot be registered as enforced, and nothing is half-registered.
CREATE TABLE public.zz_dirty_rules (id int PRIMARY KEY, basis text NOT NULL);
INSERT INTO public.zz_dirty_rules VALUES (1, 'SAE J1930'), (2, '   ');
SELECT pg_temp.ok('registering a table with a blank citation fails', pg_temp.fails($$SELECT public.register_reference_table('zz_dirty_rules', 'enforced', 'policy', 'basis')$$, '23514'));
SELECT pg_temp.ok('and leaves no registry row, no CHECK', NOT EXISTS (SELECT 1 FROM public.reference_table_registry WHERE table_name = 'zz_dirty_rules')
  AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.zz_dirty_rules'::regclass AND conname LIKE '%cited%'));
SELECT pg_temp.ok('a missing column, a missing table, and a non-text column fail', pg_temp.fails($$SELECT public.register_reference_table('zz_dirty_rules', 'enforced', 'policy', 'nope')$$, '42703')
  AND pg_temp.fails($$SELECT public.register_reference_table('no_such_rules', 'enforced', 'policy', 'basis')$$, '42P01')
  AND pg_temp.fails($$SELECT public.register_reference_table('zz_dirty_rules', 'enforced', 'policy', 'id')$$, '42804'));
SELECT pg_temp.ok('enforced needs a column', pg_temp.fails($$SELECT public.register_reference_table('zz_dirty_rules', 'enforced', 'policy')$$, '23514'));

-- 5. Debt cannot be added after the fact; exempt needs a reason.
SELECT public.register_reference_table('zz_dirty_rules', 'debt', 'policy', NULL, 'no citation column yet, will add later when someone has time');
SELECT pg_temp.ok('debt is recorded as grandfathered (the repo scan below stops anyone but the registry migration from registering it)',
  (SELECT grandfathered AND status = 'debt' FROM public.reference_table_registry WHERE table_name = 'zz_dirty_rules'));
DELETE FROM public.reference_table_registry WHERE table_name = 'zz_dirty_rules';
SELECT pg_temp.ok('exempt needs a reason of 20+ characters', pg_temp.fails($$SELECT public.register_reference_table('zz_thing_map', 'exempt', 'operational', NULL, 'cache')$$, '23514'));
SELECT public.register_reference_table('zz_thing_map', 'exempt', 'operational', NULL, 'a cache of an upstream geocoder, makes no claim about the world');
SELECT pg_temp.ok('the audit lists exempt tables without counting them', (SELECT status = 'exempt' AND citation_column IS NULL AND blank_rows IS NULL
  FROM public.reference_table_citation_audit() WHERE table_name = 'zz_thing_map'));

-- 6. A world_fact table also carries cited_on and source_kind.
INSERT INTO public.zz_engine_reference VALUES (1, 'https://en.wikipedia.org/wiki/Ford_Windsor_engine', NULL, NULL), (2, 'https://www.nhtsa.gov/', NULL, NULL);
SELECT public.register_reference_table('zz_engine_reference', 'enforced', 'world_fact', 'source_url');
SELECT pg_temp.ok('existing cited_on / source_kind columns are kept and not recorded as added', (SELECT added_columns = '{}' FROM public.reference_table_registry WHERE table_name = 'zz_engine_reference'));
CREATE TABLE public.zz_fact_rules (id int PRIMARY KEY, source_url text NOT NULL);
INSERT INTO public.zz_fact_rules VALUES (1, 'https://en.wikipedia.org/wiki/Ford_Windsor_engine'), (2, 'https://www.nhtsa.gov/');
SELECT public.register_reference_table('zz_fact_rules', 'enforced', 'world_fact', 'source_url');
SELECT pg_temp.ok('a world_fact table gained cited_on and source_kind, and the registry remembers it',
  (SELECT added_columns = ARRAY['cited_on', 'source_kind'] FROM public.reference_table_registry WHERE table_name = 'zz_fact_rules'));
SELECT pg_temp.ok('source_kind accepts only primary, registry, secondary', pg_temp.fails($$UPDATE public.zz_fact_rules SET source_kind = 'blog' WHERE id = 1$$, '23514')
  AND NOT pg_temp.fails($$UPDATE public.zz_fact_rules SET source_kind = 'registry', cited_on = DATE '2026-12-15' WHERE id = 2$$, '00000'));

-- 7. The guarantees can be lost, and the registry says so.
SELECT pg_temp.ok('everything registered so far is clean', (SELECT count(*) FROM public.reference_table_registry_violations()) = 1
  AND (SELECT table_name FROM public.reference_table_registry_violations()) = 'zz_dirty_rules');
DROP TABLE public.zz_dirty_rules;
SELECT pg_temp.ok('all clean after the dirty fixture is gone', (SELECT count(*) FROM public.reference_table_registry_violations()) = 0);
ALTER TABLE public.zz_nameplate_rules DROP CONSTRAINT zz_nameplate_rules_cited_chk;
SELECT pg_temp.ok('a dropped CHECK is reported', (SELECT problem FROM public.reference_table_registry_violations() WHERE table_name = 'zz_nameplate_rules') LIKE 'enforced: no validated CHECK%');
ALTER TABLE public.zz_nameplate_rules ADD CONSTRAINT zz_nameplate_rules_cited_chk CHECK (length(btrim(citation)) > 0) NOT VALID;
SELECT pg_temp.ok('a NOT VALID CHECK does not count', EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE table_name = 'zz_nameplate_rules'));
ALTER TABLE public.zz_nameplate_rules VALIDATE CONSTRAINT zz_nameplate_rules_cited_chk;
ALTER TABLE public.zz_nameplate_rules ALTER COLUMN citation DROP NOT NULL;
SELECT pg_temp.ok('a nullable citation is reported', (SELECT problem FROM public.reference_table_registry_violations() WHERE table_name = 'zz_nameplate_rules') LIKE '%nullable%');
ALTER TABLE public.zz_nameplate_rules ALTER COLUMN citation SET NOT NULL;
ALTER TABLE public.zz_fact_rules DROP COLUMN source_kind;
SELECT pg_temp.ok('a world_fact table that lost source_kind is reported', (SELECT problem FROM public.reference_table_registry_violations() WHERE table_name = 'zz_fact_rules') = 'world_fact: missing source_kind column');
ALTER TABLE public.zz_fact_rules ADD COLUMN source_kind text;
SELECT pg_temp.ok('a weaker check (length without btrim) does not count',
  (SELECT public.reference_citation_check_name('zz_nameplate_rules', 'citation') IS NOT NULL));
CREATE TABLE public.zz_weak_rules (id int PRIMARY KEY, basis text NOT NULL CONSTRAINT weak CHECK (length(basis) >= 20));
SELECT pg_temp.ok('a bare length() CHECK is not a blank guard', public.reference_citation_check_name('zz_weak_rules', 'basis') IS NULL);
DROP TABLE public.zz_weak_rules;
CREATE TABLE public.zz_strict_rules (id int PRIMARY KEY, why text NOT NULL CONSTRAINT strict CHECK (btrim(why) <> ''));
SELECT pg_temp.ok('an existing btrim(col) <> empty CHECK is accepted', public.reference_citation_check_name('zz_strict_rules', 'why') = 'strict');
DROP TABLE public.zz_strict_rules;
ALTER TABLE public.zz_fact_rules ALTER COLUMN source_url DROP NOT NULL;
SELECT pg_temp.ok('the audit counts rows', (SELECT row_count = 2 AND null_rows = 0 AND blank_rows = 0 AND column_nullable AND blank_blocked
  FROM public.reference_table_citation_audit() WHERE table_name = 'zz_fact_rules'));

-- 8. A debt row can carry an uncited marker, and the audit counts it.
CREATE TABLE public.zz_labor_map (id int PRIMARY KEY, hours_basis text NOT NULL);
INSERT INTO public.zz_labor_map VALUES (1, 'uncited_seed'), (2, 'uncited_seed'), (3, 'AMA flat rate 2026');
SELECT public.register_reference_table('zz_labor_map', 'debt', 'mapping', 'hours_basis', 'seeded before citations existed; rows marked uncited_seed are listed in the audit', 'uncited_seed');
SELECT pg_temp.ok('the audit counts marker rows as uncited', (SELECT marker_rows = 2 AND row_count = 3 AND status = 'debt' FROM public.reference_table_citation_audit() WHERE table_name = 'zz_labor_map'));
SELECT pg_temp.ok('debt must be grandfathered and carry a real reason', pg_temp.fails($$INSERT INTO public.reference_table_registry (table_name, status, kind, grandfathered, reason) VALUES ('x1', 'debt', 'policy', false, 'a long enough reason to pass the length check')$$, '23514')
  AND pg_temp.fails($$INSERT INTO public.reference_table_registry (table_name, status, kind, grandfathered, reason) VALUES ('x2', 'debt', 'policy', true, 'short')$$, '23514'));

-- 9. The repo itself: no migration may create an unregistered table in the naming scope, and only the registry migration may register debt.
CREATE TEMP TABLE repo_created (name text);
CREATE TEMP TABLE repo_dropped (name text);
CREATE TEMP TABLE repo_registered (name text);
CREATE TEMP TABLE repo_debt_files (name text);
\copy repo_created FROM PROGRAM 'cat supabase/migrations/*.sql | grep -ioE "create (unlogged )?table( if not exists)? +(public[.])?[a-z0-9_]+" | sed -E "s/.* //; s/^public[.]//" | tr A-Z a-z | sort -u'
\copy repo_dropped FROM PROGRAM 'cat supabase/migrations/*.sql | grep -ioE "(drop table( if exists)? +|rename +to +)(public[.])?[a-z0-9_]+" | sed -E "s/.* //; s/^public[.]//" | tr A-Z a-z | sort -u'
\copy repo_registered FROM PROGRAM 'cat supabase/migrations/*.sql | grep -oE "register_reference_table[(].[a-z0-9_]+.," | sed -E "s/^[^(]*[(].//; s/.,$//" | sort -u'
\copy repo_debt_files FROM PROGRAM 'grep -l register_reference_table supabase/migrations/*.sql | grep -v 20261215204500_reference_citations | xargs -r grep -l debt | sed "s/^/x/"; true'
SELECT pg_temp.ok('the repo scan saw the migrations', (SELECT count(*) FROM repo_created) > 500 AND (SELECT count(*) FROM repo_registered) > 50);
SELECT pg_temp.ok('no migration other than the registry migration registers debt: ' || coalesce((SELECT string_agg(name, ', ') FROM repo_debt_files), ''), NOT EXISTS (SELECT 1 FROM repo_debt_files));
-- field_dependency_rules: created by 20251202_cascading_field_validation.sql, dropped from production outside a migration.
SELECT pg_temp.ok('every in-scope table created by a migration is registered: ' || coalesce((SELECT string_agg(c.name, ', ') FROM repo_created c
    WHERE c.name ~ public.reference_table_scope_pattern() AND c.name <> 'field_dependency_rules'
      AND NOT EXISTS (SELECT 1 FROM repo_registered r WHERE r.name = c.name) AND NOT EXISTS (SELECT 1 FROM repo_dropped d WHERE d.name = c.name)), ''),
  NOT EXISTS (SELECT 1 FROM repo_created c WHERE c.name ~ public.reference_table_scope_pattern() AND c.name <> 'field_dependency_rules'
      AND NOT EXISTS (SELECT 1 FROM repo_registered r WHERE r.name = c.name) AND NOT EXISTS (SELECT 1 FROM repo_dropped d WHERE d.name = c.name)));
