-- Undo of 20261230223700_contact_points.sql. Listings and comments are not touched: contact_points is read out of them, and applying the file again reads it
-- again. The day's readings of the check stay; its row is closed. The two types stay, marked deprecated; their label goes with the column.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $job$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'contact-points-fill') THEN PERFORM cron.unschedule('contact-points-fill'); END IF;
  UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') - 'contact-points-fill')
   WHERE config_key = 'auction_close_yield' AND (config_value -> 'jobs') ? 'contact-points-fill';
END $job$;
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'ads-and-comments-read-for-contacts' AND closed_at IS NULL;
DELETE FROM public.private_row_probes WHERE relation = 'contact_points';

CREATE OR REPLACE FUNCTION pg_temp.contact_points_detach(p_table text) RETURNS void
LANGUAGE plpgsql AS $f$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      EXECUTE format('LOCK TABLE public.%I IN ACCESS EXCLUSIVE MODE', p_table);
      EXECUTE format('DROP TRIGGER IF EXISTS trg_zz_contact_points_insert ON public.%I', p_table);
      EXECUTE format('DROP TRIGGER IF EXISTS trg_zz_contact_points_update ON public.%I', p_table);
      EXECUTE format('DROP TRIGGER IF EXISTS trg_zz_contact_points_description ON public.%I', p_table);
      EXECUTE format('DROP TRIGGER IF EXISTS trg_zz_contact_points_filed ON public.%I', p_table);
      IF to_regclass('public.contact_points') IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.contact_points DROP CONSTRAINT IF EXISTS %I', CASE p_table WHEN 'vehicles' THEN 'contact_points_vehicle_id_fkey'
          WHEN 'vehicle_observations' THEN 'contact_points_observation_id_fkey' ELSE 'contact_points_comment_id_fkey' END);
      END IF;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $f$;
SELECT pg_temp.contact_points_detach('auction_comments');
SELECT pg_temp.contact_points_detach('user_vehicle_discoveries');
SELECT pg_temp.contact_points_detach('vehicle_observations');
SELECT pg_temp.contact_points_detach('vehicles');

DROP FUNCTION IF EXISTS public.vehicle_contact_points(uuid);
DROP FUNCTION IF EXISTS public.contact_points_fill_tick(text, integer, integer);
DROP FUNCTION IF EXISTS public.trg_contact_points();
DROP FUNCTION IF EXISTS public.contact_points_land(text, uuid[]);
DROP FUNCTION IF EXISTS public.contact_points_landing(uuid, text);
DROP FUNCTION IF EXISTS public.listing_labels_text(jsonb, jsonb);
DROP FUNCTION IF EXISTS public.contact_points_in(text);
DROP FUNCTION IF EXISTS public.may_hold_contact(text);
DROP TABLE IF EXISTS public.contact_points_fill;
DROP TABLE IF EXISTS public.contact_points;
DROP FUNCTION IF EXISTS public.is_public_page(text);
-- The two types stay with their proposals, marked deprecated. vehicle_observations.property_id cites this table and has no index, so deleting a type reads all of
-- vehicle_observations.
UPDATE public.observation_properties SET namespace = 'deprecated', deprecated_at = now() WHERE property_key IN ('contact_phone', 'contact_email') AND namespace <> 'deprecated';
DO $label$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.observation_properties DROP COLUMN IF EXISTS visibility;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $label$;
NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
RESET statement_timeout;
