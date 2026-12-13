-- Disposable PG17 only. Reuse the fold contract and compare the entire seed
-- against its prior definition in the same transaction, including both caps.
\set ON_ERROR_STOP on
\ir test_vehicle_labor_appraisal_fold.sql

CREATE TEMP VIEW seed_identity AS
 SELECT oid, proowner, proacl, proconfig, prosecdef, provolatile,
        public.vehicle_labor_appraisal_logic_key() AS logic_key
   FROM pg_proc WHERE oid = 'public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure;
CREATE TEMP TABLE seed_before AS TABLE seed_identity;
DO $$
BEGIN
  EXECUTE replace(pg_get_functiondef('public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure),
                  'FUNCTION public.vehicle_labor_appraisal_enqueue(', 'FUNCTION pg_temp.prior_enqueue(');
END $$;
\ir ../migrations/20261213132147_labor_seed_scope.sql
\ir ../migrations/20261213132147_labor_seed_scope.sql
SELECT public.assert(NOT EXISTS (TABLE seed_before EXCEPT TABLE seed_identity),
                     'same identity, grants, security and labor key on replay');

BEGIN;
SET LOCAL client_min_messages = warning;
SET LOCAL request.jwt.claims = '{"role":"service_role"}';
SET LOCAL request.jwt.claim.role = 'service_role';

-- Ordered ids make the exact winners under either independent limit visible.
CREATE FUNCTION pg_temp.car(n int) RETURNS uuid IMMUTABLE LANGUAGE sql AS
$$ SELECT lpad(to_hex(n), 32, '0')::uuid $$;
INSERT INTO public.vehicles (id, is_public, deleted_at)
SELECT pg_temp.car(n), CASE n WHEN 8 THEN false WHEN 9 THEN NULL ELSE true END,
       CASE WHEN n = 10 THEN now() END FROM generate_series(1,1040) n;

-- Receipt only, link only, request only, paint only, duplicate sources,
-- retired link, superseded paint, wrong property, absent identity.
INSERT INTO public.receipts (vehicle_id) VALUES (pg_temp.car(1)), (pg_temp.car(5)), (pg_temp.car(2000)), (NULL);
INSERT INTO public.receipt_vehicle_links (vehicle_id, retired_at)
VALUES (pg_temp.car(2), NULL), (pg_temp.car(5), NULL), (pg_temp.car(6), now()), (NULL, NULL);
INSERT INTO public.evidence_judgment_requests (vehicle_id)
SELECT pg_temp.car(n) FROM generate_series(3,1040) n WHERE n NOT IN (4,6,7,11,12);
-- Synthetic inherited rows keep the original observation fixture untouched.
CREATE TABLE seed_paint AS
 SELECT gen_random_uuid() id, pg_temp.car(n) vehicle_id, op.id property_id,
        NULL::jsonb structured_data, n = 7 is_superseded
 FROM (VALUES (4), (4), (5), (7), (11), (NULL)) x(n)
 JOIN public.observation_properties op
   ON op.property_key = CASE WHEN n = 11 THEN 'image_visible_assembly_state' ELSE 'image_visible_paint_stage' END;
ALTER TABLE seed_paint ADD PRIMARY KEY (id);
ALTER TABLE seed_paint INHERIT public.vehicle_observations;

-- Hold the older fixture's cars current. Keep this cohort below 2,000 reads
-- so every citation is sampled by both runs, regardless of random order.
DELETE FROM public.vehicle_labor_appraisal_state;
INSERT INTO public.vehicle_labor_appraisal_state (vehicle_id, folded_key, folded_at, evidence_changed_at, error, read)
SELECT v.id, CASE n WHEN 2 THEN 'old' WHEN 3 THEN NULL ELSE k END,
       CASE WHEN n IS DISTINCT FROM 14 THEN now() END,
       CASE WHEN n IN (4,14) THEN now() + interval '1 second' WHEN n = 15 THEN now() END,
       CASE WHEN n = 5 THEN 'failed' END,
       CASE n
         WHEN 13 THEN NULL
         WHEN 16 THEN '{"source":{"image_id":"bad-id"}}'::jsonb
         WHEN 17 THEN '{"image_id":"ffffffff-ffff-ffff-ffff-ffffffffffff"}'::jsonb
         WHEN 18 THEN '{"image_id":"a3000000-0000-0000-0000-000000000001"}'::jsonb
         WHEN 19 THEN '{"image_id":null}'::jsonb
         ELSE '{}'::jsonb
       END
 FROM public.vehicles v
 LEFT JOIN generate_series(1,1040) n ON v.id = pg_temp.car(n)
 CROSS JOIN (SELECT public.vehicle_labor_appraisal_logic_key() k) key_now
 WHERE n IS DISTINCT FROM 1;
-- A custody photo of the fixture's third car has no uploader. Under a
-- positive-match privacy rule a missing viewer cannot supply that identity.
INSERT INTO public.photo_extracted_fields (image_id, field_name, value)
VALUES ('a3000000-0000-0000-0000-000000000001', 'plate', 'FIXTURE');
-- The reading trigger stamps the car stale. Model a fold *after* that stamp
-- so only a withheld image (or a rekey) can bring this otherwise fresh car back.
UPDATE public.vehicle_labor_appraisal_state
   SET folded_at = clock_timestamp(), read = '{"image_id":"a3000000-0000-0000-0000-000000000001"}'
 WHERE vehicle_id = '10000000-0000-0000-0000-000000000003';
TRUNCATE public.model_fold_work, public.model_fold_signal;
INSERT INTO public.model_fold_work (vehicle_id, state, priority, reasons, first_dirty_at, dirty_at, next_attempt_at, attempts)
SELECT pg_temp.car(n), CASE n WHEN 3 THEN 'leased' WHEN 4 THEN 'done' WHEN 5 THEN 'dead' ELSE 'pending' END,
       CASE WHEN n = 13 THEN 4 ELSE 9 END, '{sweep,sweep}', now() - interval '1 day',
       now() - interval '1 hour', now() + interval '1 hour', 2
 FROM generate_series(1,1040) n WHERE n IN (1,2,3,4,5,13) OR n BETWEEN 20 AND 529;
INSERT INTO public.model_fold_signal (vehicle_id, reason, priority) VALUES (pg_temp.car(5), 'other', 8);

-- Roll back each invocation after taking a snapshot. Ignore only the generated
-- signal sequence number, which nextval deliberately does not roll back.
CREATE FUNCTION pg_temp.capture_seed(prior boolean, cap int) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE result jsonb; snapshot jsonb;
BEGIN
  BEGIN
    result := CASE WHEN prior THEN pg_temp.prior_enqueue(cap) ELSE public.vehicle_labor_appraisal_enqueue(cap) END;
    SELECT jsonb_build_object(
      'result', result,
      'need', (SELECT jsonb_agg(vehicle_id ORDER BY vehicle_id) FROM _labor_need),
      'withheld', (SELECT jsonb_agg(vehicle_id ORDER BY vehicle_id) FROM _labor_withheld),
      'work', (SELECT jsonb_agg(w ORDER BY vehicle_id) FROM public.model_fold_work w),
      'signals', (SELECT jsonb_agg(to_jsonb(g) - 'id' ORDER BY vehicle_id, reason) FROM public.model_fold_signal g))
    INTO snapshot;
    PERFORM public.assert(current_setting('request.jwt.claims') = '{"role":"service_role"}'
                          AND current_setting('request.jwt.claim.role') = 'service_role', 'caller claims restored');
    RAISE SQLSTATE 'Z0001';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN NULL;
  END;
  RETURN snapshot;
END $$;

DO $$
DECLARE cap int; rekey boolean; a jsonb; b jsonb; r jsonb; n int;
  custody uuid := '10000000-0000-0000-0000-000000000003';
  hidden boolean;
BEGIN
  -- Follow the installed helper, including when its definition changes the key.
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  PERFORM set_config('request.jwt.claim.role', 'anon', true);
  SELECT NOT public.vehicle_image_gallery_eligible(i) INTO STRICT hidden
    FROM public.vehicle_images i WHERE i.id = 'a3000000-0000-0000-0000-000000000001'
      AND i.user_id IS NULL AND i.vehicle_id = custody AND auth.uid() IS NULL;
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  PERFORM set_config('request.jwt.claim.role', 'service_role', true);
  FOREACH rekey IN ARRAY ARRAY[false, true] LOOP
    IF rekey THEN
      UPDATE public.vehicle_labor_appraisal_state SET folded_key = 'previous key';
    END IF;
    FOREACH cap IN ARRAY ARRAY[-1,0,1,500,700,NULL] LOOP
      a := pg_temp.capture_seed(true, cap);
      b := pg_temp.capture_seed(false, cap);
      PERFORM public.assert(a = b, format('seed differs for rekey=%s cap=%s', rekey, cap));
      r := b -> 'result';
      n := greatest(0, least(coalesce(cap, 500), 500));
      PERFORM public.assert((b->'withheld' ? custody::text) = hidden
        AND (b->'need' ? custody::text) = (hidden OR rekey), 'null identities follow the anonymous gallery rule');
      IF rekey THEN
        PERFORM public.assert((r->>'raised')::int = n AND (r->>'queued')::int = n, 'independent caps, including NULL');
      ELSE
        PERFORM public.assert((r->>'raised')::int = least(2,n), 'only pending rows above priority 4');
        PERFORM public.assert((SELECT array_agg(id ORDER BY id) FROM jsonb_array_elements_text(b->'need') t(id)
            WHERE id::uuid <= pg_temp.car(1040)) =
            ARRAY(SELECT pg_temp.car(i)::text FROM unnest(ARRAY[1,2,3,4,5,13,14,16,17,18]) i),
            'all sources, duplicates, unknowns, moved and missing images, error and clock boundaries');
      END IF;
    END LOOP;
  END LOOP;
END $$;

DO $$
DECLARE t timestamptz := now();
BEGIN
  PERFORM public.vehicle_labor_appraisal_enqueue(1);
  PERFORM public.assert((SELECT priority = 4 AND reasons = '{labor_logic_key,sweep}' AND attempts = 2
      AND first_dirty_at = t - interval '1 day' AND dirty_at = t - interval '1 hour'
      AND next_attempt_at = t + interval '1 hour' FROM public.model_fold_work WHERE vehicle_id = pg_temp.car(1))
      AND (SELECT priority = 9 FROM public.model_fold_work WHERE vehicle_id = pg_temp.car(2)), 'first bump, clocks preserved');
  PERFORM public.assert((SELECT priority = 4 AND at = t - interval '300 seconds' AND vehicle_id = pg_temp.car(4)
      FROM public.model_fold_signal WHERE reason = 'labor_logic_key'), 'first signal and settle');
  PERFORM public.vehicle_labor_appraisal_enqueue(1);
  PERFORM public.assert((SELECT state = 'leased' AND priority = 9 FROM public.model_fold_work WHERE vehicle_id = pg_temp.car(3))
      AND (SELECT count(*) = 1 FROM public.model_fold_signal WHERE vehicle_id = pg_temp.car(5))
      AND (SELECT count(DISTINCT vehicle_id) = 3 FROM public.model_fold_signal), 'lease and existing signals survive retry');
END $$;
-- Fresh inputs yield no work, including after a large run in the same session.
INSERT INTO public.vehicle_labor_appraisal_state (vehicle_id) VALUES (pg_temp.car(1));
UPDATE public.vehicle_labor_appraisal_state SET folded_key = public.vehicle_labor_appraisal_logic_key(),
       read = '{}', error = NULL, folded_at = now(), evidence_changed_at = NULL;
DO $$
DECLARE a jsonb := pg_temp.capture_seed(true, 500); b jsonb := pg_temp.capture_seed(false, 500);
BEGIN
  PERFORM public.assert(a = b AND b->'need' = 'null'::jsonb AND b->'withheld' = 'null'::jsonb, 'all fresh');
END $$;

-- More than 2,000 stored reads. Every sampled read has a missing citation.
-- Extra out-of-scope cars must count as withheld but never receive a signal.
INSERT INTO public.vehicles (id) SELECT pg_temp.car(n) FROM generate_series(3000,4100) n;
INSERT INTO public.vehicle_labor_appraisal_state (vehicle_id)
SELECT pg_temp.car(n) FROM generate_series(3000,4100) n;
UPDATE public.vehicle_labor_appraisal_state SET read = '{"image_id":"missing"}';
DO $$
DECLARE a jsonb; b jsonb;
BEGIN
  PERFORM setseed(0.25);
  a := pg_temp.capture_seed(true, 500);
  PERFORM setseed(0.25);
  b := pg_temp.capture_seed(false, 500);
  PERFORM public.assert(a = b AND jsonb_array_length(b->'withheld') = 2000
    AND b#>>'{result,cites_withheld_photo}' = '2000'
    AND NOT EXISTS (SELECT FROM jsonb_array_elements_text(b->'need') s(id)
                    WHERE id::uuid BETWEEN pg_temp.car(3000) AND pg_temp.car(4100)),
    'same random sample, count and scope');
END $$;
ROLLBACK;
\echo labor_seed_scope: ok
