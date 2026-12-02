-- Index the existing source URL normalizer for canonical BaT events. This is
-- a lookup aid only: it changes no source rows, jobs, readers or predictions.
-- Autocommit is required for CREATE INDEX CONCURRENTLY; do not wrap in BEGIN.
-- An INVALID copy left by an interrupted build (a failed attempt of this file) is dropped CONCURRENTLY first, so a
-- retry starts clean; an index of this name that is valid but defined differently still stops the file.
-- Timeouts: the heap scan that feeds the build reads 272,736 rows in about 4 s (read-only EXPLAIN ANALYZE 2026-12-02),
-- and the build scans twice and waits for older snapshots between its phases, so it gets the deploy's 120 s ceiling
-- (Hard Rule 12), never 0; a caller's shorter timeouts are kept. A build that does not fit fails, leaves an invalid
-- index, and the next attempt drops it and starts over.
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
  OR current_setting('statement_timeout')::interval > interval '120 seconds' THEN '120s'
  ELSE current_setting('statement_timeout') END, false);
SELECT set_config('lock_timeout', CASE WHEN current_setting('lock_timeout')::interval = interval '0'
  OR current_setting('lock_timeout')::interval > interval '2 seconds' THEN '2s'
  ELSE current_setting('lock_timeout') END, false);
-- A CONCURRENTLY drop or build takes SHARE UPDATE EXCLUSIVE (it blocks no reads or writes) and then waits for older
-- transactions; under 2 s both timed out on live (runs 46901864658 line 22, 46904431009 line 51, 2026-12-02), so while
-- the index is missing or invalid the waits get 60 s inside the 120 s statement cap. A re-run over a valid index keeps
-- the caller's timeouts.
SELECT set_config('lock_timeout', '60s', false)
 WHERE NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.auction_events_bat_source_key_idx') AND indisvalid);

-- An invalid copy with no build running (a build in progress shows as invalid too) is removed before the checks.
SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.auction_events_bat_source_key_idx') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.auction_events'::regclass)
\gexec

DO $preflight$
DECLARE
  target oid := to_regclass('public.auction_events_bat_source_key_idx');
  expected constant text := 'CREATE INDEX auction_events_bat_source_key_idx ON public.auction_events USING btree (canonical_listing_url(source_url)) WHERE ((source = ANY (ARRAY[''bat''::text, ''bringatrailer''::text])) AND (duplicate_of IS NULL))';
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('public.canonical_listing_url(text)')
      AND md5(prosrc)='d94bc36a0ded40eb30ae2cd9a42d88e8' AND provolatile='i' AND proparallel='s'
      AND proconfig @> ARRAY['search_path=pg_catalog']::text[]) THEN
    RAISE EXCEPTION 'Canonical URL normalizer changed; review the source key index';
  END IF;
  IF target IS NOT NULL AND (NOT EXISTS (SELECT FROM pg_index WHERE indexrelid=target
      AND indisvalid AND indisready AND indislive) OR pg_get_indexdef(target) IS DISTINCT FROM expected) THEN
    RAISE EXCEPTION 'Existing BaT source key index is invalid or has a different definition';
  END IF;
  IF target IS NULL AND (EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid='public.auction_events'::regclass)
      OR EXISTS (SELECT FROM pg_locks WHERE relation='public.auction_events'::regclass AND NOT granted)
      OR EXISTS (SELECT FROM pg_stat_activity WHERE pid<>pg_backend_pid() AND datname=current_database()
        AND backend_type='client backend'
        AND xact_start<statement_timestamp()-interval '5 seconds'
        AND (state IN ('idle in transaction','idle in transaction (aborted)') OR backend_xid IS NOT NULL))) THEN
    RAISE EXCEPTION 'BaT source key index requires a clear build and transaction window';
  END IF;
END
$preflight$;

CREATE INDEX CONCURRENTLY IF NOT EXISTS auction_events_bat_source_key_idx
  ON public.auction_events (public.canonical_listing_url(source_url))
  WHERE source IN ('bat','bringatrailer') AND duplicate_of IS NULL;

DO $verify$
DECLARE
  target oid := to_regclass('public.auction_events_bat_source_key_idx');
  expected constant text := 'CREATE INDEX auction_events_bat_source_key_idx ON public.auction_events USING btree (canonical_listing_url(source_url)) WHERE ((source = ANY (ARRAY[''bat''::text, ''bringatrailer''::text])) AND (duplicate_of IS NULL))';
BEGIN
  IF target IS NULL OR NOT EXISTS (SELECT FROM pg_index WHERE indexrelid=target
      AND indisvalid AND indisready AND indislive) OR pg_get_indexdef(target) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'BaT source key index is not valid with the expected definition';
  END IF;
END
$verify$;
