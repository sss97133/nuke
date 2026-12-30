-- Only on the disposable local PostgreSQL 17 contract runner.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.work_sessions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('fixture.uid', true), '')::uuid
$$;
CREATE FUNCTION pg_temp.k(n int) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION pg_temp.check_answer(label text, ok boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS NOT TRUE THEN RAISE EXCEPTION 'Failed %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, owner_id uuid, user_id uuid);
CREATE TABLE public.work_sessions (
  id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), owner_confirmed_by uuid,
  owner_confirmed_at timestamptz, updated_at timestamptz
);
CREATE VIEW public.user_vehicle_roles AS
  SELECT md5('22')::uuid AS vehicle_id, md5('1')::uuid AS user_id, 'co_owner'::text AS role;
-- Only the definitions being replaced, from their original migrations.
\set single `sed -n '/^CREATE OR REPLACE FUNCTION public.confirm_work_session(/,/^\$function\$;/p' supabase/migrations/20260613190000_asset_provenance_engine.sql`
\set bulk `sed -n '/^CREATE OR REPLACE FUNCTION public.confirm_work_sessions_bulk(/,/^\$function\$;/p' supabase/migrations/20261018201500_org_chronology_session_confirm_functions.sql`
:single
:bulk
REVOKE ALL ON FUNCTION public.confirm_work_session(uuid,boolean) FROM PUBLIC;
CREATE TEMP TABLE original AS SELECT oid, pg_get_functiondef(oid) AS def, proacl
 FROM pg_proc WHERE proname IN ('confirm_work_session','confirm_work_sessions_bulk');
INSERT INTO public.vehicles VALUES
 (pg_temp.k(20),NULL,NULL), (pg_temp.k(21),pg_temp.k(1),NULL),
 (pg_temp.k(22),NULL,NULL), (pg_temp.k(23),NULL,NULL);
INSERT INTO public.work_sessions (id,user_id,vehicle_id) VALUES
 (pg_temp.k(11),pg_temp.k(1),pg_temp.k(20)),
 (pg_temp.k(12),pg_temp.k(2),pg_temp.k(21)),
 (pg_temp.k(13),pg_temp.k(2),pg_temp.k(22)),
 (pg_temp.k(14),pg_temp.k(2),pg_temp.k(23)),
 (pg_temp.k(15),NULL,NULL);
SELECT set_config('fixture.uid', pg_temp.k(1)::text, false);
BEGIN;
SELECT pg_temp.check_answer('prior omission confirmed one', (confirm_work_session(pg_temp.k(11))->>'confirmed')::boolean);
SELECT pg_temp.check_answer('prior omission confirmed batch', confirm_work_sessions_bulk(ARRAY[pg_temp.k(12)])=1);
ROLLBACK;
\ir ../migrations/20261230085000_explicit_work_answer.sql
\ir ../migrations/20261230085000_explicit_work_answer.sql
SELECT pg_temp.check_answer('both identities and grants retained',
  (SELECT count(*)=2 FROM original o JOIN pg_proc p USING (oid) WHERE p.proacl IS NOT DISTINCT FROM o.proacl));
SELECT pg_temp.check_answer('absent answer',confirm_work_session(pg_temp.k(11))->>'error'='decision_required');
SELECT pg_temp.check_answer('null answer',confirm_work_session(pg_temp.k(11),NULL)->>'error'='decision_required');
DO $$ BEGIN
  BEGIN
    PERFORM confirm_work_sessions_bulk(ARRAY[pg_temp.k(11)]);
    RAISE EXCEPTION 'missing batch answer accepted';
  EXCEPTION WHEN null_value_not_allowed THEN NULL; END;
  BEGIN
    PERFORM confirm_work_sessions_bulk(ARRAY[pg_temp.k(11)],NULL);
    RAISE EXCEPTION 'null batch answer accepted';
  EXCEPTION WHEN null_value_not_allowed THEN NULL; END;
END $$;
SELECT pg_temp.check_answer('no signature', NOT EXISTS (SELECT FROM work_sessions WHERE owner_confirmed_at IS NOT NULL));
SELECT pg_temp.check_answer('single requires the worker even for a vehicle owner',
  confirm_work_session(pg_temp.k(12),true)->>'error'='not_authorized');
SELECT pg_temp.check_answer('detached after refusal',confirm_work_session(pg_temp.k(15),true)->>'error'='not_authorized');
SELECT pg_temp.check_answer('missing row',confirm_work_session(pg_temp.k(16),true)->>'error'='not_authorized');
SELECT pg_temp.check_answer('single receipt',
  confirm_work_session(pg_temp.k(11),true)=jsonb_build_object('ok',true,'session_id',pg_temp.k(11),'confirmed',true));
SELECT pg_temp.check_answer('explicit bulk with unrelated and refused days',
  confirm_work_sessions_bulk(ARRAY[pg_temp.k(11),pg_temp.k(12),pg_temp.k(13),pg_temp.k(14),pg_temp.k(15)],true)=3);
SELECT pg_temp.check_answer('signer is the actor',
  (SELECT count(*)=3 FROM work_sessions WHERE owner_confirmed_by=auth.uid() AND owner_confirmed_at IS NOT NULL));
SELECT pg_temp.check_answer('other and detached left alone',
  NOT EXISTS (SELECT FROM work_sessions WHERE id IN (pg_temp.k(14),pg_temp.k(15)) AND updated_at IS NOT NULL));
SELECT set_config('fixture.uid','',false);
SELECT pg_temp.check_answer('no actor cannot clear or sign',
  confirm_work_session(pg_temp.k(11),false)->>'error'='not_authorized'
  AND confirm_work_session(pg_temp.k(14),true)->>'error'='not_authorized');
SELECT set_config('fixture.uid', pg_temp.k(1)::text, false);
SELECT pg_temp.check_answer('clear is explicit',confirm_work_session(pg_temp.k(11),false)->>'confirmed'='false');
SELECT pg_temp.check_answer('own confirmation cleared',
  (SELECT owner_confirmed_at IS NULL AND owner_confirmed_by IS NULL FROM work_sessions WHERE id=pg_temp.k(11)));
SELECT pg_temp.check_answer('role alone cannot clear',confirm_work_sessions_bulk(ARRAY[pg_temp.k(12),pg_temp.k(13)],false)=1);
SELECT pg_temp.check_answer('co-owner signature remains',
  (SELECT owner_confirmed_by=auth.uid() FROM work_sessions WHERE id=pg_temp.k(13)));
\ir ../rollbacks/20261230085000_explicit_work_answer_down.sql
SELECT pg_temp.check_answer('original definitions and privileges restored',
  (SELECT count(*)=2 FROM original o JOIN pg_proc p USING (oid)
    WHERE pg_get_functiondef(o.oid)=o.def AND p.proacl IS NOT DISTINCT FROM o.proacl));
