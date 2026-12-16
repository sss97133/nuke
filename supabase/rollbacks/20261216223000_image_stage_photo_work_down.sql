-- Reverts 20261216223000: the stage row, its config, its functions and the two patched bodies. Readings already landed stay.
-- It also removes this stage's receipts, which hold what its reads spent. Spend already filed by file_stage_receipt_usage stays.
-- Copy the receipts first if the per-photo record matters.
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
  d := pg_get_functiondef('public.assay_photo_reading_flow(boolean)'::regprocedure);
  n := replace(d, $a$FOR v_rs IN SELECT s.stage, s.live_daily_cap, CASE WHEN s.applies_when = 'own_recent_photo' THEN coalesce((SELECT pc.config_value -> 'enabled' = 'true'::jsonb FROM platform_config pc WHERE pc.config_key = 'image_stage_photo_work'), false) ELSE v_scope_on END AS in_scope FROM image_pipeline_stages s WHERE s.applies_when IN ('filed_for_reading', 'deep_reading_landed', 'own_recent_photo') ORDER BY s.stage LOOP$a$,
    $b$FOR v_rs IN SELECT s.stage, s.live_daily_cap FROM image_pipeline_stages s WHERE s.applies_when IN ('filed_for_reading', 'deep_reading_landed') ORDER BY s.stage LOOP$b$);
  if n = d then raise exception 'assay_photo_reading_flow: fragment not found'; end if;
  execute replace(n, 'IF v_stage_on AND v_rs.in_scope AND v_rs_', 'IF v_stage_on AND v_scope_on AND v_rs_');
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
