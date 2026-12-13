-- Disposable DB only. Read-only synthetic lots and a stub scheduler.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END
$roles$;
CREATE VIEW public.source_targets AS
  SELECT i AS id,'https://carsandbids.com/auctions/x'||i||'/1985-old' AS listing_url,
    'cars-and-bids' AS source_slug,now()-interval '4 days' AS sale_at,now() AS first_discovered_at
  FROM generate_series(1,430) i
  UNION ALL
  SELECT i,'https://carsandbids.com/auctions/'||slug,'cars-and-bids',closed,seen FROM (VALUES
  (431,'Test/2026-current',now()-interval '2 days',now()),
  (432,'OLD/1955-classic',timestamptz '2020-03-01 10:00:00Z',now()),
  (433,'Unscreened/2005-truck',NULL,now()-interval '9 days'),
  (434,'Future/2025-suv',now()+interval '1 day',now()-interval '30 days'),
  (435,'Uncertain/car',NULL,now()-interval '7 days'),
  (436,'test/2026-b',now()-interval '4 days',now()),
  (437,'Test/older-title',now()-interval '3 days',now()),
  (439,'Renamed/new-title',now()-interval '2 days',now()),
  (438,'Archived/new-slug',now()-interval '3 days',now())) v(i,slug,closed,seen);
CREATE VIEW public.import_queue AS SELECT listing_url||CASE WHEN id%2=0 THEN '/' ELSE '' END AS listing_url
  FROM public.source_targets WHERE id<=430
  UNION ALL VALUES ('https://carsandbids.com/auctions/Renamed/old-title/'),
                   ('https://carsandbids.com/auctions/OLDlonger/other-title'),
                   ('https://carsandbids.com/auctions/old/different-case');
CREATE VIEW public.vehicle_events(source_platform,source_listing_id,event_status) AS
  VALUES ('cars_and_bids','test','sold'),('bat','OLD','sold');
CREATE VIEW public.listing_page_snapshots(listing_url,platform,fetch_method,success) AS
  VALUES ('https://carsandbids.com/auctions/Archived/2023-original','carsandbids','cab_v2_api',true);
CREATE SCHEMA cron;
CREATE TABLE cron.job AS SELECT 571::bigint AS jobid, 'cars-and-bids-targets-landing' AS jobname, ''::text AS command, false AS active;
CREATE FUNCTION cron.alter_job(bigint,command text,active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  UPDATE cron.job j SET command=$2, active=coalesce($3,j.active) WHERE j.jobid=$1;
$$;
\set setup `sed -n '/^SELECT cron.alter_job(571, command := /,/^  [$]cmd[$], active := true);/p' supabase/migrations/20261209330000_cnb_ended_backfill_cron.sql`
:setup
UPDATE cron.job SET active = false;
\ir ../migrations/20261213175100_cars_bids_all_ended.sql
\ir ../migrations/20261213175100_cars_bids_all_ended.sql
DO $test$
BEGIN
  ASSERT (SELECT NOT active AND command LIKE '%batch_all_ended%' AND command NOT LIKE '%year_min%'
    AND command NOT LIKE '%sale_since%' AND command LIKE '%"min_balance": 100%' FROM cron.job);
  ASSERT NOT has_function_privilege('anon','public.cars_bids_unqueued_targets()','EXECUTE');
  ASSERT NOT has_function_privilege('authenticated','public.cars_bids_unqueued_targets()','EXECUTE');
  ASSERT has_function_privilege('service_role','public.cars_bids_unqueued_targets()','EXECUTE');
  ASSERT (SELECT array_agg(id) FROM public.cars_bids_unqueued_targets()) = ARRAY[431,432,433]::bigint[];
END
$test$;
CREATE OR REPLACE VIEW public.import_queue AS SELECT listing_url FROM public.source_targets WHERE false;
DO $test$
BEGIN
  ASSERT (SELECT count(*) FROM public.cars_bids_unqueued_targets()) = 21;
END
$test$;
\ir ../rollbacks/20261213175100_cars_bids_all_ended_down.sql
\ir ../rollbacks/20261213175100_cars_bids_all_ended_down.sql
DO $test$
BEGIN
  ASSERT (SELECT NOT active AND md5(command) = '84d094178f6e293ae3488aebd50cd551' FROM cron.job);
  ASSERT to_regprocedure('public.cars_bids_unqueued_targets()') IS NULL;
END
$test$;
