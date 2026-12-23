-- Puts back the open policies and view grants that 20261223040000_vehicle_side_table_select_policies.sql replaced.
BEGIN;
SET LOCAL lock_timeout = '3s';
DROP POLICY IF EXISTS vehicle_field_provenance_select ON public.vehicle_field_provenance;
CREATE POLICY "Anyone can view provenance" ON public.vehicle_field_provenance FOR SELECT USING (true);
ALTER POLICY vehicle_identifiers_read ON public.vehicle_identifiers USING (true);
ALTER POLICY nuke_estimates_read ON public.nuke_estimates USING (true);
ALTER POLICY analysis_signals_read ON public.analysis_signals USING (true);
GRANT SELECT ON public.vehicle_field_source_map, public.forensic_evidence_dashboard, public.identifier_dedup_candidates
  TO anon, authenticated;
-- the watch would report the open tables every hour
UPDATE public.private_row_probes SET active = false
 WHERE relation IN ('vehicle_field_provenance', 'vehicle_identifiers', 'nuke_estimates', 'analysis_signals') AND reader = '';
COMMIT;
