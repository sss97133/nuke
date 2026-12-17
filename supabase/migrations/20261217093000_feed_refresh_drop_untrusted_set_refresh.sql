-- refresh-feed-mv (cron 447): drop the stale sale_price_untrusted_id_set_refresh() call after the trust fold switch.
--
-- WHY. The sale-price trust drain switched vehicle_sale_price_untrusted_ids to the stored fold
-- vehicle_sale_price_trust at 2026-12-17 05:02:16 AST, and removed the three planner switches from cron 447 as
-- designed. It left "SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT;" on the command.
-- sale_price_untrusted_id_set_refresh() raises on purpose once vehicle_sale_price_untrusted_ids no longer reads
-- vehicle_sale_price_untrusted_id_set ("move the new rule into vehicle_sale_price_untrusted_ids_live and point the
-- view back at the set"). A rolled-back prod call at 05:05 AST raised exactly that. So the next 447 run, 08:20 AST,
-- would fail before REFRESH MATERIALIZED VIEW and leave vehicle_valuation_feed stale. The set is no longer read by
-- the feed, so the call is removed rather than the guard weakened.
-- WHAT. Removes that prefix from the refresh-feed-mv command if present. Idempotent. Nothing else changes.
-- Revert: supabase/rollbacks/20261217093000_feed_refresh_drop_untrusted_set_refresh_down.sql
SET lock_timeout = '20s';
SET statement_timeout = '30s';

DO $mig$
DECLARE v_cmd text;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT command INTO v_cmd FROM cron.job WHERE jobname = 'refresh-feed-mv';
  IF v_cmd LIKE '%SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT;%' THEN
    PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'refresh-feed-mv'),
      command := replace(v_cmd, 'SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT; ', ''));
  END IF;
END
$mig$;
