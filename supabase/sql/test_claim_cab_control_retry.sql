-- PG17, empty disposable database only. Reuse the real correction and
-- revision lifecycle, including the guard in test_revision_queue.sql.
\set ON_ERROR_STOP on
SET timezone = 'UTC';
\ir test_cab_control_miss_revision.sql
-- The guarded revision fixture supplies anon and authenticated only.
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN;
  END IF;
END $$;
\ir ../migrations/20261222031620_claim_cab_control_retry.sql
\ir ../migrations/20261222031620_claim_cab_control_retry.sql

SELECT pg_temp.ok('service invoker only',
  has_function_privilege('service_role','public.claim_cars_bids_control_retry(uuid)','execute')
  AND NOT has_function_privilege('anon','public.claim_cars_bids_control_retry(uuid)','execute')
  AND NOT has_function_privilege('authenticated','public.claim_cars_bids_control_retry(uuid)','execute')
  AND NOT (SELECT prosecdef FROM pg_proc WHERE oid='public.claim_cars_bids_control_retry(uuid)'::regprocedure));
SELECT pg_temp.ok('a new correction is outside the historical batch',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(gen_random_uuid())));

-- Stamp the two synthetic corrections as the batch reviewed in production.
UPDATE public.import_queue
SET revision_detail = jsonb_set(revision_detail, '{cab_control_miss_v1,recorded_at}',
    to_jsonb('2026-12-22T00:36:43.549434+00:00'::text))
WHERE revision_detail ? 'cab_control_miss_v1';
CREATE TEMP TABLE eligible AS SELECT * FROM public.import_queue;
SELECT pg_temp.ok('anonymous lease tokens do not claim',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(NULL)));

BEGIN;
INSERT INTO public.listing_page_snapshots(listing_url,success,html)
VALUES ('https://carsandbids.com/auctions/Car1/retitled',true,'kept');
UPDATE public.source_targets SET sale_at=now()+interval '1 day' WHERE id=2;
SELECT pg_temp.ok('retitled snapshot and no longer ended',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(gen_random_uuid())));
ROLLBACK;

BEGIN;
INSERT INTO public.source_targets
SELECT 80, source_slug, 'https://carsandbids.com/auctions/Car1/other', sale_at, first_discovered_at
FROM public.source_targets WHERE id=1;
INSERT INTO public.import_queue(listing_url,status)
VALUES ('https://carsandbids.com/auctions/Car2/new-title','revision');
SELECT pg_temp.ok('a changed roster or another claim by lot wins',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(gen_random_uuid())));
ROLLBACK;

BEGIN;
UPDATE public.import_queue SET revision_detail=revision_detail||'{"additional_hold":true}'::jsonb
  WHERE id=md5('1')::uuid;
UPDATE public.import_queue SET locked_at=now(), locked_by='other' WHERE id=md5('2')::uuid;
SELECT pg_temp.ok('hold and concurrent lease win',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(gen_random_uuid())));
ROLLBACK;

BEGIN;
CREATE TEMP TABLE claimed AS SELECT * FROM public.claim_cars_bids_control_retry(md5('worker')::uuid);
SELECT pg_temp.ok('one exact lease and no replacement of the prior receipt',
  (SELECT count(*) FROM claimed)=1 AND (SELECT count(*) FROM public.import_queue)=(SELECT count(*) FROM eligible)
  AND EXISTS (SELECT FROM claimed c JOIN public.import_queue i ON i.id=c.queue_id
    JOIN eligible p ON p.id=i.id
    WHERE i.locked_by=md5('worker')::uuid::text AND i.locked_at=i.last_attempt_at
      AND c.listing_url=p.listing_url AND c.id=(p.raw_data->>'target_id')::bigint
      AND i.status='revision' AND i.next_action='wait' AND i.attempts=1 AND i.revised_count=1
      AND i.revision_detail - 'cab_control_retry_v1' = p.revision_detail
      AND i.revision_detail#>>'{cab_control_retry_v1,worker}'=i.locked_by
      AND i.raw_data=p.raw_data AND i.error_message=p.error_message AND i.processed_at=p.processed_at));
