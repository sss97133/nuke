-- Reverts 20261216223000: the stage row, its config, its functions and the two patched bodies. Readings already landed stay.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
select pg_advisory_xact_lock(hashtextextended('reconcile_image_stages', 0));
do $patch$
declare d text; n text;
begin
  d := pg_get_functiondef('public.image_stage_gaps(uuid[])'::regprocedure);
  n := regexp_replace(d, E'\\n         -- the work reading of an arriving photo \\(20261216223000\\).*?= s\\.contract\\)\\)\\)\\n', E')\n');
  execute n;
  d := pg_get_functiondef('public.image_stage_stage_room(text)'::regprocedure);
  n := regexp_replace(d, E'\\n              when s\\.applies_when = ''own_recent_photo'' then\\n[^\\n]*\\n', E' end\n');
  execute n;
  if (select md5(prosrc) from pg_proc where oid = 'public.image_stage_gaps(uuid[])'::regprocedure) <> '5ee011592525127e50e4defbbdb77bd1'
     or (select md5(prosrc) from pg_proc where oid = 'public.image_stage_stage_room(text)'::regprocedure) <> 'f30e9a645ef8c41095bae9bc1142e584' then
    raise exception 'the reverted bodies are not the ones 20261216223000 found';
  end if;
end $patch$;
drop function public.photo_work_arrivals(uuid, timestamptz, timestamptz);
drop function public.image_stage_work_block(jsonb, uuid, text, boolean, boolean, boolean, boolean, boolean, text, text, text, timestamptz, timestamptz);
delete from public.image_stage_work where stage = 'photo_work';
delete from public.image_stage_receipts where stage = 'photo_work';
delete from public.image_pipeline_stages where stage = 'photo_work';
delete from public.platform_config where config_key = 'image_stage_photo_work';
alter table public.image_pipeline_stages drop constraint image_pipeline_stages_applies_when_check;
alter table public.image_pipeline_stages add constraint image_pipeline_stages_applies_when_check
  check (applies_when in ('always', 'document_like', 'filed_for_reading', 'deep_reading_landed'));
commit;
