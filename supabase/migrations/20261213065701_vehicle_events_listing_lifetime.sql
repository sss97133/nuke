-- The oldest overdue source is measured before the classified fold can advance.
-- Cover the exact lifetime sample. Keep the moving 90-day boundary in the range
-- scan and the configured discrete quantile in classified_ask_sources_measure.
-- Run via psql in autocommit. Rollback (also for an interrupted build):
-- DROP INDEX CONCURRENTLY IF EXISTS public.vehicle_events_listing_lifetime;
-- Keep any shorter session limits. Never change the job's budget.
-- CONCURRENTLY can wait for older snapshots. Bound even an unlimited lock wait.
SELECT set_config(name, least(nullif(setting::int, 0),
              CASE name WHEN 'statement_timeout' THEN 120000 ELSE 60000 END)::text, false)
  FROM pg_settings WHERE name IN ('statement_timeout', 'lock_timeout');

DO $preflight$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid = 'public.classified_ask_sources_measure(text)'::regprocedure
                 AND md5(prosrc) = 'ec895c4183448bd40a7a51badadc42d8')
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid = 'public.classified_asks_live_refold_stage(boolean)'::regprocedure
                    AND md5(prosrc) = 'bddc299fb30124ba8f5ba8b4bb8c9150')
     OR NOT EXISTS (SELECT FROM pg_trigger t JOIN pg_proc p ON p.oid = t.tgfoid
                    WHERE t.tgrelid = 'public.classified_ask_sources'::regclass
                      AND t.tgname = 'classified_ask_sources_rule_widened'
                      AND t.tgenabled = 'O' AND t.tgtype = 19
                      AND md5(p.prosrc) = '562fe73a07c3d618aa37e2672d7ec788') THEN
    RAISE EXCEPTION 'Check classified lifetime measurement, fold and widening trigger for drift';
  END IF;

  IF to_regclass('public.vehicle_events_listing_lifetime') IS NOT NULL AND
     pg_get_indexdef(to_regclass('public.vehicle_events_listing_lifetime')) IS DISTINCT FROM
        'CREATE INDEX vehicle_events_listing_lifetime ON public.vehicle_events USING btree (source_platform, created_at) INCLUDE (ended_at) WHERE ((event_type = ''listing''::text) AND (ended_at IS NOT NULL) AND (ended_at > created_at))' THEN
    RAISE EXCEPTION 'Conflicting lifetime index definition';
  END IF;
  IF EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.vehicle_events_listing_lifetime')
             AND indisvalid) THEN
    RETURN;
  END IF;
  -- Same close windows as the platform/listing index on this table (20261213043700).
  IF EXISTS (SELECT FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'A monitored lot is closing. Retry the lifetime index after close';
  END IF;
  IF EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_events'::regclass)
     OR (SELECT count(*) FROM pg_stat_activity WHERE pid <> pg_backend_pid() AND state = 'active'
         AND query ILIKE '%vehicle_events%') > 2 THEN
    RAISE EXCEPTION 'Retry the lifetime index when vehicle_events is quiet';
  END IF;
END
$preflight$;

-- As in 20261213043700, a failed concurrent build can leave an invalid
-- entry. Retry only our definition, outside a transaction and no active build.
SELECT 'DROP INDEX CONCURRENTLY public.vehicle_events_listing_lifetime'
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.vehicle_events_listing_lifetime')
   AND i.indrelid = 'public.vehicle_events'::regclass AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = i.indrelid)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS vehicle_events_listing_lifetime
  ON public.vehicle_events (source_platform, created_at) INCLUDE (ended_at)
  WHERE event_type = 'listing' AND ended_at IS NOT NULL AND ended_at > created_at;

DO $verify$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_index i WHERE i.indexrelid = 'public.vehicle_events_listing_lifetime'::regclass
      AND i.indisvalid AND i.indisready AND i.indislive
  ) THEN
    RAISE EXCEPTION 'Inspect conflicting or invalid lifetime index before retrying';
  END IF;
END
$verify$;
