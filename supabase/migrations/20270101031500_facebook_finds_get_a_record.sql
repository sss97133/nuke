-- A Facebook ad that came in as an event only gets a listing record, so it is looked at again and its "Sold" has a place.
--
-- The importer hands ads over in two ways. Through extract-facebook-marketplace, which writes the listing (marketplace_listings), the car and its event.
-- And its "finds" on its own: a car, an event (metadata.source finds-landing) and an observation, but no listing. Read 2026-12-31 22:50Z, the ads of
-- 24 hours: 976 of 2,813, and 927 of the 1,398 for cars of 1960-1991. An ad without a listing is never among those looked at again
-- (marketplace_revisit_due), and a look at it cannot be filed (marketplace_revisit_record, fb_listing_sightings).
--
--   marketplace_listings_from_events(since, limit)  writes that listing from what the event and its car hold: the ad's number, what it asks, when it was
--                                                   first seen, year, make and model. The town, the seller's words, the photos and the title were never
--                                                   handed over and stay empty: a look fills them. The writer of the event then runs as for any listing.
--   job marketplace-revisit-queue                   calls it once an hour, after it has filled the queue. 42 ads an hour.
--   done_checks facebook-finds-have-a-record        counts the ads of a day, six hours after they came in, that have none.
--
-- The ads of the last 48 hours (2,018 at the reading) get theirs below, 500 at a time.
-- Undo: supabase/rollbacks/20270101031500_facebook_finds_get_a_record_down.sql. Contract: supabase/sql/test_facebook_finds_get_a_record.sql.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.marketplace_listings_from_events(p_since interval DEFAULT interval '12 hours', p_limit int DEFAULT 500)
RETURNS int LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$  -- a trigger of the table names its functions without a schema
DECLARE v_n int;
BEGIN
  INSERT INTO public.marketplace_listings (facebook_id, url, vehicle_id, price, current_price, parsed_year, parsed_make, parsed_model,
    scraped_at, first_seen_at, last_seen_at, raw_scrape_data)
  SELECT e.source_listing_id, 'https://www.facebook.com/marketplace/item/' || e.source_listing_id || '/', e.vehicle_id,
    CASE WHEN e.current_price BETWEEN 1 AND 2147483647 THEN round(e.current_price)::int END, e.current_price, v.year, v.make, v.model,
    e.created_at, e.created_at, e.created_at, jsonb_build_object('source', e.metadata->>'source', 'from_event', e.id)
  FROM public.vehicle_events e
  JOIN public.vehicles v ON v.id = e.vehicle_id
  WHERE e.source_platform = 'facebook_marketplace' AND e.created_at > now() - p_since AND e.event_type = 'listing'
    -- The writer of the event puts its own name here, so an ad with a record is not read again.
    AND e.metadata->>'source' = 'finds-landing' AND e.ended_at IS NULL AND e.source_listing_id ~ '^[0-9]{6,}$'
    AND NOT EXISTS (SELECT FROM public.marketplace_listings m WHERE m.facebook_id = e.source_listing_id)
  ORDER BY e.created_at DESC
  LIMIT greatest(p_limit, 0)
  ON CONFLICT (facebook_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;
COMMENT ON FUNCTION public.marketplace_listings_from_events(interval, int) IS
'Writes the marketplace_listings row of each Facebook ad that came in as an event only (vehicle_events.metadata.source finds-landing) in the last p_since, newest first, at most p_limit. Returns how many. What was not handed over (town, title, description, photos, seller) stays empty. Called hourly by the job marketplace-revisit-queue. Migration 20270101031500.';
REVOKE ALL ON FUNCTION public.marketplace_listings_from_events(interval, int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_listings_from_events(interval, int) TO service_role;

DO $job$
DECLARE
  j record;
  v_was constant text := $c$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.marketplace_revisit_queue_refresh(48) WHERE NOT public.auction_close_yield('marketplace-revisit-queue');$c$;
  v_then constant text := $c$ COMMIT; SELECT public.marketplace_listings_from_events() WHERE NOT public.auction_close_yield('marketplace-revisit-queue');$c$;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'marketplace-revisit-queue';
  IF j.command = v_was || v_then THEN RETURN; END IF;
  IF j.command IS DISTINCT FROM v_was THEN
    RAISE EXCEPTION 'facebook_finds_get_a_record: marketplace-revisit-queue is not the job this file was built on: %', coalesce(j.command, 'there is none');
  END IF;
  PERFORM cron.alter_job(job_id := j.jobid, command := v_was || v_then);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, j.jobname, 'after the queue, marketplace_listings_from_events()', 'a third of the new Facebook ads had no record to be looked at again by (20270101031500)',
    format('select cron.alter_job(job_id := %s, command := %L)', j.jobid, v_was));
END $job$;
UPDATE public.job_registry SET purpose = purpose || ' Then writes the listing record of every ad that came in as an event only (marketplace_listings_from_events), so that it can be looked at again.'
 WHERE jobname = 'marketplace-revisit-queue' AND purpose NOT LIKE '%marketplace\_listings\_from\_events%';

SELECT public.marketplace_listings_from_events(interval '48 hours', 500);
SELECT public.marketplace_listings_from_events(interval '48 hours', 500);
SELECT public.marketplace_listings_from_events(interval '48 hours', 500);
SELECT public.marketplace_listings_from_events(interval '48 hours', 500);
SELECT public.marketplace_listings_from_events(interval '48 hours', 500);

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in)
VALUES ('facebook-finds-have-a-record',
        'Every Facebook ad that came in 6 to 30 hours ago has a listing record, so it can be looked at again and read as sold.',
$q$select count(*) filter (where not exists (select from public.marketplace_listings m where m.facebook_id = e.source_listing_id)) as left_n, count(*) as of_n
from public.vehicle_events e where e.source_platform = 'facebook_marketplace' and e.event_type = 'listing'
 and e.created_at > now() - interval '30 hours' and e.created_at < now() - interval '6 hours'$q$, '20270101031500')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  closed_at = NULL, closed_reason = NULL;
