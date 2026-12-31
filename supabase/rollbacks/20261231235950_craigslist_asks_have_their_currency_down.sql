-- Undo of 20261231235950. The count is closed, not deleted: its daily readings point at it.
SET lock_timeout = '5s';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'Closed by the undo of 20261231235950.'
 WHERE key = 'craigslist-asks-have-a-currency' AND closed_at IS NULL;
UPDATE public.job_registry SET purpose = 'Calls the poll-listing-feeds edge function over net.http_post on schedule */5 * * * *.'
 WHERE jobname = 'poll-craigslist';
