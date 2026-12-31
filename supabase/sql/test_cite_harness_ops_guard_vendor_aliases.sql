-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_cite_harness_ops_guard_vendor_aliases.sql
-- Contract for 20261216062000_cite_harness_ops_guard_vendor_aliases.sql: harness_model_rules, ops_session_guard_rule and
-- supply_vendor_aliases get a citation on every row and are enforced; the harness immutability guard stays on; an uncited
-- row is refused afterwards; the rollback returns the three tables to their earlier registry state.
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
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

\ir ../migrations/20261215204500_reference_citations.sql

-- The three tables as production has them before the migration (rule versions are immutable).
CREATE TABLE public.harness_model_rules (rule_key text, version text, is_current boolean DEFAULT true, superseded_at timestamptz, PRIMARY KEY (rule_key, version));
CREATE FUNCTION public.harness_model_rule_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'harness check versions are retained'; END IF;
  IF to_jsonb(NEW) - ARRAY['is_current','superseded_at'] IS DISTINCT FROM to_jsonb(OLD) - ARRAY['is_current','superseded_at']
     OR NOT OLD.is_current OR NEW.is_current OR NEW.superseded_at IS NULL THEN
    RAISE EXCEPTION 'harness check definitions change by a new version';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER harness_model_rules_immutable BEFORE UPDATE OR DELETE ON public.harness_model_rules FOR EACH ROW EXECUTE FUNCTION public.harness_model_rule_guard();
INSERT INTO public.harness_model_rules (rule_key, version) VALUES
  ('circuit_segments','1'),('segment_links','1'),('segment_specification','1'),('wire_stock_key','1'),('material_source_status','1'),
  ('new_wire_demand','1'),('planned_wire_amount','1'),('termination_cavity_key','1'),('terminal_catalog_key','1'),('seal_catalog_key','1'),
  ('tool_catalog_key','1'),('engineering_coverage','1'),('new_wire_demand','2'),('segment_links','3'),('termination_cavity_key','2'),
  ('circuit_segments','2'),('component_source_status','1'),('component_part_assignment','1'),('component_quantity_basis','1'),('segment_plan_agreement','1');
CREATE TABLE public.ops_session_guard_rule (application_name text PRIMARY KEY, action text NOT NULL);
INSERT INTO public.ops_session_guard_rule VALUES ('agent_read','cancel'),('repo_q','cancel'),('pg_cron','exempt'),('supabase_deploy','exempt'),('*','log');
CREATE TABLE public.supply_vendor_aliases (alias_key text PRIMARY KEY, vendor_slug text NOT NULL);
INSERT INTO public.supply_vendor_aliases VALUES ('classic industries','classic_industries'), ('american polishing & plating','american_polishing_plating'),
  ('auto zone','autozone'),('autozone','autozone'),('carquest','carquest'),('carquest auto parts','carquest'),('champion cooling systems','champion_cooling_systems'),
  ('cj pony parts inc','cj_pony_parts'),('cti industrial supply','cti_industrial_supply'),('davis off road','davis_off_road'),('ecklers','ecklers'),
  ('ernie''s upholstery','ernies_upholstery'),('george''s tire & auto repair','georges_tire_auto_repair'),('harbor freight','harbor_freight'),
  ('harbor freight tools','harbor_freight'),('holley','holley'),('holley performance products inc','holley'),('km racing','km_racing'),
  ('lesa''s auto body supplies inc','lesas_auto_body_supplies'),('lmc truck','lmc_truck'),('lowe''s','lowes'),('offroad design','offroad_design'),
  ('o''reilly','oreilly_auto_parts'),('o reilly auto parts','oreilly_auto_parts'),('o''reilly auto parts','oreilly_auto_parts'),('reilly auto parts','oreilly_auto_parts'),
  ('reilly parts','oreilly_auto_parts'),('rockauto','rockauto'),('sms auto fabrics','sms_auto_fabrics'),('snap on tools order','snap_on'),
  ('speedway motors','speedway_motors'),('summit racing','summit_racing'),('toms offroad','toms_offroad'),('toms offroad inc','toms_offroad'),
  ('tuckers classic auto parts','tuckers_classic_auto_parts'),('wild horses 4x4','wild_horses_4x4'),('wild horses inc','wild_horses_4x4');

