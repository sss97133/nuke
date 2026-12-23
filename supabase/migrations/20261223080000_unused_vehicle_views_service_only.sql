-- Vehicle views that run as their owner stop answering the public key with private cars.
--
-- Fourteen relations below are two materialized views and twelve owner-run views over vehicles, vehicle_events and
-- their side tables. Neither kind applies row-level security for the caller, so each returned private cars. Measured
-- 2026-12-22 with the public key on 122 is_public = false cars: vehicles 0 rows; vehicle_search 122 cars (VIN, prices),
-- vehicle_display_names, vehicle_full_name, vehicle_image_coverage and v_vehicle_intelligence_full 122 each,
-- vehicle_latest_event 93, v_vehicle_canonical 88 (VIN), clean_vehicle_prices 72, mv_vehicle_county 38,
-- shadow_sale_prices 16, auction_pricing_dashboard 13, v_valuation_accuracy 7, vehicle_nhtsa_comparison 2;
-- vehicle_evidence_decode_conflict timed out, and has the same shape.
--
-- What changes:
--   * thirteen of them lose every grant to PUBLIC, anon and authenticated; service_role keeps its grants.
--   * v_vehicle_canonical runs as its caller (security_invoker), so vehicles' own policies apply. It keeps its readers:
--     24 h of edge logs show a script reading it with the public key.
-- Consumers checked 2026-12-22: no web, iOS or edge-function source names the thirteen as a relation, no cron job does,
--   the database functions that read them are SECURITY DEFINER, not granted to anon, or called only by operator scripts.
-- Not here, because something public reads them: vehicle_event_summary (the signed-in garage) and
--   vehicle_event_comp_exclusions (vehicle_sale_price_untrusted, used by the price popups).
-- Unchanged: every row, every view body, every refresh job.
-- Contract: supabase/sql/test_unused_vehicle_views_service_only.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

REVOKE ALL ON
  public.clean_vehicle_prices, public.mv_vehicle_county,
  public.auction_pricing_dashboard, public.shadow_sale_prices, public.v_valuation_accuracy,
  public.v_vehicle_intelligence_full, public.vehicle_display_names, public.vehicle_full_name,
  public.vehicle_image_coverage, public.vehicle_latest_event, public.vehicle_nhtsa_comparison,
  public.vehicle_search, public.vehicle_evidence_decode_conflict
  FROM PUBLIC, anon, authenticated;

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.v_vehicle_canonical FROM PUBLIC, anon, authenticated;
ALTER VIEW public.v_vehicle_canonical SET (security_invoker = true);

DO $w$
BEGIN
  IF to_regclass('public.private_row_probes') IS NOT NULL THEN
    INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note)
    VALUES (38, 'clean_vehicle_prices', 'vehicle_id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'a matview over all cars, service-only; its private cars must not answer the public key (20261223080000)'),
           (39, 'v_vehicle_canonical', 'id', 'vehicle', 'id', 'profile-backfill',
            'runs as its caller so the vehicles policies apply; private cars must not answer (20261223080000)')
    ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;
  END IF;
END $w$;

COMMIT;
