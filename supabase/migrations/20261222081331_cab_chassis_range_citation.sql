-- A missing warning is ambiguous. Carry a positive rule result only on
-- the same single, public, source-bound claim. It remains a listing claim.
-- Keep rule_flags, rank, access checks, withdrawals and grants unchanged.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='10s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.identifier_consensus(uuid,text)'::regprocedure))
     NOT IN ('c096ac798e2c5caa8e13209c9d80d57b','578ce52fd2695c0124e1ca7dbcceb83b') THEN
    RAISE EXCEPTION 'identifier_consensus has changed. Review the current reader first';
  END IF;
END $guard$;

DO $bind$
DECLARE
  reader regprocedure := 'public.identifier_consensus(uuid,text)'::regprocedure;
  before_sql text := pg_get_functiondef(reader);
  after_sql text;
BEGIN
  IF md5(before_sql)='578ce52fd2695c0124e1ca7dbcceb83b' THEN RETURN; END IF;
  after_sql := replace(before_sql,
    $old$select jsonb_build_object('current_chassis_listing', w.source_url)$old$,
    $new$select jsonb_build_object('current_chassis_listing', w.source_url)
             || case when w.rule_status='in_range' then '{"current_chassis_rule":"in_range"}'::jsonb else '{}'::jsonb end$new$);
  IF md5(after_sql)<>'578ce52fd2695c0124e1ca7dbcceb83b' THEN
    RAISE EXCEPTION 'Unexpected chassis reader definition';
  END IF;
  EXECUTE after_sql;
  IF md5(pg_get_functiondef(reader))<>md5(after_sql) THEN
    RAISE EXCEPTION 'Chassis reader verification failed';
  END IF;
END $bind$;
COMMIT;
