-- vehicles: put the autovacuum scale factors back to 0.02, the value 20261126030000 recorded.
--
-- MEASURED (prod, 2026-12-24, pg_class, pg_stat_user_tables, pg_statio_user_tables). Live reloptions are
-- vacuum_scale_factor 0.005, threshold 500, insert_scale_factor 0.01, insert_threshold 2000. No migration in this repo
-- sets those values and no record of who set them was found. At 1.65 M live rows a run starts at about 8,760 dead rows:
-- 51 autovacuums in about 31.8 h, one every 37 minutes, against the "about two a day" 20261126030000 planned for.
-- One run sampled every 30 s (17:07:15 to 17:13:30 UTC): counters rose 1,100,411 index blocks and 123,377 heap blocks,
-- 10.0 GB, over 65 indexes. Ordinary queries in those minutes are included, and some blocks came from the OS cache.
--
-- WHAT. The two scale factors only. Thresholds, fillfactor and every index stay. A run then starts at about 33,500 dead
-- rows or 35,000 inserts. At the average write rate since the restart that is about 10 runs a day, not 38; at the
-- slower rate of the last gap seen (55 minutes), about 7, not 26 (computed, not measured).
--
-- COST. Between runs more heap pages are not all-visible, so index-only reads such as hero_heat's per-make read do more
-- heap fetches; estimated at 13,000 just before a run, against 37,266 when 20261126030000 was written.
-- That vacuum reads cause slow cold reads in the app is a hypothesis; compare block reads and hero_heat after a day.
--
-- Only reloptions change: no data, index, compute, plan or disk setting. ShareUpdateExclusiveLock, no rewrite.
-- Undo: ALTER TABLE public.vehicles SET (autovacuum_vacuum_scale_factor = 0.005, autovacuum_vacuum_insert_scale_factor = 0.01);
SET lock_timeout = '5s';
SET statement_timeout = '30s';
ALTER TABLE public.vehicles SET (
  autovacuum_vacuum_scale_factor = 0.02,
  autovacuum_vacuum_insert_scale_factor = 0.02
);
RESET statement_timeout;
RESET lock_timeout;
