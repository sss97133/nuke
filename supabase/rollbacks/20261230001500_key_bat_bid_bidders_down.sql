-- Reverse 20261230001500_key_bat_bid_bidders. Keys already set name the right bidder and stay; the sweep cursor row goes
-- with the sweep. New bids then arrive keyed only when the writer passes the key, as before.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SELECT cron.unschedule('key-bat-bid-bidders') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'key-bat-bid-bidders');
UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') - 'key-bat-bid-bidders')
 WHERE config_key = 'auction_close_yield' AND (config_value -> 'jobs') ? 'key-bat-bid-bidders';
DROP TRIGGER IF EXISTS trg_key_bat_bid_bidder ON public.bat_bids;
DROP FUNCTION IF EXISTS public.key_bat_bid_bidders_tick(integer, integer, interval);
DROP FUNCTION IF EXISTS public.key_bat_bid_bidder_on_insert();
DROP FUNCTION IF EXISTS public.bat_handle_names_a_bidder(text);
DELETE FROM public.standing_sweep_cursors WHERE sweep = 'key-bat-bid-bidders';
DELETE FROM public.pipeline_registry WHERE table_name = 'bat_bids' AND column_name = 'external_identity_id';
COMMIT;
