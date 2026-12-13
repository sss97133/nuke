-- PG17 only. Start at the deployed #4905 reader and exercise a real #4901 rekey.
\set ON_ERROR_STOP on
\ir test_vehicle_labor_appraisal_enqueue.sql
\set original_privacy `sed -n '/^CREATE OR REPLACE FUNCTION public.vehicle_image_privacy_withheld(/,/^[$]function[$];/p' supabase/migrations/20261125135000_gallery_plate_privacy_rule.sql`
:original_privacy
CREATE TEMP TABLE pre_key AS SELECT public.vehicle_labor_appraisal_logic_key() k;
\ir ../migrations/20261213132143_gallery_null_uploader.sql
SELECT public.assert((SELECT k <> public.vehicle_labor_appraisal_logic_key() FROM pre_key), 'privacy rekeys the fold');
CREATE TEMP TABLE deployed AS TABLE seed_identity;
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure),
    'FUNCTION public.vehicle_labor_appraisal_enqueue(', 'FUNCTION pg_temp.deployed_seed(');
END $$;
\ir ../migrations/20261213144600_labor_seed_visibility.sql
\ir ../migrations/20261213144600_labor_seed_visibility.sql
SELECT public.assert(NOT EXISTS (TABLE deployed EXCEPT TABLE seed_identity), 'identity, ACL, settings and key unchanged');

BEGIN;
SET LOCAL client_min_messages = warning;
SET LOCAL request.jwt.claims = '{"role":"service_role"}';
SET LOCAL request.jwt.claim.role = 'service_role';
\ir fixtures/labor_seed_inputs.sql

-- Compare observable state, including all queue fields except the non-transactional
-- sequence. The private scratch set can shrink, but the two output sets cannot.
CREATE FUNCTION pg_temp.capture_visibility(old boolean, cap int) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE result jsonb; snapshot jsonb;
BEGIN
  BEGIN
    PERFORM setseed(0.25);
    result := CASE WHEN old THEN pg_temp.deployed_seed(cap) ELSE public.vehicle_labor_appraisal_enqueue(cap) END;
    SELECT jsonb_build_object('result',result,
      'withheld',(SELECT jsonb_agg(vehicle_id ORDER BY vehicle_id) FROM _labor_withheld),
      'work',(SELECT jsonb_agg(w ORDER BY vehicle_id) FROM public.model_fold_work w),
      'signals',(SELECT jsonb_agg(to_jsonb(g) - 'id' ORDER BY vehicle_id,reason) FROM public.model_fold_signal g))
      INTO snapshot;
    PERFORM public.assert(current_setting('request.jwt.claims') = '{"role":"service_role"}'
      AND current_setting('request.jwt.claim.role') = 'service_role', 'claims restored');
    RAISE SQLSTATE 'Z0001';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN NULL;
  END;
  RETURN snapshot;
END $$;