SELECT pg_temp.ok('other original claimed separately',
  (SELECT count(*) FROM public.claim_cars_bids_control_retry(md5('other')::uuid) r
    WHERE r.queue_id<>(SELECT queue_id FROM claimed))=1);
UPDATE public.import_queue SET locked_at=now()-interval '1 day',locked_by=NULL, next_action='refetch'
  WHERE revision_detail ? 'cab_control_retry_v1';
SELECT pg_temp.ok('release and expiry cannot spend the same reservation twice',
  NOT EXISTS (SELECT FROM public.claim_cars_bids_control_retry(gen_random_uuid())));
ROLLBACK;

SELECT pg_temp.ok('only a service worker can return receipts',
  has_function_privilege('service_role','public.finish_cars_bids_control_retry(uuid,uuid,jsonb)','execute')
  AND NOT has_function_privilege('anon','public.finish_cars_bids_control_retry(uuid,uuid,jsonb)','execute')
  AND NOT has_function_privilege('authenticated','public.finish_cars_bids_control_retry(uuid,uuid,jsonb)','execute'));

BEGIN;
CREATE TEMP TABLE leases AS
  SELECT * FROM public.claim_cars_bids_control_retry(md5('worker')::uuid);
INSERT INTO public.listing_page_snapshots(id,listing_url,success,html)
  SELECT md5('snap')::uuid,listing_url,true,'retained' FROM leases;
CREATE TEMP TABLE reply AS SELECT queue_id AS id, md5('worker')::uuid AS worker,
  jsonb_build_object('kind','landed','listing_url',listing_url,'vehicle_id',md5('car')::uuid,
    'observation_id',md5('author')::uuid,'snapshot_id',md5('snap')::uuid,'outcome','reserve_not_met',
    'amount',15500,'ended_at',now()-interval '10 days','completeness',
    '{"comments_claimed":0,"comments_landed":0,"bids_claimed":5,"bids_landed":5,
       "photos_claimed":32,"photos_landed":32}'::jsonb) AS receipt FROM leases;
DO $$
DECLARE r record; test jsonb; rejected boolean;
BEGIN
  SELECT * INTO STRICT r FROM reply;
  FOREACH test IN ARRAY ARRAY[
    r.receipt||'{"listing_url":"wrong lot"}',r.receipt||'{"outcome":"active"}',
    r.receipt||'{"amount":0}',r.receipt||jsonb_build_object('ended_at',now()+interval '1 day'),
    r.receipt-'observation_id',r.receipt-'vehicle_id',r.receipt-'snapshot_id',
    r.receipt||jsonb_build_object('snapshot_id',gen_random_uuid()),
    r.receipt||'{"kind":"dead_page"}',r.receipt-'kind',r.receipt
  ] LOOP
    rejected := false;
    BEGIN
      PERFORM public.finish_cars_bids_control_retry(r.id,
        CASE WHEN test=r.receipt THEN gen_random_uuid() ELSE r.worker END,test);
    EXCEPTION WHEN raise_exception THEN rejected := true;
    END;
    IF NOT rejected THEN RAISE EXCEPTION 'Invalid close accepted: %',test; END IF;
  END LOOP;
END $$;
SELECT pg_temp.ok('bad proof and stale token cannot change the reservation',
  EXISTS (SELECT FROM reply r JOIN public.import_queue i ON r.id=i.id
    WHERE i.locked_by=r.worker::text AND i.outcome IS NULL AND i.vehicle_id IS NULL));

