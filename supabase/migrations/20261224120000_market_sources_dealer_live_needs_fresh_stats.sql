-- Sources board: a dealer's live count is shown only while its seller stats are being recomputed.
-- Live 2026-12-24 03:55Z: nuke.ag/sources showed 657 live for beverlyhillscarclub and 47 for lart-de-lautomobile from
-- organization_seller_stats rows last calculated 2026-10-17. The daily job (compute-org-seller-stats-daily) writes every
-- dealer it still covers within a day: 65 of the 74 rows with active listings were calculated in the last two days.
-- Change: the dealer_live tier of market_sources_read_all() takes a stats row for 3 days after calculated_at. Past that
-- the source has no dealer count, so its live cell is blank (or counted by its own open listing rows), not a stale number.
-- One predicate is added to the live definition; the guard accepts only the body from 20261224110000 or this file's own.
-- Reads only: no table, row or grant changes. Contract: supabase/sql/test_market_sources_dealer_live_age.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.market_sources_read_all()'::regprocedure);
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.market_sources_read_all()'::regprocedure);
  v_old constant text := 'WHERE ss.active_listings > 0';
  v_new constant text := E'WHERE ss.active_listings > 0\n      AND ss.calculated_at > now() - interval ''3 days''';
BEGIN
  IF strpos(v_def, v_new) > 0 THEN RETURN; END IF;  -- a second run
  IF v_md5 <> '950331a7fde0d0ed9ebf7394d28dd4f1' THEN
    RAISE EXCEPTION 'market_sources_read_all has drifted (md5 %): rebuild this file on the current body', v_md5;
  END IF;
  EXECUTE replace(v_def, v_old, v_new);
END
$patch$;
COMMIT;
