-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_org_receipt_sums -f this-file.sql
-- Contract for 20261224235840_org_signals_drop_receipt_sums. Synthetic rows only; never production. The four organization
-- functions are the bodies read from production on 2026-12-24, with production's trigger columns and column grants.
--
-- It proves:
--   * before: a visitor reads the receipt sums from the table, the view and both functions;
--   * after: a visitor reads no receipt amount from any of the four, and every other signal is unchanged;
--   * the update does not start the writer and touches only rows with a nonzero amount;
--   * later receipt inserts, settings edits and direct calls store counts and no amount, for small and large organizations;
--   * grants and settings are kept, a rerun changes nothing, and the undo restores the body.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.organizations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '60s';
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role', 'dm_contract_deployer'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role, dm_contract_deployer;
-- The owner is not a superuser, so an owner-run call passes on its grants and not on superuser rights.
GRANT CREATE ON SCHEMA public TO dm_contract_deployer;
SET ROLE dm_contract_deployer;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.denied(p_sql text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;

\ir helpers/organizations_businesses_live_20261019.sql
ALTER VIEW public.businesses SET (security_invoker = true);
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
CREATE POLICY pub ON public.organizations FOR SELECT USING (is_public);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, sale_date date, sale_price numeric);
CREATE TABLE public.organization_vehicles (organization_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), relationship_type text, status text);
CREATE TABLE public.receipts (id uuid DEFAULT gen_random_uuid(), scope_type text, scope_id text, total numeric);
CREATE TABLE public.timeline_events (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), event_type text, duration_hours numeric, source_type text);
CREATE TABLE public.vehicle_images (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), category text);
-- Clients hold column grants only, as in production: the columns the config reads through the view, and every
-- table column the view itself reads, which PostgreSQL checks for a security_invoker view.
REVOKE ALL ON public.organizations, public.businesses FROM anon, authenticated;
GRANT SELECT ON public.organizations, public.businesses TO service_role;
GRANT SELECT (id, business_type, specializations, services_offered, ui_config, data_signals)
  ON public.businesses TO anon, authenticated;
DO $$ BEGIN
  EXECUTE (SELECT format('GRANT SELECT (%s) ON public.organizations TO anon, authenticated', string_agg(DISTINCT quote_ident(a.attname), ', '))
    FROM pg_rewrite r JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = r.oid
    JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
   WHERE r.ev_class = 'public.businesses'::regclass AND d.refobjid = 'public.organizations'::regclass);
END $$;
GRANT INSERT ON public.receipts, public.timeline_events TO authenticated;

