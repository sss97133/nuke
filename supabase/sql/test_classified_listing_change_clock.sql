-- Only in a fresh disposable PG17 database. The test table is named like production
-- only while attaching or removing the migration. All row changes use fixtures.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::integer / 10000 <> 17
     OR to_regclass('public.vehicle_events') IS NOT NULL
     OR to_regprocedure('public.update_updated_at_column()') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE FUNCTION public.update_updated_at_column() RETURNS trigger LANGUAGE plpgsql AS $fn$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$fn$;

CREATE TABLE public.fixture_ads AS
SELECT n, gen_random_uuid() AS id, gen_random_uuid() AS vehicle_id,
  CASE WHEN n = 9 THEN 'auction' ELSE 'listing' END AS event_type,
  CASE WHEN n IN (2,3,4,5,10,11,12,16,19,21) THEN 'facebook_marketplace'
       WHEN n = 8 THEN 'ebay_motors' ELSE 'craigslist' END AS source_platform,
  'https://example.test/ads/' || n AS source_url,
  CASE WHEN n IN (1,6,9,13,14,15,17,18,20,22) THEN 'card:' || n ELSE n::text END AS source_listing_id,
  CASE WHEN n = 6 THEN NULL ELSE 9200 END::numeric AS current_price,
  CASE WHEN n = 11 THEN 'ended' WHEN n = 1 THEN 'unknown' ELSE 'active' END AS event_status,
  CASE WHEN n = 12 THEN now() - interval '1 day' END AS ended_at,
  now() - interval '5 days' AS created_at, now() - interval '4 days' AS extracted_at,
  CASE WHEN n = 5 THEN NULL WHEN n = 14 THEN now() + interval '1 day' ELSE now() - interval '2 days' END AS updated_at,
  jsonb_build_object('listing_posted_at', now() - interval '7 days', 'source_observed_at', now() - interval '6 days',
    'last_checked_at', now() - interval '4 days') ||
  CASE WHEN n IN (2,3,4,5,10,11,12,16,19,21)
       THEN jsonb_build_object('source','marketplace_listings','marketplace_listing_id',gen_random_uuid())
       WHEN n = 13 THEN '{}'::jsonb
       ELSE jsonb_build_object('last_checked_via','craigslist_search_card','card_snapshot_id',gen_random_uuid()) END AS metadata
FROM generate_series(1,22) n;
CREATE TEMP TABLE before_change AS TABLE public.fixture_ads;
ALTER TABLE public.fixture_ads RENAME TO vehicle_events;
\ir ../migrations/20261228130917_classified_listing_change_clock.sql
\ir ../migrations/20261228130917_classified_listing_change_clock.sql
ALTER TABLE public.vehicle_events RENAME TO fixture_ads;

BEGIN;
UPDATE public.fixture_ads SET
  current_price = CASE WHEN n IN (3,4,5,10,18,21) THEN current_price ELSE 8300 END,
  event_status = CASE n WHEN 3 THEN 'ended' WHEN 4 THEN 'sold' WHEN 21 THEN 'removed' ELSE event_status END,
  ended_at = CASE WHEN n IN (3,5) THEN now() - interval '45 minutes' ELSE ended_at END,
  updated_at = CASE WHEN n=15 THEN now() - interval '1 hour' ELSE updated_at END,
  vehicle_id = CASE WHEN n=16 THEN gen_random_uuid() ELSE vehicle_id END,
  source_url = CASE WHEN n=17 THEN 'https://example.test/moved' ELSE source_url END,
  metadata = CASE WHEN n=19 THEN '{}'::jsonb ELSE metadata END ||
             jsonb_build_object('last_checked_at', now() - interval '10 minutes'),
  source_listing_id = CASE WHEN n=20 THEN 'card:other' ELSE source_listing_id END,
  event_type = CASE WHEN n=22 THEN 'auction' ELSE event_type END;
DO $check$
DECLARE
  seen integer[];
BEGIN
  SELECT array_agg(n ORDER BY n) INTO seen FROM public.fixture_ads WHERE updated_at=now();
  IF seen IS DISTINCT FROM ARRAY[1,2,3,4,5,6,21] THEN
    RAISE EXCEPTION 'Expected two price changes, a first price and four terminal transitions, got %', seen;
  END IF;
  IF EXISTS (
    SELECT FROM public.fixture_ads a JOIN before_change b USING(n)
    WHERE a.created_at IS DISTINCT FROM b.created_at OR a.extracted_at IS DISTINCT FROM b.extracted_at
       OR (a.n<>19 AND (a.metadata - 'last_checked_at') IS DISTINCT FROM (b.metadata - 'last_checked_at'))
       OR a.metadata->>'last_checked_at' IS DISTINCT FROM to_jsonb(now() - interval '10 minutes')#>>'{}'
       OR a.ended_at IS DISTINCT FROM CASE WHEN n IN (3,5) THEN now() - interval '45 minutes' ELSE b.ended_at END
       OR (a.n<>15 AND a.n<>ALL(seen) AND a.updated_at IS DISTINCT FROM b.updated_at)
       OR (a.n=15 AND a.updated_at IS DISTINCT FROM now() - interval '1 hour')
  ) THEN RAISE EXCEPTION 'Touched a source clock or an explicit writer timestamp'; END IF;
END;
$check$;
COMMIT;

CREATE TEMP TABLE after_change AS TABLE public.fixture_ads;
UPDATE public.fixture_ads SET current_price=current_price, event_status=event_status, ended_at=ended_at,
    metadata=metadata || jsonb_build_object('last_checked_at', now());
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.fixture_ads a JOIN after_change b USING(n)
             WHERE a.updated_at IS DISTINCT FROM b.updated_at) THEN
    RAISE EXCEPTION 'A repeated sighting advanced the change stream';
  END IF;
END $$;
ALTER TABLE public.fixture_ads RENAME TO vehicle_events;
\ir ../rollbacks/20261228130917_classified_listing_change_clock_down.sql
\ir ../rollbacks/20261228130917_classified_listing_change_clock_down.sql
ALTER TABLE public.vehicle_events RENAME TO fixture_ads;
UPDATE public.fixture_ads SET current_price=7900 WHERE n IN (1,2);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.fixture_ads a JOIN after_change b USING(n)
             WHERE a.updated_at IS DISTINCT FROM b.updated_at) THEN
    RAISE EXCEPTION 'Rollback left the trigger active';
  END IF;
END $$;
