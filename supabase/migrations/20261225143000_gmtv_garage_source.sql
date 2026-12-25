-- GMTV Garage (www.gmtvgarage.com), a collector-car dealer that keeps every car it sold online.
--
--   observation_sources      gmtv-garage, species dealer, from its own pages
--   listing_feeds            its listings sitemap, every 6 hours: 193 pages on 2026-12-25 (191 sold, 2 for sale), new cars
--                            included. A sold page is read again only when the sitemap says it changed
--                            (supabase/functions/poll-listing-feeds/dealerSitemap.ts).
--   classified_ask_sources   its cars for sale reach the classified board, unpriced ones with a photo included, as GR's do.
--   assay_watched_listing_feeds(), cron listing-feed-watch
--                            A feed that stops only grows listing_feeds.error_count, which no check reads: on 2026-12-25
--                            streetside_classics stood at 82 failed polls in a row. A feed whose search_criteria names
--                            alarm_after_failures now fails this hourly job once it has failed that many polls in a row or
--                            missed four of them, and two failed runs in a row open an issue (job_run_streak_rules ->
--                            job-health-alarm.yml). Only this feed opts in here; another joins with that one key.
--
-- Deploy the functions with it: ingest must answer dealer_motors_native before the poller reads the feed; until then the
-- poll says "blocked: native dealer intake not deployed" and writes nothing.
-- Reverse: supabase/sql/revert_20261225143000_gmtv_garage_source.sql
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';

DO $registration$
BEGIN
  IF EXISTS (SELECT 1 FROM public.observation_sources
              WHERE base_url ~* '^https?://(www[.])?gmtvgarage[.]com' AND slug <> 'gmtv-garage') THEN
    RAISE EXCEPTION 'GMTV Garage already has another canonical source; reconcile ownership before registration';
  END IF;
  INSERT INTO public.observation_sources
    (slug, display_name, category, base_url, supported_observations, species, species_set, species_evidence)
  VALUES ('gmtv-garage', 'GMTV Garage', 'dealer', 'https://www.gmtvgarage.com',
    ARRAY['listing']::public.observation_kind[], 'dealer', ARRAY['dealer']::public.source_species[],
    jsonb_build_object('examined_at', '2026-12-25', 'examined', jsonb_build_array(
      'https://www.gmtvgarage.com/inventory/?listing_status=active',
      'https://www.gmtvgarage.com/inventory/?listing_status=sold',
      'https://www.gmtvgarage.com/listings/1974-chevrolet-monte-carlo/',
      'https://www.gmtvgarage.com/listings/1963-chevrolet-corvette-stingray/'),
      'seen', 'Own-site inventory of one dealer (home page: "a dealer-only reseller"), split into current and sold; one page per car with a spec table and VIN, a Sold badge, a price on few; no bids and no end time.',
      'doc', 'docs/ledger/theory/data-machine-cases.md section 6: dealer sites (the doc does not name this source; assigned from the pages above)',
      'extractor', 'dealer_motors_v1',
      'listing_rule', 'only /listings/<slug>/ pages are listings; /pre-sale-inventory-list/ is a Manheim run list and is not read'))
  ON CONFLICT (slug) DO NOTHING;
  IF NOT EXISTS (SELECT 1 FROM public.observation_sources WHERE slug = 'gmtv-garage' AND base_url = 'https://www.gmtvgarage.com'
                    AND category = 'dealer' AND species = 'dealer' AND 'listing' = ANY (supported_observations)) THEN
    RAISE EXCEPTION 'Existing GMTV Garage registration differs; preserve it for review';
  END IF;
END
$registration$;

INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes)
VALUES ('gmtv_garage', 'GMTV Garage - Every listing', 'https://www.gmtvgarage.com/wp-sitemap-posts-listings-1.xml', 'html',
  jsonb_build_object('fetch_strategy', 'dealer_sitemap',
    'listing_url_regex', 'https://www\.gmtvgarage\.com/listings/[a-z0-9][a-z0-9-]*',
    'alarm_after_failures', 4), true, 360)