CREATE FUNCTION pg_temp.compare_visibility(label text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE cap int; a jsonb; b jsonb;
BEGIN
  FOREACH cap IN ARRAY ARRAY[-1,0,1,500,700,NULL] LOOP
    a := pg_temp.capture_visibility(true,cap);
    b := pg_temp.capture_visibility(false,cap);
    PERFORM public.assert(a=b,format('seed parity %s cap %s',label,cap));
  END LOOP;
END $$;

SELECT pg_temp.compare_visibility('mixed freshness and four sources');
SELECT public.assert(pg_temp.capture_visibility(false,500)->'signals' @>
 '[{"vehicle_id":"10000000-0000-0000-0000-000000000003","reason":"labor_logic_key"}]',
 'anonymous null-uploader withholding still overrides a fresh fold');
UPDATE public.vehicle_labor_appraisal_state SET folded_key=(SELECT k FROM pre_key);
SELECT pg_temp.compare_visibility('small rekey');

-- Both ordered streams start with more than 500 invisible vehicles. Private,
-- NULL-public and deleted IDs cannot consume a slot in either stream.
INSERT INTO public.vehicles (id,is_public,deleted_at)
SELECT pg_temp.car(n), CASE WHEN n<=2400 AND n%3=0 THEN NULL ELSE n>2400 OR n%3=1 END,
       CASE WHEN n<=2400 AND n%3=1 THEN now() END FROM generate_series(1100,3900) n;
INSERT INTO public.evidence_judgment_requests (vehicle_id)
SELECT pg_temp.car(n) FROM generate_series(1100,3900) n;
DELETE FROM public.model_fold_work;
DELETE FROM public.model_fold_signal;
INSERT INTO public.model_fold_work (vehicle_id,state,priority,reasons,attempts,first_dirty_at,dirty_at,next_attempt_at)
SELECT pg_temp.car(n),'pending',9,'{sweep}',2,now()-interval '1 day',now(),now()+interval '1 hour'
 FROM generate_series(1100,3900,2) n;
-- Suppress the smaller earlier IDs so neither action can fill before the invisible prefix.
INSERT INTO public.model_fold_signal(vehicle_id,reason,priority)
SELECT id,'prior',8 FROM public.vehicles WHERE id < pg_temp.car(1100);
SELECT pg_temp.compare_visibility('large rekey');
DO $$ DECLARE r jsonb;
BEGIN
  r := public.vehicle_labor_appraisal_enqueue(500);
  PERFORM public.assert(r->>'raised'='500' AND r->>'queued'='500'
    AND (SELECT count(*)=1000 FROM _labor_need)
    AND NOT EXISTS (SELECT FROM _labor_need n LEFT JOIN public.vehicles v ON v.id=n.vehicle_id
                     WHERE v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL)
    AND (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM public.model_fold_work WHERE priority=4)
       = ARRAY(SELECT pg_temp.car(n) FROM generate_series(2402,3400,2) n)
    AND (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM public.model_fold_signal WHERE reason='labor_logic_key')
       = ARRAY(SELECT pg_temp.car(n) FROM generate_series(2401,3399,2) n),
    'both limits apply after visibility and ordering');
END $$;
SELECT pg_temp.compare_visibility('second pass with waiting work');

-- Exercise the full anonymous sample without changing which IDs are in scope.
INSERT INTO public.vehicle_labor_appraisal_state(vehicle_id)
SELECT pg_temp.car(n) FROM generate_series(1100,2300) n;
UPDATE public.vehicle_labor_appraisal_state SET read='{"image_id":"missing"}';
SELECT public.assert(pg_temp.capture_visibility(true,500)=pg_temp.capture_visibility(false,500)
 AND pg_temp.capture_visibility(false,500)#>>'{result,cites_withheld_photo}'='2000','same full sample');
ROLLBACK;

\ir ../rollbacks/20261213144600_labor_seed_visibility_down.sql
\ir ../rollbacks/20261213144600_labor_seed_visibility_down.sql
SELECT public.assert(md5(pg_get_functiondef('public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure))
 = '746e5793527482de6671bb2da860a405' AND NOT EXISTS (TABLE deployed EXCEPT TABLE seed_identity),
 'exact deployed definition and privileges after rollback');

-- Rehearse both drift guards without changing any production definition.
\set forward `sed -n '/^DO [$]patch[$]/,/^[$]patch[$];/p' supabase/migrations/20261213144600_labor_seed_visibility.sql`
\set backward `sed -n '/^DO [$]patch[$]/,/^[$]patch[$];/p' supabase/rollbacks/20261213144600_labor_seed_visibility_down.sql`
BEGIN;
ALTER FUNCTION public.vehicle_labor_appraisal_enqueue(integer) COST 101;
CREATE FUNCTION pg_temp.must_refuse(ddl text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE ddl;
  RAISE EXCEPTION 'seed accepted definition drift';
EXCEPTION WHEN raise_exception THEN
  IF NOT starts_with(SQLERRM,'Reconcile changed vehicle_labor_appraisal_enqueue') THEN RAISE; END IF;
END $$;
SELECT pg_temp.must_refuse(:'forward'),pg_temp.must_refuse(:'backward');
ROLLBACK;
\echo labor_seed_visibility: ok
