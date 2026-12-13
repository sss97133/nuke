-- Shared only by the two disposable PG17 seed contracts, inside BEGIN/ROLLBACK.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('pg_temp.seed_before') IS NULL
     OR current_setting('server_version_num')::int / 10000 <> 17 THEN
    RAISE EXCEPTION 'Requires the disposable labor seed fixture';
  END IF;
END $$;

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
