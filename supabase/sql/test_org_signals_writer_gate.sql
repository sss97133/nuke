-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_org_signals_gate -f this-file.sql
-- Contract for 20261224235821 (get_effective_org_config reads stored signals) and 20261224235822 (three writers
-- revoked). Synthetic rows only; never production. The four organization functions are the bodies read from production
-- on 2026-12-24; the two refresh functions and card_county_fold_run are stubs with the live signatures and grants.
--
-- It proves:
--   * before: a logged-out config call writes the organization row and returns the receipt sums;
--   * the revoke refuses while the old config body is in place;
--   * after: a logged-out or signed-in config call writes nothing, answers the default when nothing is stored, and
--     never returns the sums; explicit settings and stored signals answer as before; the three writers refuse both;
--   * the owner-run paths still work: a signed-in receipt or timeline insert stores signals through the trigger, the
--     service role runs compute_and_store_primary_focus on an empty organization, card_county_fold_run its refresh;
--   * a rerun changes nothing, and the undo puts back the body, volatility and grants.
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

CREATE TABLE public.t_log (fn text);
CREATE FUNCTION public.card_county_home_refresh(p_limit integer DEFAULT 4000, p_use_ccb boolean DEFAULT false) RETURNS integer
  LANGUAGE sql SECURITY DEFINER AS $$ INSERT INTO public.t_log VALUES ('home') RETURNING 1 $$;
CREATE FUNCTION public.refresh_finish_track_record_cache() RETURNS jsonb
  LANGUAGE sql SECURITY DEFINER AS $$ INSERT INTO public.t_log VALUES ('finish') RETURNING '{}'::jsonb $$;
CREATE FUNCTION public.card_county_fold_run(integer) RETURNS integer
  LANGUAGE plpgsql SECURITY DEFINER AS $$ BEGIN RETURN public.card_county_home_refresh($1, true); END $$;
