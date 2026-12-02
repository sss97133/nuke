-- Index the existing source URL normalizer for canonical BaT events. This is
-- a lookup aid only: it changes no source rows, jobs, readers or predictions.
-- Autocommit is required for CREATE INDEX CONCURRENTLY; do not wrap in BEGIN.
-- If an interrupted build leaves an invalid index, stop for review rather than
-- silently dropping or accepting it. The caller's shorter timeouts are kept.
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
  OR current_setting('statement_timeout')::interval > interval '10 seconds' THEN '10s'
  ELSE current_setting('statement_timeout') END, false);
SELECT set_config('lock_timeout', CASE WHEN current_setting('lock_timeout')::interval = interval '0'
  OR current_setting('lock_timeout')::interval > interval '2 seconds' THEN '2s'
  ELSE current_setting('lock_timeout') END, false);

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
        AND (state IN ('idle in transaction','idle in transaction (aborted)') OR backend_xmin IS NOT NULL OR backend_xid IS NOT NULL))) THEN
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
