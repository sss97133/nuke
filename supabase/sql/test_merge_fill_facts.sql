-- Isolated PostgreSQL 17 contract for 20261231113700_merge_fill_facts.sql and 20261231162100_merge_fill_leave_out.sql. Synthetic rows only; never production.
--   createdb dm_refinement_merge_fill_facts
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_merge_fill_facts -f supabase/sql/test_merge_fill_facts.sql   (from the repo root)
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'needs an empty dm_refinement_* database'; END IF; END $$;
DO $$ BEGIN
  CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE FUNCTION pg_temp.ok(l text, c boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', l; END IF; RAISE NOTICE 'PASS %', l; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, status text DEFAULT 'active', merged_into_vehicle_id uuid REFERENCES public.vehicles(id), deleted_at timestamptz, user_id uuid, owner_id uuid,
  uploaded_by uuid, year int, make text, vin text, mileage int, color text, interior_color text, transmission text, engine_size text, engine_type text, drivetrain text,
  body_style text, fuel_type text, trim text, asking_price numeric, sale_price numeric, city text);
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), field_name text NOT NULL,
  proposed_value text NOT NULL, source_type text NOT NULL, source_confidence int, supporting_signals jsonb, status text, UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.vehicle_merge_proposals (id uuid PRIMARY KEY, primary_vehicle_id uuid REFERENCES public.vehicles(id), duplicate_vehicle_id uuid REFERENCES public.vehicles(id), status text, merge_journal jsonb);
-- a trigger that tidies on write, as the live table has
CREATE FUNCTION public.tidy() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.color := initcap(NEW.color); RETURN NEW; END $$;
CREATE TRIGGER tidy BEFORE UPDATE OF color ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.tidy();
\ir ../migrations/20261231113700_merge_fill_facts.sql
CREATE TEMP TABLE f0 AS SELECT p.oid::regprocedure::text f, md5(p.prosrc) h, obj_description(p.oid) d, p.proacl::text a FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE '%fill_facts%';
\ir ../migrations/20261231162100_merge_fill_leave_out.sql
\set k '''00000000-0000-0000-0000-00000000000a'''
\set g '''00000000-0000-0000-0000-00000000000b'''
\set p '''00000000-0000-0000-0000-0000000000c1'''
INSERT INTO public.vehicles (id, year, make, vin, transmission, trim, body_style, asking_price) VALUES (:k, 1980, 'Example', 'KEPT', 'Automatic', 'Base', '', 9000);
INSERT INTO public.vehicles (id, status, merged_into_vehicle_id, deleted_at, year, make, vin, mileage, color, interior_color, transmission, trim, body_style, drivetrain, engine_type, asking_price, sale_price, city)
  VALUES (:g, 'merged', :k, now(), 1981, 'Other', 'OLD', 96768, 'white', '-', 'Manual', 'base', 'Coupe', 'RWD', 'V8', 8000, 7000, 'Town');
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value, source_type, source_confidence, supporting_signals, status) VALUES
  ('00000000-0000-0000-0000-0000000000e1', :g, 'mileage', '96768', 'craigslist', 70, '[{"url":"https://example.test/a"}]', 'pending'),
  ('00000000-0000-0000-0000-0000000000e2', :g, 'color', 'White', 'craigslist', 70, '[{"url":"https://example.test/a"}]', 'pending'),
  ('00000000-0000-0000-0000-0000000000e3', :g, 'transmission', 'Manual', 'craigslist', 70, '[{"url":"https://example.test/a"}]', 'pending'),
  ('00000000-0000-0000-0000-0000000000e4', :g, 'body_style', 'coupe', 'craigslist', 70, '[{"url":"https://example.test/a"}]', 'pending'),
  ('00000000-0000-0000-0000-0000000000e5', :k, 'body_style', 'coupe', 'craigslist', 70, '[{"url":"https://example.test/b"}]', 'pending'),
  ('00000000-0000-0000-0000-0000000000e6', :g, 'drivetrain', 'RWD', 'system_update', 60, NULL, 'accepted'),
  ('00000000-0000-0000-0000-0000000000e7', :g, 'engine_type', 'V8', 'mecum', 80, NULL, 'pending');