SAVEPOINT before_close;
SELECT pg_temp.ok('only missing classes remain after a partial capture',
  (SELECT public.finish_cars_bids_control_retry(id,worker,
    jsonb_set(receipt,'{completeness,photos_landed}','31') #- '{completeness,comments_claimed}') FROM reply)='partial');
SELECT pg_temp.ok('thin capture stays visible, preserves evidence, does not schedule another attempt',
  EXISTS (SELECT FROM reply r JOIN public.import_queue i USING(id)
    WHERE i.status='revision' AND i.outcome IS NULL AND i.next_action='wait'
      AND i.revision_reason='thin_landing' AND i.revision_missing=ARRAY['comments','photos']
      AND i.raw_data->>'photos_landed'='31' AND i.snapshot_id=md5('snap')::uuid
      AND i.revision_detail ? 'cab_control_miss_v1' AND i.revision_detail ? 'cab_control_retry_v1'
      AND i.locked_at IS NULL AND i.locked_by IS NULL));
ROLLBACK TO before_close;

SELECT public.record_revision_item(listing_url,ARRAY['vehicle_link'],'quality_gate','relink',
  'extract-cars-and-bids-core',NULL,'{"identity":"different_car"}',NULL) FROM leases;
SELECT pg_temp.ok('an identity refusal wins over a late success',
  (SELECT public.finish_cars_bids_control_retry(id,worker,receipt) FROM reply)='superseded');
SELECT pg_temp.ok('only own lock released on supersession',
  EXISTS (SELECT FROM public.import_queue i JOIN reply USING(id)
    WHERE i.next_action='relink' AND i.status='revision' AND i.revision_detail->>'identity'='different_car'
      AND i.vehicle_id IS NULL AND i.outcome IS NULL AND i.locked_by IS NULL));
ROLLBACK TO before_close;

SELECT pg_temp.ok('new provider failures stay held for review',
  (SELECT public.finish_cars_bids_control_retry(id,worker,jsonb_build_object('listing_url',receipt->>'listing_url',
    'kind','failed','error','timeout','reason','timeout')) FROM reply)='held');
SELECT pg_temp.ok('holds do not erase the first receipt',
  EXISTS (SELECT FROM public.import_queue i JOIN reply USING(id)
    WHERE i.next_action='wait' AND i.status='revision' AND i.revision_reason='timeout'
      AND i.revision_detail#>>'{cab_control_miss_v1,error}' LIKE 'Firecrawl HTTP 500:%'
      AND i.error_message='timeout' AND i.outcome IS NULL AND i.locked_by IS NULL));
ROLLBACK TO before_close;

SELECT pg_temp.ok('upstream 404 only resolves its own page',
  (SELECT public.finish_cars_bids_control_retry(id,worker,jsonb_build_object(
     'listing_url',receipt->>'listing_url','kind','dead_page','http',404)) FROM reply)='dead_page');
SELECT pg_temp.ok('terminal outcome routed through normal resolution',
  EXISTS (SELECT FROM public.import_queue i JOIN reply USING(id) WHERE i.status='resolved' AND i.outcome='dead_page'));
ROLLBACK TO before_close;

SELECT public.record_revision_item(listing_url,ARRAY['result'],'not_found','none',
  'extract-cars-and-bids-core',md5('snap')::uuid,'{"page":"gone"}',NULL) FROM leases;
SELECT pg_temp.ok('a proven gone-page shell keeps its own snapshot',
  (SELECT public.finish_cars_bids_control_retry(id,worker,jsonb_build_object('listing_url',receipt->>'listing_url',
    'kind','dead_page','snapshot_id',md5('snap')::uuid)) FROM reply)='dead_page');
ROLLBACK TO before_close;

SELECT pg_temp.ok('full landing including a true zero comments',
  (SELECT public.finish_cars_bids_control_retry(id,worker,receipt) FROM reply)='landed_whole');
SELECT pg_temp.ok('ordinary resolution receipt, native target, earlier failure and new counts coexist',
  EXISTS (SELECT FROM public.import_queue i JOIN reply r USING(id) JOIN eligible e USING(id)
    WHERE i.status='complete' AND i.outcome='landed_whole' AND i.outcome_detail=r.receipt
      AND i.revision_missing='{}' AND i.vehicle_id=md5('car')::uuid AND i.snapshot_id=md5('snap')::uuid
      AND i.revision_detail->'cab_control_miss_v1'=e.revision_detail->'cab_control_miss_v1'
      AND i.raw_data->'target_id'=e.raw_data->'target_id' AND i.raw_data->>'photos_landed'='32'
      AND i.locked_by IS NULL AND i.error_message IS NULL));
ROLLBACK;
