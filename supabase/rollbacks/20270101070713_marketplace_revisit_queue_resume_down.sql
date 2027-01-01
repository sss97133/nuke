-- Pauses marketplace-revisit-queue again.
SET lock_timeout = '5s';
SELECT public.job_governor_pause('marketplace-revisit-queue', 'rollback 20270101070713', 'undo of 20270101070713_marketplace_revisit_queue_resume');
