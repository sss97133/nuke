begin;
set local lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.nuke_estimate_current_many(uuid[]);
commit;
