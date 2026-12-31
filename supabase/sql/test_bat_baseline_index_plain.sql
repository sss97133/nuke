-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_bat_baseline_index_plain -f this-file.sql
-- Contract for 20261230235900_bat_baseline_index_plain.sql: an INVALID index is refused and left alone, the build makes a valid one, a
-- repeat is safe, bat_market_baseline (its body as live on 2026-12-30) uses it and answers the same, and the undo removes it.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.auction_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.auction_events (auction_end_date timestamptz, duplicate_of uuid, high_bid numeric, outcome text, source text, winning_bid numeric);
CREATE OR REPLACE FUNCTION public.bat_market_baseline(p_months integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'months', greatest(1, least(coalesce(p_months, 12), 36)),
    'sold', count(*) FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0),
    'not_sold', count(*) FILTER (WHERE e.outcome IN ('no_sale', 'reserve_not_met')),
    'sell_through', CASE WHEN count(*) FILTER (WHERE e.outcome IN ('sold', 'no_sale', 'reserve_not_met')) > 0
        THEN round((count(*) FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0))::numeric
             / nullif(count(*) FILTER (WHERE (e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0)
                                          OR e.outcome IN ('no_sale', 'reserve_not_met')), 0), 4) END,
    'median_sold', percentile_cont(0.5) WITHIN GROUP (ORDER BY coalesce(e.winning_bid, e.high_bid))
        FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0),
    'avg_sold', round(avg(coalesce(e.winning_bid, e.high_bid))
        FILTER (WHERE e.outcome = 'sold' AND coalesce(e.winning_bid, e.high_bid) > 0)))
  FROM public.auction_events e
  WHERE e.source = 'bat' AND e.duplicate_of IS NULL AND e.auction_end_date < now()
    AND e.auction_end_date >= now() - make_interval(months => greatest(1, least(coalesce(p_months, 12), 36)));
$function$

;
INSERT INTO public.auction_events (source, auction_end_date, outcome, winning_bid, high_bid)
SELECT CASE WHEN i % 4 = 0 THEN 'bat' ELSE 'mecum' END, now() - make_interval(hours => i), CASE WHEN i % 5 = 0 THEN 'reserve_not_met' ELSE 'sold' END, i, i
FROM generate_series(1, 40000) i;
CREATE TEMP TABLE before_baseline AS SELECT public.bat_market_baseline(12) j;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_auction_events_bat_baseline_cov
  ON public.auction_events (auction_end_date)
  INCLUDE (outcome, winning_bid, high_bid)
  WHERE source = 'bat' AND duplicate_of IS NULL;
UPDATE pg_index SET indisvalid = false WHERE indexrelid = 'public.idx_auction_events_bat_baseline_cov'::regclass; -- what the failed build left

\set ON_ERROR_STOP off
\ir ../migrations/20261230235900_bat_baseline_index_plain.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF (SELECT indisvalid FROM pg_index WHERE indexrelid = 'public.idx_auction_events_bat_baseline_cov'::regclass) THEN RAISE EXCEPTION 'the unusable index was not refused'; END IF;
END $$;
DROP INDEX public.idx_auction_events_bat_baseline_cov;
\ir ../migrations/20261230235900_bat_baseline_index_plain.sql
\ir ../migrations/20261230235900_bat_baseline_index_plain.sql
VACUUM ANALYZE public.auction_events;
DO $$ BEGIN
  IF NOT (SELECT indisvalid AND indisready FROM pg_index WHERE indexrelid = 'public.idx_auction_events_bat_baseline_cov'::regclass) THEN RAISE EXCEPTION 'the index is unusable'; END IF;
  IF (SELECT j FROM before_baseline) IS DISTINCT FROM public.bat_market_baseline(12) THEN RAISE EXCEPTION 'the baseline changed'; END IF;
END $$;
SELECT pg_stat_force_next_flush();
DO $$ BEGIN
  PERFORM pg_stat_clear_snapshot();
  IF (SELECT idx_scan FROM pg_stat_user_indexes WHERE indexrelname = 'idx_auction_events_bat_baseline_cov') = 0 THEN
    RAISE EXCEPTION 'bat_market_baseline does not use its index'; END IF;
END $$;
\ir ../rollbacks/20261230235900_bat_baseline_index_plain_down.sql
DO $$ BEGIN
  IF to_regclass('public.idx_auction_events_bat_baseline_cov') IS NOT NULL THEN RAISE EXCEPTION 'the undo left the index'; END IF;
END $$;
