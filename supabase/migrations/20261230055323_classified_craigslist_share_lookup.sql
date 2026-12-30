-- A numeric Craigslist post and a search card can have different IDs and
-- URL text but the same share code. Keep the profile check on the public
-- board to one keyed lookup, including when a whole group is requested.
-- Test: supabase/sql/test_classified_craigslist_share_lookup.sql
BEGIN;
-- Like the earlier board indexes, bound the table lock and honor any tighter caller limit.
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'lock_timeout' THEN 350 ELSE 4000 END)::text,true)
FROM pg_settings WHERE name IN ('lock_timeout','statement_timeout');

DO $build$
BEGIN
  IF to_regclass('public.classified_asks_live_craigslist_share') IS NULL THEN
    CREATE INDEX classified_asks_live_craigslist_share
      ON public.classified_asks_live ((split_part(card->>'url','/',7)))
      WHERE source_platform='craigslist';
  END IF;
  IF NOT EXISTS (
    SELECT FROM pg_index
    WHERE indexrelid=to_regclass('public.classified_asks_live_craigslist_share')
      AND indisvalid AND indisready AND pg_get_indexdef(indexrelid)=
        'CREATE INDEX classified_asks_live_craigslist_share ON public.classified_asks_live ' ||
        'USING btree (split_part((card ->> ''url''::text), ''/''::text, 7)) ' ||
        'WHERE (source_platform = ''craigslist''::text)'
  ) THEN
    RAISE EXCEPTION 'Unexpected or invalid classified_asks_live_craigslist_share index';
  END IF;
END
$build$;
COMMIT;
