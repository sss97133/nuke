-- Uses the disposable PG17 guard, queue schema and real revision writer.
\set ON_ERROR_STOP on
\ir test_revision_queue.sql
ALTER TABLE public.import_queue ADD COLUMN extractor_version text;

CREATE TABLE public.source_targets AS
  SELECT n::bigint AS id, 'cars-and-bids' AS source_slug,
     'https://carsandbids.com/auctions/Car' || n || '/old-car' AS listing_url,
     CASE n WHEN 20 THEN now()+interval '1 day' ELSE now()-interval '10 days' END AS sale_at,
     now()-interval '18 days' AS first_discovered_at
  FROM generate_series(1,23) g(n);
ALTER TABLE public.source_targets ADD PRIMARY KEY (id);
CREATE VIEW public.vehicle_events(source_platform,source_listing_id,event_status,source_url) AS VALUES
  ('cars_and_bids','Car2','active','https://carsandbids.com/auctions/Car2/old-car'),
  ('carsandbids','Car11','sold','https://carsandbids.com/auctions/Car11/renamed'),
  ('cars-and-bids','Car12','active','https://carsandbids.com/auctions/Car12/different'),
  ('cars_and_bids','car1','sold','https://carsandbids.com/auctions/car1/different');
CREATE VIEW public.auction_events(source_url) AS VALUES ('https://carsandbids.com/auctions/Car13/another');
INSERT INTO public.listing_page_snapshots(listing_url,success,html)
VALUES ('https://carsandbids.com/auctions/Car14/renamed',true,'preserved');
INSERT INTO public.import_queue(listing_url,status)
VALUES ('https://carsandbids.com/auctions/Car15/renamed','processing'),
       ('https://carsandbids.com/auctions/car1/old-car','processing');

INSERT INTO public.import_queue (id,source_id,listing_url,raw_data,status,extractor_version,
    created_at,processed_at,error_message,revision_detail,revision_missing,revision_reason,
    revision_source,next_action,attempts,locked_at,vehicle_id,snapshot_id,outcome,next_attempt_at)
SELECT md5(t.id::text)::uuid,
  CASE WHEN t.id <> 18 THEN '960d1c7f-f711-4f95-9eb5-8e57833f7e0a'::uuid END, t.listing_url,
  jsonb_build_object('target_id',CASE t.id WHEN 16 THEN 300 WHEN 17 THEN 1 ELSE t.id END),
  CASE WHEN t.id=4 THEN 'processing' ELSE 'revision' END, 'carsandbids-targets:1',
  CASE WHEN t.id=19 THEN timestamptz '2026-10-15 09:00+00' ELSE timestamptz '2026-12-21 20:30+00' END,
  timestamptz '2026-12-21 20:31+00',msg,
  CASE WHEN t.id=22 THEN '{}'::jsonb ELSE jsonb_build_object('error',msg) END,
  CASE WHEN t.id=21 THEN ARRAY['landing','repeat_sale'] ELSE ARRAY['landing'] END,
  'not_found','extract-cars-and-bids-core','none',
  CASE WHEN t.id=5 THEN 1 ELSE 0 END,
  CASE WHEN t.id=6 THEN now() ELSE now()-interval '1 day' END,
  CASE WHEN t.id=7 THEN gen_random_uuid() END, CASE WHEN t.id=8 THEN gen_random_uuid() END,
  CASE WHEN t.id=9 THEN 'dead_page' END, CASE WHEN t.id=10 THEN now() END
FROM public.source_targets t CROSS JOIN LATERAL (
  SELECT CASE t.id WHEN 3 THEN 'Firecrawl HTTP 404: Page not found'
            WHEN 23 THEN 'Firecrawl HTTP 500: Image element not found'
            ELSE 'Firecrawl HTTP 500: Action(s) failed to complete. Error code: Failed to scrape the content, err: ActionError: Error in action 1: Element not found' END msg
) m;

CREATE TEMP TABLE original AS SELECT * FROM public.import_queue;
\ir ../migrations/20261221235600_cab_control_miss_revision.sql
DO $test$
BEGIN
  IF (SELECT count(*) FROM public.import_queue) <> (SELECT count(*) FROM original)
    OR (SELECT count(*) FROM public.import_queue WHERE revision_detail ? 'cab_control_miss_v1') <> 2
    OR EXISTS (SELECT 1 FROM original p LEFT JOIN public.import_queue q USING(id)
      WHERE CASE WHEN p.id IN (md5('1')::uuid, md5('2')::uuid) THEN
        (q.revision_reason='parser_gap' AND q.next_action='refetch' AND q.status='revision'
        AND q.revision_source='extract-cars-and-bids-core:control-repair'
        AND q.revision_detail#>>'{cab_control_miss_v1,lot}'=split_part(q.listing_url,'/',5)
        AND q.revision_detail#>>'{cab_control_miss_v1,queue_id}'=p.id::text
        AND q.revision_detail#>>'{cab_control_miss_v1,next_action}'='none'
        AND q.revision_detail#>>'{cab_control_miss_v1,reason}'='not_found'
        AND q.revision_detail->>'error'=p.error_message AND q.revision_detail#>>'{cab_control_miss_v1,error}'=p.error_message
        AND (to_jsonb(q)-ARRAY['revision_reason','next_action','revision_source','revision_detail','updated_at']) =
            (to_jsonb(p)-ARRAY['revision_reason','next_action','revision_source','revision_detail','updated_at'])) IS NOT TRUE
      ELSE to_jsonb(q) IS DISTINCT FROM to_jsonb(p) END)
  THEN RAISE EXCEPTION 'Incorrect revision selection or evidence changed'; END IF;
END
$test$;
CREATE TEMP TABLE once_corrected AS SELECT * FROM public.import_queue;
\ir ../migrations/20261221235600_cab_control_miss_revision.sql
SELECT pg_temp.ok('reapplying left all rows unchanged',
  NOT EXISTS (SELECT FROM once_corrected p FULL JOIN public.import_queue q USING(id)
              WHERE to_jsonb(q) IS DISTINCT FROM to_jsonb(p)));
