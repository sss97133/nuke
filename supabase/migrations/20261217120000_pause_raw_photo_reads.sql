-- Pauses the two photo passes that read a photo with no context: deep_reading and photo_work.
-- Owner, 2026-12-17: an image cannot be looked at raw, it has to inherit layers of context. Both prompts are fixed text plus
-- pixels; neither receives the car, the day's work, its work orders or what earlier photos showed (docs/ledger/theory/data-machine.md,
-- "Image analysis is the model asking"). Measured over 30 days: 1,345 deep reads, 87.0M tokens on the owner's plan.
-- Still running: the first read, and keyed_values, which keys readings already stored and calls no model.
-- Nothing is deleted. Prior values are kept in the config rows. Revert: supabase/rollbacks/20261217120000_pause_raw_photo_reads_down.sql.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
do $pause$
begin
  update public.platform_config set config_value = config_value || jsonb_build_object('max_open', 0,
      'paused', jsonb_build_object('max_open', config_value -> 'max_open',
        'daily_cap', (select s.daily_cap from public.image_pipeline_stages s where s.stage = 'deep_reading'),
        'live_min_reserved', (select s.live_min_reserved from public.image_pipeline_stages s where s.stage = 'deep_reading')))
   where config_key = 'image_stage_deep_reading' and not config_value ? 'paused';
  if not found then raise exception 'image_stage_deep_reading is missing or already paused'; end if;
  update public.platform_config set config_value = config_value || jsonb_build_object('enabled', false,
      'paused', jsonb_build_object('enabled', config_value -> 'enabled',
        'daily_cap', (select s.daily_cap from public.image_pipeline_stages s where s.stage = 'photo_work'),
        'live_min_reserved', (select s.live_min_reserved from public.image_pipeline_stages s where s.stage = 'photo_work')))
   where config_key = 'image_stage_photo_work' and not config_value ? 'paused';
  if not found then raise exception 'image_stage_photo_work is missing or already paused'; end if;
  update public.image_pipeline_stages set daily_cap = 0, live_min_reserved = 0 where stage in ('deep_reading', 'photo_work');
  -- waiting items leave the queue; the photo stays a gap and is queued again when its stage is back
  update public.image_stage_work set status = 'dropped', finished_at = now(), lease_until = null
   where stage in ('deep_reading', 'photo_work') and status = 'queued';
end $pause$;
commit;
