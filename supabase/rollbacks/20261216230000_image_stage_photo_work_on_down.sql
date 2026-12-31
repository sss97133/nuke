-- Switches photo_work off. Queued items are dropped by the reconciler; readings already landed stay.
update public.platform_config set config_value = config_value || '{"enabled": false}'::jsonb where config_key = 'image_stage_photo_work';
