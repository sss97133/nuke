-- Rollback for 20261205150000_nameplate_assets.sql
-- Drops the nameplate_assets library and its Storage bucket.
-- Run only while no resolution fold depends on the table (the fold
-- ships in a later migration; roll that back first if it has landed).
-- The bucket delete refuses while objects remain in it: empty the
-- bucket first if any artwork has been seeded.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

drop policy if exists nameplate_assets_read on public.nameplate_assets;
drop table if exists public.nameplate_assets;
delete from storage.buckets where id = 'nameplates';

commit;
