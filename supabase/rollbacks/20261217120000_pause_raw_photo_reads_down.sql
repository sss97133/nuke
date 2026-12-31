-- Reverts 20261217120000: both passes read again, with the caps and settings they had.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
update public.image_pipeline_stages s set daily_cap = (c.config_value #>> '{paused,daily_cap}')::int,
    live_min_reserved = (c.config_value #>> '{paused,live_min_reserved}')::int
  from public.platform_config c
 where c.config_value ? 'paused' and c.config_key = 'image_stage_' || s.stage and s.stage in ('deep_reading', 'photo_work');
update public.platform_config set config_value = (config_value - 'paused') || ((config_value -> 'paused') - 'daily_cap' - 'live_min_reserved')
 where config_key in ('image_stage_deep_reading', 'image_stage_photo_work') and config_value ? 'paused';
commit;