\ir ../migrations/20261216062000_cite_harness_ops_guard_vendor_aliases.sql

SELECT pg_temp.ok('every harness rule version is cited', (SELECT count(*) = 20 AND bool_and(citation IS NOT NULL) FROM public.harness_model_rules));
SELECT pg_temp.ok('every guard rule is cited', (SELECT count(*) = 5 AND bool_and(citation IS NOT NULL) FROM public.ops_session_guard_rule));
SELECT pg_temp.ok('every vendor alias is cited', (SELECT count(*) = 37 AND bool_and(citation IS NOT NULL) FROM public.supply_vendor_aliases));
SELECT pg_temp.ok('classic industries cites the day-documents migration', (SELECT citation LIKE 'supabase/migrations/20261111090000_day_documents_vendor_page_install.sql@6b57a02b3:%' FROM public.supply_vendor_aliases WHERE alias_key = 'classic industries'));
SELECT pg_temp.ok('new_wire_demand v2 cites the manual-sheets migration', (SELECT citation LIKE 'supabase/migrations/20261126021500_harness_manual_sheets.sql@ad09f3e41:%' FROM public.harness_model_rules WHERE rule_key = 'new_wire_demand' AND version = '2'));
SELECT pg_temp.ok('the three tables are enforced', (SELECT count(*) = 3 FROM public.reference_table_registry WHERE table_name IN ('harness_model_rules','ops_session_guard_rule','supply_vendor_aliases') AND status = 'enforced'));
SELECT pg_temp.ok('no registry violations', NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE table_name IN ('harness_model_rules','ops_session_guard_rule','supply_vendor_aliases')));
SELECT pg_temp.ok('an uncited vendor alias is refused', pg_temp.fails($$INSERT INTO public.supply_vendor_aliases (alias_key, vendor_slug) VALUES ('x', 'y')$$, '23502'));
SELECT pg_temp.ok('an uncited guard rule is refused', pg_temp.fails($$INSERT INTO public.ops_session_guard_rule (application_name, action) VALUES ('z', 'log')$$, '23502'));
SELECT pg_temp.ok('the harness immutability guard is on', (SELECT tgenabled = 'O' FROM pg_trigger WHERE tgname = 'harness_model_rules_immutable'));
SELECT pg_temp.ok('a harness definition still cannot be edited', pg_temp.fails($$UPDATE public.harness_model_rules SET citation = 'changed' WHERE rule_key = 'wire_stock_key'$$, 'P0001'));
SELECT pg_temp.ok('the fold writes a citation for a promoted alias', (SELECT prosrc LIKE '%vendor_organization_proposals '' || p.id || '': alias promoted%' FROM pg_proc WHERE proname = 'vendor_organization_proposals_fold'));

\ir ../rollbacks/20261216062000_cite_harness_ops_guard_vendor_aliases_down.sql

SELECT pg_temp.ok('rollback drops the citation columns', (SELECT count(*) = 0 FROM information_schema.columns WHERE table_schema = 'public' AND column_name = 'citation' AND table_name IN ('harness_model_rules','ops_session_guard_rule','supply_vendor_aliases')));
SELECT pg_temp.ok('rollback restores the fold without citation', (SELECT prosrc NOT LIKE '%citation%' FROM pg_proc WHERE proname = 'vendor_organization_proposals_fold'));
SELECT pg_temp.ok('rollback keeps the harness guard on', (SELECT tgenabled = 'O' FROM pg_trigger WHERE tgname = 'harness_model_rules_immutable'));
SELECT 'cite harness/ops guard/vendor aliases contract: ok';
