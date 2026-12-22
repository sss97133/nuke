-- Reopen only this repair's untouched queue items, preserving the original retry evidence.
-- Both the resolver and the UPDATE trigger set updated_at to the transaction clock.
BEGIN;
SET LOCAL statement_timeout='6s';
SET LOCAL lock_timeout='1s';
SET LOCAL timezone='UTC';
DO $reopen$
DECLARE
  r record;
  previous public.import_queue%ROWTYPE;
BEGIN
  FOR r IN
    SELECT q.id,log->'before' prior,q.revision_detail
    FROM public.import_queue q
    CROSS JOIN LATERAL (VALUES(q.revision_detail->'cab_retained_resolution_v1')) a(log)
    CROSS JOIN LATERAL (VALUES(log->'receipt')) b(receipt)
    WHERE q.source_id='960d1c7f-f711-4f95-9eb5-8e57833f7e0a'
      AND q.created_at>='2026-12-21 19:00+00' AND q.created_at<'2026-12-22 01:00+00'
      AND q.extractor_version='carsandbids-targets:1' AND q.revision_source='extract-cars-and-bids-core'
      AND q.revision_detail#>>'{cab_control_miss_v1,recorded_at}'='2026-12-22T00:36:43.549434+00:00'
      AND q.locked_by IS NULL AND q.locked_at IS NULL AND q.next_action='wait'
      AND receipt->>'method'='cab_retained_resolution_v1' AND receipt->>'listing_url'=q.listing_url
      AND receipt->>'queue_id'=q.id::text AND receipt->>'vehicle_id'=q.vehicle_id::text
      AND receipt->>'snapshot_id'=q.snapshot_id::text AND receipt->'checked_at'=to_jsonb(q.updated_at)
      AND receipt->'missing'=to_jsonb(q.revision_missing) AND q.processed_at=q.updated_at
      AND log#>'{before,raw_data}'|| (receipt->'completeness')=q.raw_data
      AND ((q.status='complete' AND q.outcome='landed_whole' AND q.outcome_detail=receipt
            AND q.outcome_at=q.updated_at AND receipt->>'status'='verified')
        OR (q.status='revision' AND q.outcome IS NULL AND q.outcome_detail IS NULL AND q.outcome_at IS NULL
            AND receipt->>'status' IN ('moderated_comments','repeated_photo_positions','foreign_photo','thread_preview')))
    ORDER BY q.id FOR UPDATE OF q SKIP LOCKED
  LOOP
    previous:=jsonb_populate_record(NULL::public.import_queue,r.prior);
    UPDATE public.import_queue SET status='revision',outcome=NULL,outcome_at=NULL,outcome_detail=NULL,
      revision_missing=previous.revision_missing,revision_reason=previous.revision_reason,next_action=previous.next_action,
      error_message=previous.error_message,processed_at=previous.processed_at,raw_data=previous.raw_data,
      vehicle_id=previous.vehicle_id,snapshot_id=previous.snapshot_id,updated_at=now(),
      revision_detail=r.revision_detail-'cab_retained_resolution_v1'
    WHERE id=r.id;
  END LOOP;
END
$reopen$;
COMMIT;
