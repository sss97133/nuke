-- Down for 20261209284000_no_sale_price_clear.sql. Run no_sale_price_clear_revert_v1(run_id) for each run first
-- if the cleared prices should come back. Keeps run/backup tables (receipts are history).
BEGIN;
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'no-sale-price-clear-drain';
DROP FUNCTION IF EXISTS public.no_sale_price_clear_drain_v1(integer);
DROP FUNCTION IF EXISTS public.no_sale_price_clear_v1(boolean, integer, text);
DROP FUNCTION IF EXISTS public.no_sale_price_clear_revert_v1(text);
DELETE FROM public.producer_drain_control WHERE job_name = 'no-sale-price-clear-drain';
COMMIT;
