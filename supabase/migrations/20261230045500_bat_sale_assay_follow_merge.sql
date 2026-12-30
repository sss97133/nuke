-- qualify-bat-archived-sales assay: a qualified sale receipt follows its vehicle's merge.
--
-- The custody check required the vehicle that held the snapshot at capture time to still be
-- public and unmerged. When a later merge relinks the sale observation to the survivor
-- (vehicle_observations.vehicle_id = vehicles.merged_into_vehicle_id), the custody is intact,
-- but the check still read it as stale. Reading on 2026-12-30 04:28 UTC: stale_qualified = 2, both
-- in that state (queue rows 6f5ccc13-..., e05ed0ce-...).
--
-- The rule is now evaluated on the vehicle the observation is on:
--   unmerged source   -> the observation must be on the source vehicle (125,243 of 125,243 are, 2026-12-30)
--   merged source     -> the observation must be on the source's merged_into_vehicle_id
--   either way        -> that holder must be public, not deleted, not merged and not a non-vehicle item
-- Snapshot custody is unchanged: the snapshot's own vehicle_id is still compared to the queue's
-- capture-time source_vehicle_id, and the hash and parse-time receipts must still match.
--
-- Population measured over all 127,622 done rows on 2026-12-30: of 2,379 with a merged source,
-- 1,663 pass (relinked to a public survivor) and 716 remain stale (sale left on the merged
-- record, merged with no survivor, or a non-public survivor). Those stay faults, and the
-- assertions below confirm that against live rows.
--
-- The definition carries forward the live function body (Wave 81A index-only counts), which was
-- applied without a migration; only the per-row custody predicate moves into the helper.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.bat_sale_receipt_custody_stale(
  p_snapshot_id uuid, p_source_vehicle_id uuid, p_observation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT o.id IS NULL OR o.is_superseded IS DISTINCT FROM false
    OR o.vehicle_id IS DISTINCT FROM CASE WHEN v.status IS NOT DISTINCT FROM 'merged'
                                         THEN v.merged_into_vehicle_id ELSE p_source_vehicle_id END
    OR h.is_public IS DISTINCT FROM true OR h.deleted_at IS NOT NULL
    OR h.listing_kind IS NOT DISTINCT FROM 'non_vehicle_item' OR h.status IS NOT DISTINCT FROM 'merged'
    OR s.platform IS DISTINCT FROM 'bat' OR s.success IS DISTINCT FROM true
    OR s.http_status IS DISTINCT FROM 200 OR s.metadata->>'vehicle_matched' IS DISTINCT FROM 'true'
    OR lower(s.metadata->>'vehicle_id') IS DISTINCT FROM p_source_vehicle_id::text
    OR lower(s.html_sha256) IS DISTINCT FROM o.structured_data#>>'{source_sale_receipt,source_sha256}'
    OR s.metadata->>'parsed_at' IS DISTINCT FROM o.structured_data#>>'{source_sale_receipt,original_parsed_at}'
  FROM (SELECT 1) one
  LEFT JOIN public.listing_page_snapshots s ON s.id = p_snapshot_id
  LEFT JOIN public.vehicles v ON v.id = p_source_vehicle_id
  LEFT JOIN public.vehicle_observations o ON o.id = p_observation_id
  LEFT JOIN public.vehicles h ON h.id = o.vehicle_id
$function$;

COMMENT ON FUNCTION public.bat_sale_receipt_custody_stale(uuid, uuid, uuid) IS
  'True when a qualified BaT archived-sale receipt has lost custody: observation missing, superseded or not on the source vehicle (or its merge survivor); holder not public; or snapshot hash/parse/vehicle receipt mismatch. Used by assay_bat_sale_intake.';

REVOKE ALL ON FUNCTION public.bat_sale_receipt_custody_stale(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bat_sale_receipt_custody_stale(uuid, uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.assay_bat_sale_intake()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '5s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE reading jsonb;
BEGIN
 -- Wave 81A: Split count(DISTINCT source_sale_observation_id) out of work so status counts
 -- use Index Only Scan on idx_derivation_queue_bat_archived_sale_cov (25 MB) and distinct
 -- observation_id uses Index Only Scan on idx_derivation_queue_bat_archived_sale_done_obs (3.9 MB),
 -- avoiding 178k random heap fetches on derivation_queue_bat_sale_result (-67% buffers, -62% reads).
 WITH work_counts AS MATERIALIZED (
  SELECT count(*) FILTER(WHERE status='pending') pending,count(*) FILTER(WHERE status='claimed') claimed,
   count(*) FILTER(WHERE status='done') qualified,count(*) FILTER(WHERE status='skipped') refused,
   count(*) FILTER(WHERE status='failed') failed,
   count(*) FILTER(WHERE status='skipped' AND next_attempt_at<=now()) refusal_rechecks_due
  FROM public.derivation_queue
  WHERE evidence_type='listing_page_snapshot' AND extractor_slug='bat-archived-sale-v1'
 ), work AS MATERIALIZED (
  SELECT wc.*,
   (SELECT count(DISTINCT source_sale_observation_id)
    FROM public.derivation_queue
    WHERE evidence_type='listing_page_snapshot' AND extractor_slug='bat-archived-sale-v1' AND status='done') canonical_observations
  FROM work_counts wc
 ), oldest AS MATERIALIZED (
  SELECT id,completed_at,source_snapshot_id,source_vehicle_id,source_sale_observation_id
  FROM public.derivation_queue
  WHERE evidence_type='listing_page_snapshot' AND extractor_slug='bat-archived-sale-v1' AND status='done'
  ORDER BY completed_at,id LIMIT 100
 ), newest AS MATERIALIZED (
  SELECT id,completed_at,source_snapshot_id,source_vehicle_id,source_sale_observation_id
  FROM public.derivation_queue
  WHERE evidence_type='listing_page_snapshot' AND extractor_slug='bat-archived-sale-v1' AND status='done'
  ORDER BY completed_at DESC,id DESC LIMIT 100
 ), sampled AS MATERIALIZED (SELECT * FROM oldest UNION SELECT * FROM newest),
 custody AS (
  SELECT count(*) qualified_receipts_sampled,
   (SELECT qualified FROM work) qualified_receipts_total,
   (SELECT qualified FROM work)>count(*) qualified_receipts_capped,
   -- A receipt follows its vehicle's merge: custody is read on the vehicle the observation is on.
   count(*) FILTER(WHERE public.bat_sale_receipt_custody_stale(
     q.source_snapshot_id,q.source_vehicle_id,q.source_sale_observation_id)) stale_qualified
  FROM sampled q
 ), deferred_work AS (SELECT count(*) deferred FROM public.bat_sale_capture_deferrals),
 state AS (SELECT * FROM public.bat_sale_replay_state WHERE id)
 SELECT jsonb_build_object('status',CASE WHEN work.failed+custody.stale_qualified>0 THEN 'failed'
  WHEN (state.scan_completed_at IS NULL OR work.pending+work.claimed+work.refusal_rechecks_due+d.deferred>0)
   AND greatest(state.last_seed_at,state.last_finished_at,state.started_at)<statement_timestamp()-interval '15 minutes' THEN 'failed'
  WHEN state.scan_completed_at IS NULL OR work.pending+work.claimed+work.refusal_rechecks_due+d.deferred>0
   OR custody.qualified_receipts_capped THEN 'partial' ELSE 'passed' END,
  'scope','currently_supported_protected_bat_v1_capture_admission_not_native_promotion',
  'custody_scope','bounded_oldest_and_newest_completed_capture_sample','qualified_sample_limit',200,
  'custody_rule','receipt_follows_vehicle_merge_v1',
  'full_qualified_custody_verified',NOT custody.qualified_receipts_capped AND custody.stale_qualified=0,
  'as_of_at',statement_timestamp(),'state',to_jsonb(state)-'snapshot_cursor',
  'counts',to_jsonb(work)||to_jsonb(custody)||to_jsonb(d),'model_calls',0,
  'refusal_policy','explicit_unknowns_rechecked_daily_no_native_correction')
 INTO reading FROM state,work,custody,deferred_work d;
 IF reading IS NULL THEN RAISE EXCEPTION 'Sale intake singleton unavailable';END IF;
 RETURN reading;
EXCEPTION WHEN query_canceled THEN
 RETURN jsonb_build_object('status','unavailable','reason','bat_sale_assay_read_failed','sqlstate',SQLSTATE,
  'as_of_at',statement_timestamp(),'qualified_sample_limit',200,'full_qualified_custody_verified',false);
WHEN OTHERS THEN
 RETURN jsonb_build_object('status','unavailable','reason','bat_sale_assay_read_failed','sqlstate',SQLSTATE,
  'as_of_at',statement_timestamp(),'qualified_sample_limit',200,'full_qualified_custody_verified',false);
END;
$function$;

-- The check still fails on the real fault, proven on live rows. Each probe is a bounded PK walk.
DO $assert$
DECLARE r record;
BEGIN
  -- 1. The sale was relinked to a public survivor: custody holds.
  SELECT q.* INTO r FROM public.derivation_queue q
    JOIN public.vehicles v ON v.id = q.source_vehicle_id AND v.status = 'merged'
    JOIN public.vehicle_observations o ON o.id = q.source_sale_observation_id AND o.vehicle_id = v.merged_into_vehicle_id
    JOIN public.vehicles h ON h.id = o.vehicle_id AND h.is_public AND h.deleted_at IS NULL AND h.status IS DISTINCT FROM 'merged'
   WHERE q.id IN ('6f5ccc13-e5b9-4c9a-b82d-d7d5ab83a31f','e05ed0ce-bf62-47f1-b900-561e48337310')
     AND q.status = 'done' LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'relinked-sale probe row is gone; re-pick it from the live population'; END IF;
  IF public.bat_sale_receipt_custody_stale(r.source_snapshot_id, r.source_vehicle_id, r.source_sale_observation_id) THEN
    RAISE EXCEPTION 'a sale relinked to its public merge survivor still reads stale (queue row %)', r.id;
  END IF;
  -- 2. The vehicle merged but its sale stayed on the merged record: still a fault.
  SELECT q.* INTO r FROM public.vehicles v
    JOIN public.derivation_queue q ON q.source_vehicle_id = v.id AND q.evidence_type = 'listing_page_snapshot'
     AND q.extractor_slug = 'bat-archived-sale-v1' AND q.status = 'done'
    JOIN public.vehicle_observations o ON o.id = q.source_sale_observation_id AND o.vehicle_id = v.id
   WHERE v.id IN ('415053a9-b5fb-40f0-8be6-0b17a5dca554','2bbf12ca-a017-4a19-819a-1ee5deba6d61') AND v.status = 'merged'
   LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'stranded-sale probe row is gone; re-pick it from the live population'; END IF;
  IF NOT public.bat_sale_receipt_custody_stale(r.source_snapshot_id, r.source_vehicle_id, r.source_sale_observation_id) THEN
    RAISE EXCEPTION 'a sale left on a merged vehicle no longer reads stale (queue row %)', r.id;
  END IF;
  -- 3. Synthetic faults on a passing receipt: wrong snapshot vehicle, observation missing.
  SELECT q.* INTO r FROM public.derivation_queue q
   WHERE q.evidence_type = 'listing_page_snapshot' AND q.extractor_slug = 'bat-archived-sale-v1' AND q.status = 'done'
   ORDER BY q.completed_at DESC, q.id DESC LIMIT 1;
  IF NOT public.bat_sale_receipt_custody_stale(r.source_snapshot_id, gen_random_uuid(), r.source_sale_observation_id) THEN
    RAISE EXCEPTION 'a receipt whose source vehicle does not match its snapshot no longer reads stale';
  END IF;
  IF NOT public.bat_sale_receipt_custody_stale(r.source_snapshot_id, r.source_vehicle_id, gen_random_uuid()) THEN
    RAISE EXCEPTION 'a receipt with no sale observation no longer reads stale';
  END IF;
END
$assert$;

RESET statement_timeout;
RESET lock_timeout;
