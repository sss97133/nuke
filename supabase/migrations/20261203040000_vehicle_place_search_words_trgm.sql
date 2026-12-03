-- Withdrawn: the trigram index on vehicle_place_search.words is not built. This file only removes what its two failed
-- applies left behind.
--
-- The build (CREATE INDEX CONCURRENTLY ... USING gin (words gin_trgm_ops) WHERE is_public) failed twice on lock timeout
-- while waiting for old snapshots in the database (deploy runs 47031932305 at 04:05Z and 47036029822 at 04:45Z,
-- 2026-12-03). The second wait was on cron job snapshot-stack-dominoes (daily 04:25Z): one transaction of many
-- 120 s statements, 18 minutes old when it was measured. Each failure left an INVALID index. An invalid index is still
-- updated on every fold write, but no reader can use it.
--
-- The reader does not need the index. search_vehicles_region (20261203040500), with the fold at 559,942 of about
-- 650,888 vehicles, measured by EXPLAIN ANALYZE at 04:50Z:
--   "porsche" in CA (81,647 public CA rows): 153-161 ms warm, all shared hits.
--   trucks within 100 mi of 89101: 81 ms warm.
-- Cold runs were 1.5-3.5 s while the server's active backends waited on IO:DataFileRead. Most of that is reading
-- vehicles rows for the page, which this index would not help.
-- DROP INDEX CONCURRENTLY waits only for transactions using this table, and never queues ACCESS EXCLUSIVE in front of
-- readers.
-- Tables touched: vehicle_place_search (drops the invalid index).
SET lock_timeout = '120s';
SET statement_timeout = '300s';
DROP INDEX CONCURRENTLY IF EXISTS public.vehicle_place_search_words_trgm;
