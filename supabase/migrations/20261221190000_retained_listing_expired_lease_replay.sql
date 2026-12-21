-- An expired lease says nothing about the evidence. Give the historical
-- exhausted cohort one more attempt through the deployed claim/admit/finish
-- path. Preserve the old error and due time, never write an observation here.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT FROM cron.job j JOIN public.job_registry g USING (jobname)
      WHERE j.jobname='project-retained-listing-properties' AND j.active AND g.status='active'
        AND j.schedule='1-59/5 * * * *' AND md5(j.command)='b7ee67fe2ea933dcd1e63485018d027e') THEN
    RAISE EXCEPTION 'Retained listing worker paused or changed';
  END IF;
END
$guard$;

-- Freeze the original key set once. An existing receipt makes replay a no-op,
-- even if a later attempt has expired. Keep the failed window closed at both ends.
CREATE TEMP TABLE expired_listing_keys ON COMMIT DROP AS
SELECT w.source_observation_id,w.property_id,w.vehicle_id,w.next_attempt_at
FROM public.retained_listing_property_work w
WHERE w.status='failed' AND w.last_error='lease_expired' AND w.attempts=3
  AND w.next_attempt_at BETWEEN timestamptz '2026-11-13 13:46:54.363025+00'
                            AND timestamptz '2026-12-16 08:07:23.833847+00'
  AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.observation_id IS NULL AND w.completed_at IS NULL
  AND NOT EXISTS (SELECT FROM public.retained_listing_property_replay
                  WHERE id AND previous_scan_receipt ? 'expired_lease_replay_20261221')
LIMIT 7552;

-- Give each page its own statement deadline. The receipt and all pages
-- still commit atomically. No permanent function or table is installed.
CREATE TEMP TABLE lease_replay_pages (n integer) ON COMMIT DROP;
CREATE FUNCTION pg_temp.retry_listing_page(page integer) RETURNS void
LANGUAGE plpgsql AS $page$
DECLARE n integer;
BEGIN
  IF (SELECT count(*) FROM expired_listing_keys)>7551 THEN
    RAISE EXCEPTION 'Lease cohort grew beyond the inspected window';
  END IF;
  IF NOT EXISTS (SELECT FROM expired_listing_keys OFFSET page*1000) THEN RETURN; END IF;
  -- Work is keyed by (source observation, property). Recheck vehicle custody
  -- and visibility at retry time. Admission still decides each field.
  WITH batch AS MATERIALIZED (
      SELECT * FROM expired_listing_keys ORDER BY source_observation_id,property_id
      LIMIT 1000 OFFSET page*1000
    ), eligible AS MATERIALIZED (
      SELECT b.* FROM batch b
      JOIN public.vehicle_observations o ON o.id=b.source_observation_id AND o.vehicle_id=b.vehicle_id
      JOIN public.vehicles v ON v.id=b.vehicle_id
      JOIN public.observation_properties p ON p.id=b.property_id
      WHERE o.is_superseded IS FALSE AND o.kind IN ('listing','sale_result') AND o.property_id IS NULL
        AND o.subject_type='vehicle' AND o.subject_id IS NULL
        AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND p.namespace='core' AND p.deprecated_at IS NULL AND p.ratified_at IS NOT NULL
    )
    UPDATE public.retained_listing_property_work w
       SET status='pending', attempts=2
      FROM eligible e
     WHERE w.source_observation_id=e.source_observation_id AND w.property_id=e.property_id
       AND w.vehicle_id=e.vehicle_id AND w.next_attempt_at=e.next_attempt_at
       AND w.status='failed' AND w.last_error='lease_expired' AND w.attempts=3
       AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.observation_id IS NULL AND w.completed_at IS NULL;
    GET DIAGNOSTICS n = ROW_COUNT;
    INSERT INTO lease_replay_pages VALUES(n);
    -- pg_stat_activity can retain a previous page's snapshot until commit.
    PERFORM pg_stat_clear_snapshot();
    IF EXISTS (SELECT FROM pg_stat_activity WHERE wait_event_type='Lock') THEN
      RAISE EXCEPTION 'Lock wait during lease recovery';
    END IF;
    PERFORM pg_sleep(0.1);
END
$page$;

SELECT pg_temp.retry_listing_page(0);
SELECT pg_temp.retry_listing_page(1);
SELECT pg_temp.retry_listing_page(2);
SELECT pg_temp.retry_listing_page(3);
SELECT pg_temp.retry_listing_page(4);
SELECT pg_temp.retry_listing_page(5);
SELECT pg_temp.retry_listing_page(6);
SELECT pg_temp.retry_listing_page(7);

DROP FUNCTION pg_temp.retry_listing_page(integer);

DO $replay$
DECLARE
  total integer := (SELECT sum(n) FROM lease_replay_pages);
  cohort integer := (SELECT count(*) FROM expired_listing_keys);
BEGIN
  IF cohort=0 THEN RETURN; END IF;
  UPDATE public.retained_listing_property_replay
  SET previous_scan_receipt=coalesce(previous_scan_receipt,'{}'::jsonb) ||
    jsonb_build_object('expired_lease_replay_20261221',jsonb_build_object(
      'at',clock_timestamp(),'cohort',cohort,'requeued',total,'excluded',cohort-total,
      'prior_error','lease_expired','prior_attempts',3,'retry_attempts',1))
  WHERE id AND projection_version='retained_description_year_v1'
    AND NOT coalesce(previous_scan_receipt ? 'expired_lease_replay_20261221',false);
  IF NOT FOUND THEN RAISE EXCEPTION 'Replay owner unavailable or already claimed'; END IF;
  PERFORM pg_stat_clear_snapshot();
  IF EXISTS (SELECT FROM pg_stat_activity WHERE wait_event_type='Lock') THEN
    RAISE EXCEPTION 'Lock wait while recording lease recovery';
  END IF;
END
$replay$;
COMMIT;
