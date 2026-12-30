-- Revert the corresponding profile reader first.
BEGIN;
-- Like the earlier board indexes, bound the table lock and honor any tighter caller limit.
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'lock_timeout' THEN 350 ELSE 4000 END)::text,true)
FROM pg_settings WHERE name IN ('lock_timeout','statement_timeout');

DO $undo$
BEGIN
  IF to_regclass('public.classified_asks_live_craigslist_share') IS NULL THEN RETURN; END IF;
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
  DROP INDEX public.classified_asks_live_craigslist_share;
END
$undo$;
COMMIT;