ON CONFLICT (feed_url) DO NOTHING;

INSERT INTO public.classified_ask_sources (source_platform, observation_source_id, requires_price, admit_unpriced_with_photo, sweep_every_hours, basis)
SELECT 'GMTV Garage', id, true, true, 24, 'dealer inventory; current cars re-read every 6 h; unpriced asks with a photo admitted'
  FROM public.observation_sources WHERE slug = 'gmtv-garage'
ON CONFLICT (source_platform) DO NOTHING;

CREATE FUNCTION public.assay_watched_listing_feeds(p_raise boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE v_watched integer; v_stopped text[];
BEGIN
  SELECT count(*)::integer,
         coalesce(array_agg(f.source_slug || ': ' || CASE WHEN f.failing THEN f.error_count || ' failed polls in a row, last ' || coalesce(left(f.last_error, 120), 'unknown')
                                                          ELSE 'no poll since ' || coalesce(f.last_polled_at, f.created_at) END ORDER BY f.source_slug)
                  FILTER (WHERE f.failing OR f.missed), '{}')
    INTO v_watched, v_stopped
    FROM (SELECT l.*, coalesce(l.error_count, 0) >= greatest((l.search_criteria ->> 'alarm_after_failures')::integer, 1) AS failing,
                 coalesce(l.last_polled_at, l.created_at) < now() - 4 * make_interval(mins => l.poll_interval_minutes) AS missed
            FROM public.listing_feeds l
           WHERE l.enabled AND jsonb_typeof(l.search_criteria -> 'alarm_after_failures') = 'number') f;
  IF p_raise AND cardinality(v_stopped) > 0 THEN
    RAISE EXCEPTION '% of % watched listing feeds have stopped: %', cardinality(v_stopped), v_watched, array_to_string(v_stopped, '; ')
      USING HINT = 'listing_feeds.last_error names the cause. Disable a feed that is meant to stop; do not drop its alarm key.';
  END IF;
  RETURN jsonb_build_object('status', CASE WHEN cardinality(v_stopped) > 0 THEN 'stopped' ELSE 'passed' END,
                            'watched', v_watched, 'stopped', to_jsonb(v_stopped), 'checked_at', now());
END
$function$;
COMMENT ON FUNCTION public.assay_watched_listing_feeds(boolean) IS
  'Raises when an enabled listing_feeds row that names search_criteria.alarm_after_failures has failed that many polls in a row or missed four. Run by cron listing-feed-watch. Migration 20261225143000.';
REVOKE ALL ON FUNCTION public.assay_watched_listing_feeds(boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assay_watched_listing_feeds(boolean) TO service_role;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('listing-feed-watch', '52 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '10s'; SET lock_timeout = '2s'; SELECT public.assay_watched_listing_feeds();$cmd$);
  END IF;
  IF to_regclass('public.job_run_streak_rules') IS NOT NULL THEN
    INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis)
    VALUES ('listing-feed-watch', 2, interval '0',
      'Hourly job that fails while a watched listing feed is stopped. streetside_classics reached 82 failed polls in a row by 2026-12-25 with no check reporting it.')
    ON CONFLICT (jobname) DO NOTHING;
  END IF;
  IF to_regclass('public.job_registry') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'listing-feed-watch') THEN
      PERFORM public.job_registry_register('listing-feed-watch', 'skylar',
        'Fails while a listing feed that asked to be watched has failed several polls in a row or missed four, so a source that stops is seen.',
        5000, 1, 0.34, interval '1 day', 0.01,
        'listing-feed-watch: one read of listing_feeds, a few hundred rows.',
        'migration 20261225143000_gmtv_garage_source', true, 3,
        'supabase/migrations/20261225143000_gmtv_garage_source.sql');
    END IF;
  END IF;
END
$cron$;

COMMIT;