REVOKE EXECUTE ON FUNCTION public.card_county_fold_run(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_county_home_refresh(integer, boolean), public.refresh_finish_track_record_cache(),
  public.card_county_fold_run(integer) TO service_role;

-- Organizations: 1 has receipts and nothing stored, 2 has explicit type, 3 a ui_config, 4 and 5 nothing at all,
-- 6 is private, 7 has a vehicle.
CREATE FUNCTION pg_temp.org(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-00000000000' || n)::uuid $$;
INSERT INTO public.organizations (id, business_type, ui_config, is_public)
SELECT pg_temp.org(n), CASE n WHEN 2 THEN 'garage' ELSE 'other' END,
       CASE n WHEN 3 THEN '{"type":"collection","primary_focus":"collection"}'::jsonb END, n <> 6 FROM generate_series(1, 7) n;
INSERT INTO public.vehicles (id) VALUES (pg_temp.org(1));
INSERT INTO public.organization_vehicles VALUES (pg_temp.org(7), pg_temp.org(1), 'owner', 'active');
ALTER TABLE public.receipts DISABLE TRIGGER t_receipts;
INSERT INTO public.receipts (scope_type, scope_id, total) VALUES ('org', pg_temp.org(1)::text, 10), ('org', pg_temp.org(1)::text, 30);
ALTER TABLE public.receipts ENABLE TRIGGER t_receipts;

CREATE TEMP TABLE before_acl AS SELECT oid, proacl::text acl, provolatile v, md5(prosrc) m FROM pg_proc WHERE pronamespace = 'public'::regnamespace;
-- The table owner reads past the policy, so these see every row.
CREATE FUNCTION pg_temp.stored(n int) RETURNS jsonb LANGUAGE sql AS $$ SELECT data_signals FROM public.organizations WHERE id = pg_temp.org(n) $$;

-- 1. Before.
SET ROLE anon;
CREATE TEMP TABLE a1 AS SELECT public.get_effective_org_config(pg_temp.org(1)) c;
SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('before: a logged-out config call wrote the organization row', pg_temp.stored(1) IS NOT NULL);
SET ROLE anon;
SELECT pg_temp.ok('before: it returned the receipt sums', (c #>> '{data_signals,receipts,total_investment}')::numeric = 40
  AND (c #>> '{data_signals,receipts,avg_value}')::numeric = 20) FROM a1;
CREATE TEMP TABLE same_before AS SELECT n, public.get_effective_org_config(pg_temp.org(n)) c FROM unnest(ARRAY[2, 3, 6]) n;
GRANT SELECT ON same_before TO authenticated;
SET ROLE dm_contract_deployer;

-- 2. The revoke refuses while a visitor's config call still needs the writer.
\set ON_ERROR_STOP off
\ir ../migrations/20261224235822_org_signals_and_refresh_writers_revoke.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('the revoke alone is refused and changes no grant',
  NOT EXISTS (SELECT FROM pg_proc p JOIN before_acl b USING (oid) WHERE p.proacl::text IS DISTINCT FROM b.acl));

-- 3. Both, twice.
\ir ../migrations/20261224235821_org_config_reads_stored_signals.sql
\ir ../migrations/20261224235822_org_signals_and_refresh_writers_revoke.sql
\ir ../migrations/20261224235821_org_config_reads_stored_signals.sql
\ir ../migrations/20261224235822_org_signals_and_refresh_writers_revoke.sql
SELECT pg_temp.ok('after: only the three writers changed grants, only the config changed body',
  (SELECT count(*) FROM pg_proc p JOIN before_acl b USING (oid) WHERE p.proacl::text IS DISTINCT FROM b.acl) = 3
  AND (SELECT array_agg(p.proname::text) FROM pg_proc p JOIN before_acl b USING (oid) WHERE md5(p.prosrc) <> b.m) = ARRAY['get_effective_org_config']);

-- 4. Logged-out and signed-in callers.
CREATE FUNCTION pg_temp.caller_checks(who text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c jsonb;
BEGIN
  c := public.get_effective_org_config(pg_temp.org(1));
  PERFORM pg_temp.ok(who || ': stored signals answer, with the count and without either sum',
    c ->> 'source' = 'data_driven' AND (c #>> '{data_signals,receipts,total}')::int = 2
    AND NOT c::text ~ 'total_investment|avg_value');
  PERFORM pg_temp.ok(who || ': nothing stored answers the default', public.get_effective_org_config(pg_temp.org(4)) =
    '{"source":"default","config":{"type":"unknown","primary_focus":"mixed"},"respect_explicit":false,"effective_type":"unknown","effective_primary_focus":"mixed"}');
  PERFORM pg_temp.ok(who || ': explicit type, ui_config and a private organization answer as before',
    NOT EXISTS (SELECT FROM same_before s WHERE public.get_effective_org_config(pg_temp.org(s.n)) <> s.c));
  PERFORM pg_temp.ok(who || ': the three writers refuse',
    pg_temp.denied('SELECT public.analyze_organization_data_signals(pg_temp.org(4))')
    AND pg_temp.denied('SELECT public.card_county_home_refresh(1, false)')
    AND pg_temp.denied('SELECT public.refresh_finish_track_record_cache()'));
END $$;
SET ROLE anon;
SELECT pg_temp.caller_checks('logged out');
SET ROLE authenticated;
SELECT pg_temp.caller_checks('signed in');
SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('after: those calls wrote nothing', pg_temp.stored(4) IS NULL AND NOT EXISTS (SELECT FROM public.t_log));

-- 5. The owner-run paths.
SET ROLE authenticated;
INSERT INTO public.receipts (scope_type, scope_id, total) VALUES ('org', pg_temp.org(4)::text, 5);
INSERT INTO public.timeline_events (vehicle_id, event_type) VALUES (pg_temp.org(1), 'work');
SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('a signed-in receipt insert stores signals through the trigger', (pg_temp.stored(4) #>> '{receipts,total}')::int = 1);
SELECT pg_temp.ok('a signed-in timeline insert stores signals and the focus through the trigger',
  (pg_temp.stored(7) #>> '{timeline,work_events}')::int = 1
  AND (SELECT primary_focus FROM public.organizations WHERE id = pg_temp.org(7)) = 'inventory');
SET ROLE service_role;
SELECT pg_temp.ok('the service role computes a focus for an organization with nothing stored', public.compute_and_store_primary_focus(pg_temp.org(5)) = 'mixed');
SELECT pg_temp.ok('the service role runs the fold and both refreshes', public.card_county_fold_run(1) = 1
  AND public.card_county_home_refresh() = 1 AND public.refresh_finish_track_record_cache() = '{}');
SET ROLE dm_contract_deployer;
-- compute_and_store_primary_focus swallows a refused writer, so the stored row is the proof that it ran.
SELECT pg_temp.ok('and the writer it calls stored the signals', pg_temp.stored(5) IS NOT NULL);
SELECT pg_temp.ok('the fold reached the refresh', (SELECT count(*) FROM public.t_log WHERE fn = 'home') = 2);

-- 6. Undo. The body cannot go back first: it would call a writer its visitors may not execute.
\set ON_ERROR_STOP off
\ir ../rollbacks/20261224235821_org_config_reads_stored_signals_down.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('undo in the wrong order is refused and keeps the new body',
  (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_effective_org_config(uuid)'::regprocedure) = '09dbffc3c33209cada8ee89966113273');
\ir ../rollbacks/20261224235822_org_signals_and_refresh_writers_revoke_down.sql
\ir ../rollbacks/20261224235821_org_config_reads_stored_signals_down.sql
SELECT pg_temp.ok('undo: every body, volatility and privilege is back', NOT EXISTS (
  SELECT FROM pg_proc p JOIN before_acl b USING (oid) WHERE md5(p.prosrc) <> b.m OR p.provolatile <> b.v
    OR (SELECT array_agg(x::text ORDER BY x::text) FROM unnest(p.proacl) x) IS DISTINCT FROM
       (SELECT array_agg(x::text ORDER BY x::text) FROM unnest(b.acl::aclitem[]) x)));
SELECT 'organization signals writer gate contract: PASS' AS result;
