-- Undo 20261231082000_hagerty_live_board. The rows already read stay in monitored_auctions and vehicles.
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname IN ('sync-live-hagerty', 'sync-live-hagerty-check');
UPDATE public.live_board_houses SET enabled = false, note = 'reader switched off by rollback 20261231082000' WHERE house = 'hagerty-marketplace';
