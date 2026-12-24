-- private_row_probes: five probes stop counting merged public cars as private.
--
-- These four tables and v_vehicle_canonical defer to the policies on vehicles, and vehicle_publicly_readable() keeps a
-- public car readable after it is merged, so an old link still resolves. The watch's vehicle test is narrower
-- (is_public AND deleted_at IS NULL), and a merge sets deleted_at. So once merges of public cars land in the sample the
-- watch reports an exposure that is not one: 2026-12-23 02:15Z, vehicle_field_provenance, 2 of 10 sampled keys.
-- Measured then: 23 readable rows, all on 102 public cars merged that hour; 0 rows on 122 private cars.
--
-- Changes: private_row_probes.sample_filter and note on ranks 32-35 and 39. No policy, grant or testimony row changes.
-- A private car, a deleted car with no keeper, and a merged car that was never public are still sampled and still fail.
-- Contract: supabase/sql/test_vehicle_side_table_select_policies.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $w$ BEGIN
  IF to_regclass('public.private_row_probes') IS NOT NULL THEN
    UPDATE public.private_row_probes p
       SET sample_filter = format('NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.%I AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)', p.subject_column),
           note = 'rows of private cars, or of deleted cars with no keeper: none readable outside their insiders; merged public cars stay readable, as on vehicles (20261223090000)'
     WHERE p.subject_kind = 'vehicle' AND p.reader = ''
       AND p.relation IN ('vehicle_field_provenance', 'vehicle_identifiers', 'nuke_estimates', 'analysis_signals',
                          'v_vehicle_canonical');
  END IF;
END $w$;

COMMIT;
