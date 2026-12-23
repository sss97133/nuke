-- The base fixture enforces an empty disposable Postgres 17 database.
\set ON_ERROR_STOP on
\ir test_bj_short_serial_evidence.sql
CREATE TEMP TABLE saved_receipt AS
SELECT previous_scan_receipt AS doc FROM public.retained_listing_property_replay;
-- Two aligned work keys without qualifying source evidence. Neither a
-- matching timestamp nor a previous retry can admit an unverified report.
CREATE TEMP VIEW aligned AS SELECT a.s,a.car,a.due,'ece619f7-c49a-44f7-999f-a41acf5d4dc3'::uuid p
 FROM (VALUES
  ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'4ff978ed-7df1-4bd5-85f7-bd163c8a46d9'::uuid,timestamptz '2026-11-13 13:52:46.237621+00'),
  ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'6dffafb8-ba10-4a52-920d-463ef41f1d3f'::uuid,timestamptz '2026-11-13 13:46:57.280128+00')) a(s,car,due);
INSERT INTO public.retained_listing_property_work(source_observation_id,property_id,vehicle_id,last_error,status,attempts,next_attempt_at)
SELECT s,p,car,'canonical_request_failed','failed',3,due FROM aligned;
\ir ../migrations/20261223062312_bj_aligned_intake.sql
UPDATE public.retained_listing_property_replay
 SET previous_scan_receipt=previous_scan_receipt||jsonb_build_object('bj_short_retry_20261223',
   jsonb_build_object('requeued',19,'work',(SELECT jsonb_agg(jsonb_build_object('s',md5(i::text)::uuid)) FROM generate_series(1,19) i)));
\ir ../migrations/20261223062312_bj_aligned_intake.sql
DO $$ BEGIN
 ASSERT NOT EXISTS (SELECT FROM public.retained_listing_property_work WHERE status='pending');
 ASSERT NOT EXISTS (SELECT FROM public.retained_listing_property_replay WHERE previous_scan_receipt?'bj_aligned_retry_20261223');
END $$;

-- Simulate two handoffs followed by one completion. Undo must leave
-- completed evidence, the newer vehicle key and the prior receipt intact.
UPDATE public.retained_listing_property_replay
 SET previous_scan_receipt=previous_scan_receipt||jsonb_build_object('bj_aligned_retry_20261223',jsonb_build_object(
   'requeued',2,'work',(SELECT jsonb_agg(to_jsonb(k)) FROM (
     SELECT a.*,'year' AS field,3 AS prior_attempts,'canonical_request_failed' AS prior_error FROM aligned a)k)));
UPDATE public.retained_listing_property_work w SET status='pending',attempts=2
 FROM aligned a WHERE w.source_observation_id=a.s AND w.property_id=a.p;
UPDATE public.retained_listing_property_work w
   SET status='done',attempts=3,completed_at=now(),observation_id=gen_random_uuid()
 WHERE w.source_observation_id='9aba6db7-5093-4adf-8bab-0107adef9571' AND status='pending';
\ir ../rollbacks/20261223062312_bj_aligned_intake_down.sql
\ir ../rollbacks/20261223062312_bj_aligned_intake_down.sql
\ir ../migrations/20261223062312_bj_aligned_intake.sql
DO $$ BEGIN
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work w JOIN aligned a ON a.s=w.source_observation_id AND a.p=w.property_id
    WHERE w.status='failed' AND w.vehicle_id=a.car AND w.attempts=3 AND w.next_attempt_at=a.due)=1;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work w JOIN aligned a ON a.s=w.source_observation_id AND a.p=w.property_id
    WHERE w.status='done' AND w.vehicle_id=a.car AND w.completed_at IS NOT NULL AND w.observation_id IS NOT NULL)=1;
 ASSERT (SELECT previous_scan_receipt#>>'{bj_aligned_retry_20261223,untouched_restored}'='1'
    AND previous_scan_receipt#>>'{bj_short_retry_20261223,requeued}'='19'
    AND previous_scan_receipt @> doc FROM public.retained_listing_property_replay CROSS JOIN saved_receipt);
END $$;
