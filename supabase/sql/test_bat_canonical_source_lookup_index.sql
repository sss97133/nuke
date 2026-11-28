-- Empty disposable PG17 only; the source-shaped table stays empty.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
    OR to_regclass('public.auction_events') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable PG17 database';
 END IF;
END $$;
CREATE TABLE public.auction_events (source text,source_url text,duplicate_of uuid);
\ir fixtures/canonical_listing_url_original_function.sql
\ir ../migrations/20261128202200_bat_canonical_source_lookup_index.sql
SET statement_timeout='2s';
SET lock_timeout='1s';
\ir ../migrations/20261128202200_bat_canonical_source_lookup_index.sql
DO $$ BEGIN
 IF current_setting('statement_timeout')::interval<>interval '2 seconds'
    OR current_setting('lock_timeout')::interval<>interval '1 second' THEN
   RAISE EXCEPTION 'Reapplication raised a shorter caller timeout';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid='public.auction_events_bat_source_key_idx'::regclass
     AND indisvalid AND indisready AND indislive) THEN
   RAISE EXCEPTION 'Expected a valid concurrent source-key index';
 END IF;
 IF public.canonical_listing_url('HTTP://WWW.BringATrailer.com/listing/Example/?x=1#comment-2')
    <> 'https://bringatrailer.com/listing/example' THEN
   RAISE EXCEPTION 'The indexed existing normalizer did not fold the example alias';
 END IF;
END $$;
SELECT 'BaT canonical source-key index PASS' AS result;
