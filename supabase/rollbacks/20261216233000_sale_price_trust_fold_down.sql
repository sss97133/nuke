-- Revert 20261216233000_sale_price_trust_fold.
-- Restores vehicle_sale_price_untrusted_ids to the live rule (vehicle_sale_price_untrusted_ids_live, the rule text),
-- restores cron 447's command if the drain changed it, unschedules sale-price-trust-drain, drops the triggers,
-- functions and tables. The three materialized views that read the view are untouched (same name and column).
SET lock_timeout = '20s';
SET statement_timeout = '60s';
BEGIN;
DO $v$
BEGIN
  IF to_regclass('public.vehicle_sale_price_untrusted_ids_live') IS NOT NULL
     AND pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass) ~ 'vehicle_sale_price_trust' THEN
    EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS SELECT vehicle_id FROM public.vehicle_sale_price_untrusted_ids_live';
    COMMENT ON VIEW public.vehicle_sale_price_untrusted_ids IS
      'Set-based equivalent of vehicle_sale_price_untrusted(id, sale_price) for bulk and matview readers (no per-row lookups): every clause of the function, including low-trust writers (vehicle_event_trust) and no-sale outcomes. Contract: supabase/sql/test_sale_price_untrusted_ids_equivalence.sql.';
  END IF;
END
$v$;
DO $cron$
DECLARE v_before text;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  IF to_regclass('public.vehicle_sale_price_trust_state') IS NOT NULL THEN
    SELECT cron_before INTO v_before FROM public.vehicle_sale_price_trust_state WHERE id;
    IF v_before IS NOT NULL THEN
      PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'refresh-feed-mv'), command := v_before);
    END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'sale-price-trust-drain') THEN
    PERFORM cron.unschedule('sale-price-trust-drain');
  END IF;
END
$cron$;
DO $trg$
DECLARE t text; tb text;
BEGIN
  FOREACH tb IN ARRAY ARRAY['vehicle_events', 'vehicles', 'vehicle_sale_price_untrusted_marks', 'vehicle_event_trust', 'record_quarantine', 'vehicle_observations'] LOOP
    IF to_regclass('public.' || tb) IS NULL THEN CONTINUE; END IF;
    FOREACH t IN ARRAY ARRAY['events', 'vehicles', 'marks', 'trust', 'quarantine', 'obs'] LOOP
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_%s_%s ON public.%I', t, 'insert', tb);
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_%s_%s ON public.%I', t, 'update', tb);
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_%s_%s ON public.%I', t, 'delete', tb);
    END LOOP;
  END LOOP;
END
$trg$;
DROP FUNCTION IF EXISTS public.sale_price_trust_drain(integer, integer);
DROP FUNCTION IF EXISTS public.sale_price_trust_dirty_events();
DROP FUNCTION IF EXISTS public.sale_price_trust_dirty_vehicles();
DROP FUNCTION IF EXISTS public.sale_price_trust_dirty_event_refs();
DROP FUNCTION IF EXISTS public.sale_price_trust_dirty_marks();
DROP FUNCTION IF EXISTS public.sale_price_trust_dirty_observations();
DROP FUNCTION IF EXISTS public.sale_price_trust_enqueue(uuid[]);
DROP FUNCTION IF EXISTS public.sale_price_trust_eval(uuid);
DROP TABLE IF EXISTS public.vehicle_sale_price_trust_state;
DROP TABLE IF EXISTS public.vehicle_sale_price_trust_dirty;
DROP TABLE IF EXISTS public.vehicle_sale_price_trust;
COMMIT;
