\set ON_ERROR_STOP on
\ir helpers/bat_sale_intake_fixture.sql
\ir ../migrations/20261008001520_automate_bat_archived_sale_intake.sql
CREATE TABLE public.job_registry(jobname text PRIMARY KEY, status text);
INSERT INTO public.job_registry VALUES ('qualify-bat-archived-sales','active');
ALTER TABLE public.derivation_queue ADD COLUMN product_generation int DEFAULT 0,
  ADD COLUMN product_result jsonb, ADD COLUMN queue_budget_reserved_at timestamptz;
SELECT fixture_capture(n) FROM generate_series(1,4) n;
SELECT fixture_assert((SELECT count(*)=4 FROM claim_bat_sale_snapshots('baseline',4)),'fixture queue established');
-- Use the deterministic fixture locators, with only the three inspected work keys.
UPDATE public.derivation_queue SET id=CASE source_snapshot_id
  WHEN md5('fixture-capture-1')::uuid THEN '139a0427-9f9d-47af-bbbc-a85d480639c2'::uuid
  WHEN md5('fixture-capture-2')::uuid THEN '13ac190f-7157-4688-bbea-67a003349ccd'::uuid
  WHEN md5('fixture-capture-3')::uuid THEN '13add19b-b7ce-4854-9e76-e47777cef04c'::uuid
  ELSE id END,
  attempts=3,status='failed',error_message='lease_expired',locked_at=NULL,locked_by=NULL,
  completed_at='2026-10-14 12:00+00',next_attempt_at='2026-10-15 19:21:56.277656+00';
UPDATE public.vehicles SET is_public=false WHERE id=md5('fixture-vehicle-2')::uuid;
UPDATE public.derivation_queue SET error_message='intake_request_failed'
 WHERE source_snapshot_id=md5('fixture-capture-3')::uuid;
\ir ../migrations/20261221200000_bat_capture_expired_lease_replay.sql
\ir ../migrations/20261221200000_bat_capture_expired_lease_replay.sql
SELECT fixture_assert((SELECT count(*)=1 AND bool_and(attempts=2 AND
 source_snapshot_id=md5('fixture-capture-1')::uuid AND error_message='lease_expired' AND
 completed_at='2026-10-14 12:00+00') FROM derivation_queue WHERE status='pending'),
 'retry only the one public eligible snapshot, preserving the previous error and clock');
SELECT fixture_assert((SELECT count(*)=3 AND bool_and(attempts=3) FROM derivation_queue WHERE status='failed'),
 'a private parent, different error and unrelated expired capture stay untouched');
SELECT fixture_assert((SELECT count(*)=1 FROM claim_bat_sale_snapshots('replay',4)),'normal worker reclaims one');
SELECT fixture_assert(finish_bat_sale_snapshot('139a0427-9f9d-47af-bbbc-a85d480639c2',
  'replay','retry',NULL,'intake_request_failed'),'normal failure acknowledged');
\ir ../migrations/20261221200000_bat_capture_expired_lease_replay.sql
SELECT fixture_assert((SELECT status='failed' AND attempts=3 AND error_message='intake_request_failed'
 FROM derivation_queue WHERE id='139a0427-9f9d-47af-bbbc-a85d480639c2'),'a fresh failure gets no second retry');
SELECT fixture_assert(NOT EXISTS(SELECT FROM vehicle_observations),'no testimony from operational replay');
