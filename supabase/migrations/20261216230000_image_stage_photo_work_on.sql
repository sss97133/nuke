-- Turns on the photo_work stage (20261216223000) for the account the image reconciler already serves. Owner approval
-- 2026-12-16: up to 60 reads a day on the existing subscription, no API spend. The cap is image_pipeline_stages.daily_cap.
-- Off again: supabase/rollbacks/20261216230000_image_stage_photo_work_on_down.sql.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
do $on$
declare who jsonb;
begin
  select config_value -> 'user_ids' into who from public.platform_config where config_key = 'image_stage_reconciler';
  if jsonb_typeof(who) is distinct from 'array' or jsonb_array_length(who) <> 1 then
    raise exception 'image_stage_reconciler does not name exactly one account';
  end if;
  if (select daily_cap from public.image_pipeline_stages where stage = 'photo_work') is distinct from 60 then
    raise exception 'photo_work is missing or its daily cap is not 60';
  end if;
  update public.platform_config set config_value = config_value || jsonb_build_object('enabled', true, 'user_ids', who)
   where config_key = 'image_stage_photo_work';
  if not found then raise exception 'image_stage_photo_work has no config row'; end if;
end $on$;
commit;
