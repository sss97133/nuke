-- The cabinet total, the six-window refresh and the live fallback all read
-- seen_at and live_until. Share one covering index across these scans and
-- leave the wider board_scan in place for filtered pages and their sort keys.
-- Test: supabase/sql/test_classified_live_reads.sql
BEGIN;

-- Both regular builds take a SHARE lock. Bound their combined duration in
-- one statement, respect tighter caller limits and skip the lock on replay.
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'lock_timeout' THEN 350 ELSE 4000 END)::text, true)
FROM pg_settings WHERE name IN ('lock_timeout', 'statement_timeout');

DO $build$
BEGIN
  IF to_regclass('public.classified_asks_live_window') IS NULL THEN
    CREATE INDEX IF NOT EXISTS classified_asks_live_window ON public.classified_asks_live (seen_at)
      INCLUDE (live_until, listed_at, vehicle_id, latitude, exit7, family_id, taste,
               sold_positioned, asked_positioned, source_platform, tier, region_code);
  END IF;

  -- Candidate keys only. Keep both moving time bounds in the reader, along
  -- with its price, card identity, evidence and expiration checks.
  IF to_regclass('public.classified_asks_live_price_candidates') IS NULL THEN
    CREATE INDEX IF NOT EXISTS classified_asks_live_price_candidates
      ON public.classified_asks_live (witnessed_at, seen_at)
      WHERE asked_positioned AND sold_positioned AND position_share BETWEEN 0 AND 0.1;
  END IF;

  -- Refuse a name collision, a different predicate or an incomplete build.
  IF NOT EXISTS (
    SELECT FROM pg_index
    WHERE indexrelid = to_regclass('public.classified_asks_live_window')
      AND indisvalid AND indisready AND pg_get_indexdef(indexrelid) =
        'CREATE INDEX classified_asks_live_window ON public.classified_asks_live USING btree (seen_at) ' ||
        'INCLUDE (live_until, listed_at, vehicle_id, latitude, exit7, family_id, taste, ' ||
        'sold_positioned, asked_positioned, source_platform, tier, region_code)'
  ) THEN
    RAISE EXCEPTION 'Unexpected or invalid classified_asks_live_window index';
  END IF;
  IF NOT EXISTS (
    SELECT FROM pg_index
    WHERE indexrelid = to_regclass('public.classified_asks_live_price_candidates')
      AND indisvalid AND indisready AND pg_get_indexdef(indexrelid) =
        'CREATE INDEX classified_asks_live_price_candidates ON public.classified_asks_live ' ||
        'USING btree (witnessed_at, seen_at) WHERE (asked_positioned AND sold_positioned AND ' ||
        '((position_share >= (0)::double precision) AND (position_share <= (0.1)::double precision)))'
  ) THEN
    RAISE EXCEPTION 'Unexpected or invalid classified_asks_live_price_candidates index';
  END IF;
END
$build$;
COMMIT;