\ir fixtures/org_signals_live_20261224.sql
REVOKE EXECUTE ON FUNCTION public.compute_and_store_primary_focus(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.compute_and_store_primary_focus(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.analyze_organization_data_signals(uuid), public.get_effective_org_config(uuid) TO anon, authenticated, service_role;
CREATE TRIGGER t_receipts AFTER INSERT OR UPDATE ON public.receipts FOR EACH ROW
  WHEN (new.scope_type = 'org' AND new.scope_id IS NOT NULL) EXECUTE FUNCTION public.trigger_update_primary_focus();
CREATE TRIGGER t_timeline AFTER INSERT OR UPDATE ON public.timeline_events FOR EACH ROW EXECUTE FUNCTION public.trigger_update_primary_focus();

CREATE TRIGGER auto_update_primary_focus_on_businesses AFTER INSERT OR UPDATE OF ui_config, business_type ON public.organizations
  FOR EACH ROW EXECUTE FUNCTION public.trigger_update_primary_focus();
CREATE FUNCTION pg_temp.org(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-00000000000' || n)::uuid $$;

-- 1 explicit type with receipts, 2 no type with receipts, 3 a stored zero, 4 private with receipts, 5 nothing stored,
-- 6 more than 500 vehicles.
INSERT INTO public.organizations (id, business_type, is_public, total_vehicles)
SELECT pg_temp.org(n), CASE n WHEN 1 THEN 'garage' ELSE 'other' END, n <> 4, CASE n WHEN 6 THEN 501 ELSE 0 END FROM generate_series(1, 6) n;
-- Every sum contains 7777 or 3888. So can the microseconds of analyzed_at, now and then; pg_temp.amount leaves that key out.
INSERT INTO public.receipts (scope_type, scope_id, total)
SELECT 'org', pg_temp.org(n)::text, x FROM unnest(ARRAY[1, 2, 4]) n, unnest(ARRAY[7776.25, 1.25]) x;
SELECT public.analyze_organization_data_signals(pg_temp.org(3)) IS NOT NULL AS stored_zero;
CREATE FUNCTION pg_temp.amount(j jsonb) RETURNS boolean LANGUAGE sql AS $$
  SELECT (j #- '{analyzed_at}' #- '{data_signals,analyzed_at}')::text ~ '7777|3888' OR COALESCE(j #> '{receipts,total_investment}', '0') <> '0' OR COALESCE(j #> '{receipts,avg_value}', '0') <> '0' $$;

SELECT pg_temp.ok('the search for amounts ignores the time of the analysis and still finds a sum',
  NOT pg_temp.amount('{"analyzed_at": "2026-12-25T07:08:12.377771+00:00"}')
  AND NOT pg_temp.amount('{"data_signals": {"analyzed_at": "2026-12-25T07:08:12.388801+00:00"}}')
  AND pg_temp.amount('{"analyzed_at": "2026-12-25T07:08:12.1+00:00", "receipts": {"x": 7777.5}}'));
CREATE TEMP TABLE b AS SELECT id, data_signals s, intelligence_last_updated u, ctid::text c FROM public.organizations;
CREATE TEMP TABLE f AS SELECT oid, proacl::text acl, proconfig cfg, prosecdef d, md5(prosrc) m FROM pg_proc WHERE pronamespace = 'public'::regnamespace;

-- 1. Before.
SET ROLE anon;
SELECT pg_temp.ok('before: a visitor reads the sums from the table, the view and both functions',
  (SELECT count(*) = 2 FROM public.organizations WHERE pg_temp.amount(data_signals))
  AND (SELECT count(*) = 2 FROM public.businesses WHERE pg_temp.amount(data_signals))
  AND pg_temp.amount(public.get_effective_org_config(pg_temp.org(2)))
  AND pg_temp.amount(public.analyze_organization_data_signals(pg_temp.org(2))));
SELECT pg_temp.ok('before: an explicit type answers without signals', NOT public.get_effective_org_config(pg_temp.org(1)) ? 'data_signals');
CREATE TEMP TABLE cfg AS SELECT n, public.get_effective_org_config(pg_temp.org(n)) c FROM unnest(ARRAY[1, 2, 3]) n;
SET ROLE dm_contract_deployer;
UPDATE b SET s = o.data_signals, u = o.intelligence_last_updated, c = o.ctid::text FROM public.organizations o WHERE o.id = b.id;

-- 2. The migration.
\ir ../migrations/20261224235840_org_signals_drop_receipt_sums.sql
SELECT pg_temp.ok('after: only the two keys left the three rows with an amount, private one included, and the writer did not run',
  (SELECT count(*) = 3 FROM public.organizations o JOIN b USING (id) WHERE o.ctid::text <> b.c)
  AND NOT EXISTS (SELECT FROM public.organizations o JOIN b USING (id)
    WHERE o.intelligence_last_updated IS DISTINCT FROM b.u OR pg_temp.amount(o.data_signals)
       OR (o.ctid::text = b.c AND o.data_signals IS DISTINCT FROM b.s)
       OR (o.ctid::text <> b.c AND o.data_signals IS DISTINCT FROM b.s #- '{receipts,total_investment}' #- '{receipts,avg_value}')));
SELECT pg_temp.ok('after: grants, settings and the other functions are unchanged',
  NOT EXISTS (SELECT FROM pg_proc p JOIN f USING (oid) WHERE p.proacl::text IS DISTINCT FROM f.acl OR p.proconfig IS DISTINCT FROM f.cfg OR p.prosecdef <> f.d)
  AND (SELECT array_agg(p.proname::text) FROM pg_proc p JOIN f USING (oid) WHERE md5(p.prosrc) <> f.m) = ARRAY['analyze_organization_data_signals']);
SET ROLE anon;
SELECT pg_temp.ok('after: the config a visitor gets differs only by the two keys', NOT EXISTS (SELECT FROM cfg
  WHERE public.get_effective_org_config(pg_temp.org(n)) IS DISTINCT FROM c #- '{data_signals,receipts,total_investment}' #- '{data_signals,receipts,avg_value}'
    AND NOT (n = 3 AND public.get_effective_org_config(pg_temp.org(n)) = c)));

-- 3. Everything that starts the writer.
SET ROLE authenticated;
INSERT INTO public.receipts (scope_type, scope_id, total) VALUES ('org', pg_temp.org(2)::text, 7777), ('org', pg_temp.org(5)::text, 7777);
SET ROLE dm_contract_deployer;
UPDATE public.organizations SET ui_config = '{}' WHERE id = pg_temp.org(1);
SET ROLE anon;
SELECT pg_temp.ok('a visitor''s call returns and stores counts only', NOT pg_temp.amount(r) AND NOT r::text ~ 'total_investment|avg_value'
  AND (r #>> '{receipts,total}')::int = CASE n WHEN 2 THEN 3 WHEN 5 THEN 1 WHEN 6 THEN 0 ELSE 2 END)
  FROM unnest(ARRAY[1, 2, 5, 6]) n, LATERAL (SELECT public.analyze_organization_data_signals(pg_temp.org(n)) r) x;
SELECT pg_temp.ok('after all of that: a visitor reads no amount from the table, the view or the config',
  NOT EXISTS (SELECT FROM public.organizations WHERE pg_temp.amount(data_signals))
  AND NOT EXISTS (SELECT FROM public.businesses WHERE pg_temp.amount(data_signals))
  AND NOT EXISTS (SELECT FROM generate_series(1, 6) n WHERE pg_temp.amount(public.get_effective_org_config(pg_temp.org(n)))));
SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('the receipt trigger stored the new count', (SELECT (data_signals #>> '{receipts,total}')::int FROM public.organizations WHERE id = pg_temp.org(5)) = 1);

-- 4. Rerun and undo.
CREATE TEMP TABLE r AS SELECT id, ctid::text c FROM public.organizations;
\ir ../migrations/20261224235840_org_signals_drop_receipt_sums.sql
SELECT pg_temp.ok('a rerun touches no row', NOT EXISTS (SELECT FROM public.organizations o JOIN r USING (id) WHERE o.ctid::text <> r.c));
\ir ../rollbacks/20261224235840_org_signals_drop_receipt_sums_down.sql
SELECT pg_temp.ok('undo: the body, grants and settings are back, no row changed',
  NOT EXISTS (SELECT FROM pg_proc p JOIN f USING (oid) WHERE md5(p.prosrc) <> f.m OR p.proacl::text IS DISTINCT FROM f.acl OR p.proconfig IS DISTINCT FROM f.cfg)
  AND NOT EXISTS (SELECT FROM public.organizations o JOIN r USING (id) WHERE o.ctid::text <> r.c));
SELECT 'organization receipt sums contract: PASS' AS result;
