-- Three historical deterministic BaT capture checks exhausted on lease
-- expiry. Restore one attempt, preserving the last refusal clock and the
-- previous error until the existing qualification handler answers.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $replay$
DECLARE
  retried integer;
BEGIN
  IF NOT EXISTS (SELECT FROM cron.job j JOIN public.job_registry r USING (jobname)
      WHERE j.jobname='qualify-bat-archived-sales' AND j.active AND r.status='active') THEN
    RAISE EXCEPTION 'Archived sale worker paused or missing';
  END IF;

  UPDATE public.derivation_queue q
     SET status='pending', attempts=2
    FROM public.listing_page_snapshots s JOIN public.vehicles v
      ON s.metadata->>'vehicle_id'=v.id::text
   WHERE q.id IN ('139a0427-9f9d-47af-bbbc-a85d480639c2',
                  '13ac190f-7157-4688-bbea-67a003349ccd',
                  '13add19b-b7ce-4854-9e76-e47777cef04c')
     AND q.next_attempt_at=timestamptz '2026-10-15 19:21:56.277656+00'
     AND q.status='failed' AND q.error_message='lease_expired'
     AND q.attempts=3 AND q.max_attempts=3 AND q.locked_by IS NULL AND q.locked_at IS NULL
     AND q.evidence_type='listing_page_snapshot' AND q.extractor_slug='bat-archived-sale-v1'
     AND q.user_id IS NULL AND q.requested_by='trigger'
     AND q.credential_source='deterministic' AND q.cost_cents=0
     AND q.observation_ids IS NULL AND q.source_sale_observation_id IS NULL
     AND q.product_result IS NULL AND q.product_generation=0 AND q.queue_budget_reserved_at IS NULL
     AND s.id=q.evidence_id AND s.id=q.source_snapshot_id AND v.id=q.source_vehicle_id
     AND s.platform='bat' AND s.success IS TRUE AND s.http_status=200
     AND s.html_sha256 ~ '^[0-9a-fA-F]{64}$' AND s.metadata->>'vehicle_matched'='true'
     AND s.metadata->>'parsed_at' IS NOT NULL
     AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item';
  GET DIAGNOSTICS retried=ROW_COUNT;
  PERFORM pg_stat_clear_snapshot();
  IF EXISTS(SELECT FROM pg_stat_activity WHERE wait_event_type='Lock') THEN
    RAISE EXCEPTION 'Lock wait during capture lease recovery';
  END IF;
  RAISE NOTICE 'Restored one attempt for % eligible archived sale captures',retried;
END
$replay$;
COMMIT;