INSERT INTO public.vehicle_merge_proposals VALUES (:p, :k, :g, 'merged', '{"images_moved_ids":[],"survivor_filled":{"vin":"X"}}');
CREATE TEMP TABLE v0 AS SELECT id, to_jsonb(v) j FROM public.vehicles v; CREATE TEMP TABLE e0 AS SELECT id, to_jsonb(e) j FROM public.field_evidence e;
CREATE TEMP TABLE m0 AS SELECT merge_journal j FROM public.vehicle_merge_proposals;

SELECT public.fill_facts_for_merged_pair(:p, 'test') AS r \gset
SELECT pg_temp.ok('fills only what is missing and sourced', (:'r'::jsonb -> 'filled') = '{"mileage":96768,"color":"White","body_style":"Coupe"}');
SELECT pg_temp.ok('names the page', :'r'::jsonb #>> '{source,mileage,url}' = 'https://example.test/a');
SELECT pg_temp.ok('a difference is reported, not written, and its evidence stays', :'r'::jsonb #>> '{differs,transmission,merged}' = 'Manual' AND (SELECT transmission FROM public.vehicles WHERE id = :k) = 'Automatic'
  AND (SELECT vehicle_id FROM public.field_evidence WHERE proposed_value = 'Manual') = :g);
SELECT pg_temp.ok('no page, no fact', :'r'::jsonb -> 'unsourced' = '["engine_type","drivetrain"]' AND (SELECT drivetrain IS NULL AND engine_type IS NULL FROM public.vehicles WHERE id = :k));
SELECT pg_temp.ok('a dash is no colour', (SELECT interior_color IS NULL FROM public.vehicles WHERE id = :k));
SELECT pg_temp.ok('identity, prices and place untouched', (SELECT (year, make, vin, asking_price) = (1980, 'Example', 'KEPT', 9000::numeric) AND sale_price IS NULL AND city IS NULL FROM public.vehicles WHERE id = :k));
SELECT pg_temp.ok('a row the kept car already has stays behind', (SELECT vehicle_id FROM public.field_evidence WHERE id = '00000000-0000-0000-0000-0000000000e4') = :g);
SELECT pg_temp.ok('old car row unchanged', (SELECT to_jsonb(v) FROM public.vehicles v WHERE id = :g) = (SELECT j FROM v0 WHERE id = :g));
SELECT pg_temp.ok('journal keeps what it had', (SELECT merge_journal #>> '{survivor_filled,vin}' = 'X' AND merge_journal #>> '{survivor_filled,color}' = 'White' FROM public.vehicle_merge_proposals));
SELECT pg_temp.ok('second run does nothing', public.fill_facts_for_merged_pair(:p, 'test') ? 'already_filled');
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test') AS u \gset
SELECT pg_temp.ok('undo: both cars as before', NOT EXISTS (SELECT 1 FROM public.vehicles v JOIN v0 USING (id) WHERE to_jsonb(v) - 'body_style' <> v0.j - 'body_style'));
SELECT pg_temp.ok('undo: evidence as before', NOT EXISTS (SELECT 1 FROM public.field_evidence e JOIN e0 USING (id) WHERE to_jsonb(e) <> e0.j));
SELECT pg_temp.ok('undo: journal as before plus its own line', (SELECT merge_journal - 'facts_undone' FROM public.vehicle_merge_proposals) = (SELECT j FROM m0));
-- a value changed after the fill stays
SELECT public.fill_facts_for_merged_pair(:p, 'test');
UPDATE public.vehicles SET mileage = 97000 WHERE id = :k;
SELECT pg_temp.ok('undo leaves a later correction', public.undo_fill_facts_for_merged_pair(:p, 'test') -> 'left' = '["mileage"]' AND (SELECT mileage FROM public.vehicles WHERE id = :k) = 97000);
-- an owned kept car, an unmerged pair
UPDATE public.vehicles SET owner_id = :g WHERE id = :k;
SELECT pg_temp.ok('an owned car is left alone', public.fill_facts_for_merged_pair(:p, 'test') ->> 'error' = 'owned');
UPDATE public.vehicles SET owner_id = NULL WHERE id = :k; UPDATE public.vehicles SET merged_into_vehicle_id = NULL WHERE id = :g;
SELECT pg_temp.ok('a pair that no longer stands is refused', public.fill_facts_for_merged_pair(:p, 'test') ->> 'error' = 'pair_not_current');

-- a value rejected on the kept car does not come back
UPDATE public.vehicles SET merged_into_vehicle_id = :k WHERE id = :g; UPDATE public.vehicles SET mileage = NULL, body_style = NULL WHERE id = :k;
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, status) VALUES (:k, 'color', 'WHITE', 'other', 'rejected');
SELECT public.fill_facts_for_merged_pair(:p, 'test') AS r \gset
SELECT pg_temp.ok('a rejected value stays out', NOT (:'r'::jsonb -> 'filled') ? 'color' AND (:'r'::jsonb -> 'unsourced') ? 'color' AND (:'r'::jsonb -> 'filled') ? 'mileage');
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test');
DELETE FROM public.field_evidence WHERE source_type = 'other';

-- a trigger that refuses the write: by raising, and by keeping the row as it was
CREATE TEMP TABLE v1 AS SELECT id, to_jsonb(v) j FROM public.vehicles v; CREATE TEMP TABLE e1 AS SELECT id, to_jsonb(e) j FROM public.field_evidence e;
CREATE TEMP TABLE m1 AS SELECT merge_journal j FROM public.vehicle_merge_proposals WHERE id = :p;
CREATE FUNCTION pg_temp.as_before() RETURNS boolean LANGUAGE sql AS $$ SELECT
  NOT EXISTS (SELECT 1 FROM public.vehicles v JOIN v1 USING (id) WHERE to_jsonb(v) <> v1.j) AND NOT EXISTS (SELECT 1 FROM public.field_evidence e JOIN e1 USING (id) WHERE to_jsonb(e) <> e1.j) $$;
CREATE FUNCTION public.refuse() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF TG_ARGV[0] = 'raise' THEN RAISE EXCEPTION 'refused'; END IF; RETURN NULL; END $$;
CREATE TRIGGER refuse BEFORE UPDATE OF mileage ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.refuse('raise');
DO $$ BEGIN PERFORM public.fill_facts_for_merged_pair('00000000-0000-0000-0000-0000000000c1', 'test'); RAISE EXCEPTION 'not reached';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'refused' THEN RAISE; END IF; END $$;
SELECT pg_temp.ok('a refused write leaves nothing half done', pg_temp.as_before() AND (SELECT merge_journal FROM public.vehicle_merge_proposals WHERE id = :p) = (SELECT j FROM m1));
DROP TRIGGER refuse ON public.vehicles;
CREATE TRIGGER refuse BEFORE UPDATE OF mileage ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.refuse('quiet');
SELECT public.fill_facts_for_merged_pair(:p, 'test') AS r \gset
SELECT pg_temp.ok('a quietly refused write moves no evidence and claims nothing', pg_temp.as_before() AND :'r'::jsonb -> 'filled' = '{}' AND :'r'::jsonb -> 'evidence_moved' = '[]');
DROP TRIGGER refuse ON public.vehicles;
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test');

-- a second car merged onto the same kept car: undoing the first fill leaves the second one's
\set h '''00000000-0000-0000-0000-00000000000d'''
\set q '''00000000-0000-0000-0000-0000000000c2'''
INSERT INTO public.vehicles (id, status, merged_into_vehicle_id, deleted_at, mileage, fuel_type) VALUES (:h, 'merged', :k, now(), 99000, 'Gas');
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, source_confidence, supporting_signals, status) VALUES
  (:h, 'mileage', '99000', 'mecum', 80, '[{"url":"https://example.test/c"}]', 'pending'), (:h, 'fuel_type', 'Gas', 'mecum', 80, '[{"url":"https://example.test/c"}]', 'pending');
INSERT INTO public.vehicle_merge_proposals VALUES (:q, :k, :h, 'merged', '{}');
SELECT public.fill_facts_for_merged_pair(:p, 'test');
SELECT public.fill_facts_for_merged_pair(:q, 'test') AS r \gset
SELECT pg_temp.ok('the second merge fills only what is still empty', :'r'::jsonb -> 'filled' = '{"fuel_type":"Gas"}' AND :'r'::jsonb -> 'differs' ? 'mileage');
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test');
SELECT pg_temp.ok('undo of the first leaves the second', (SELECT mileage IS NULL AND color IS NULL AND fuel_type = 'Gas' FROM public.vehicles WHERE id = :k)
  AND (SELECT vehicle_id FROM public.field_evidence WHERE proposed_value = 'Gas') = :k AND (SELECT vehicle_id FROM public.field_evidence WHERE proposed_value = '96768') = :g);
SELECT public.undo_fill_facts_for_merged_pair(:q, 'test');
SELECT pg_temp.ok('undo of both: as before', pg_temp.as_before());

-- a field left out: named in the receipt with its reason, and still out when the pair is undone and filled again
SELECT public.fill_facts_for_merged_pair(:p, 'test', '{"mileage":"page says kilometres"}') AS r \gset
SELECT pg_temp.ok('a field left out is not filled, the rest is', :'r'::jsonb -> 'filled' = '{"color":"White","body_style":"Coupe"}' AND (SELECT mileage IS NULL FROM public.vehicles WHERE id = :k)
  AND (SELECT vehicle_id FROM public.field_evidence WHERE proposed_value = '96768') = :g AND NOT (:'r'::jsonb -> 'source') ? 'mileage');
SELECT pg_temp.ok('the receipt says what and why', (SELECT merge_journal #> '{facts,left_out}' FROM public.vehicle_merge_proposals WHERE id = :p) = '{"mileage":{"merged":96768,"why":"page says kilometres"}}');
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test');
SELECT pg_temp.ok('undo of a partial fill: as before', pg_temp.as_before());
SELECT public.fill_facts_for_merged_pair(:p, 'test') AS r \gset
SELECT pg_temp.ok('filled again without the word, it stays out', NOT (:'r'::jsonb -> 'filled') ? 'mileage' AND :'r'::jsonb #>> '{left_out,mileage,why}' = 'page says kilometres' AND (:'r'::jsonb -> 'filled') ? 'color');
SELECT public.undo_fill_facts_for_merged_pair(:p, 'test');
CREATE FUNCTION pg_temp.refused(j jsonb) RETURNS text LANGUAGE plpgsql AS $$ BEGIN PERFORM public.fill_facts_for_merged_pair('00000000-0000-0000-0000-0000000000c1', 'test', j); RETURN NULL;
  EXCEPTION WHEN invalid_parameter_value THEN RETURN SQLERRM; END $$;
SELECT pg_temp.ok('an unknown field is an error', pg_temp.refused('{"milage":"typo"}') LIKE '%unknown field milage' AND pg_temp.refused('{"vin":"x"}') LIKE '%unknown field vin');
SELECT pg_temp.ok('no reason is an error', pg_temp.refused('{"color":""}') LIKE '%no reason%' AND pg_temp.refused('{"color":null}') LIKE '%no reason%' AND pg_temp.refused('["color"]') LIKE '%must be an object%' AND pg_temp.refused(NULL) LIKE '%must be an object%');
SELECT pg_temp.ok('a refused call changes nothing', pg_temp.as_before() AND (SELECT NOT merge_journal ? 'facts' FROM public.vehicle_merge_proposals WHERE id = :p));

-- only the service role runs these, and the reverse refuses while a fill stands
SELECT pg_temp.ok('no public execute', NOT has_function_privilege('anon', 'public.merge_fill_facts(uuid,uuid,jsonb)', 'execute') AND NOT has_function_privilege('authenticated', 'public.fill_facts_for_merged_pair(uuid,text,jsonb)', 'execute')
  AND has_function_privilege('service_role', 'public.undo_fill_facts_for_merged_pair(uuid,text)', 'execute'));
\ir ../rollbacks/20261231162100_merge_fill_leave_out_down.sql
SELECT pg_temp.ok('reverse gives back the functions as they were', NOT EXISTS (SELECT f, h, d, a FROM f0 EXCEPT SELECT p.oid::regprocedure::text, md5(p.prosrc), obj_description(p.oid), p.proacl::text FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace)
  AND to_regprocedure('public.merge_fill_facts(uuid,uuid,jsonb)') IS NULL AND to_regprocedure('public.fill_facts_for_merged_pair(uuid,text,jsonb)') IS NULL);
\ir ../rollbacks/20261231113700_merge_fill_facts_down.sql
SELECT pg_temp.ok('reverse removes the three functions', to_regprocedure('public.merge_fill_facts(uuid,uuid)') IS NULL AND to_regprocedure('public.fill_facts_for_merged_pair(uuid,text)') IS NULL);
