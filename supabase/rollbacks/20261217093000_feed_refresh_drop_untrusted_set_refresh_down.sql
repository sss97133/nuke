-- Reverts 20261217093000: puts "SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT;" back before
-- "SET work_mem" on the refresh-feed-mv command, where it was. Only meaningful while
-- vehicle_sale_price_untrusted_ids reads vehicle_sale_price_untrusted_id_set; after the fold switch the call raises.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

DO $rb$
DECLARE v_cmd text;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT command INTO v_cmd FROM cron.job WHERE jobname = 'refresh-feed-mv';
  IF v_cmd IS NOT NULL AND v_cmd NOT LIKE '%sale_price_untrusted_id_set_refresh%' AND v_cmd LIKE '%SET work_mem = ''256MB'';%' THEN
    PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'refresh-feed-mv'),
      command := replace(v_cmd, 'SET work_mem = ''256MB'';', 'SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT; SET work_mem = ''256MB'';'));
  END IF;
END
$rb$;
