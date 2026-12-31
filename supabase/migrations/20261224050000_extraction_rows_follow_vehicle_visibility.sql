-- extraction_metadata (what each parser read from a listing: field, value, source page; ~7.8M rows) was readable by
-- anyone for every car: its read policy was USING (true). Live, 2026-12-23, of 3,000 rows sampled 64 belong to cars that
-- are not public and 77 to deleted cars with no keeper. The view low_confidence_extractions ran as its owner, so it
-- showed the same rows whatever the policy said.
--
-- What changes: a row is readable when its car is. The lookup runs under the policies on vehicles, so a visitor reads
-- public cars (merged ones included), a tied user also reads their own private cars and service_role reads everything.
-- low_confidence_extractions runs as its caller. anon and authenticated lose write grants no policy ever let them use.
-- private_row_probes gets the table, so private-row-exposure-watch (hourly) fails if it reopens.
-- Text is not masked here: 0 of 1,314 sampled descriptions held a phone number or an e-mail address (control matched).
-- Readers checked: the web deal read (useDealRead.ts, by car id), get_extraction_history (runs as its caller); the edge
-- functions that read and write it use the service key. data_truth_audit_report is not readable by either role.
-- Tables touched: extraction_metadata (policy and grants only) and private_row_probes (one row).
-- Contract: supabase/sql/test_extraction_rows_follow_vehicle_visibility.sql
DO $g$
DECLARE bad text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies x WHERE x.schemaname = 'public' AND x.tablename = 'extraction_metadata'
                    AND x.policyname = 'Anyone can view extraction metadata' AND x.cmd = 'SELECT'
                    AND x.permissive = 'PERMISSIVE' AND (x.qual = 'true' OR x.qual LIKE '%FROM vehicles v%')) THEN
    RAISE EXCEPTION 'read policy is not the one this migration was written for';
  END IF;
  SELECT string_agg(x.policyname, ', ') INTO bad FROM pg_policies x
   WHERE x.schemaname = 'public' AND x.tablename = 'extraction_metadata' AND x.permissive = 'PERMISSIVE'
     AND x.cmd IN ('SELECT', 'ALL') AND x.policyname <> 'Anyone can view extraction metadata'
     AND x.roles <> '{service_role}';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'another read policy would keep rows open: %', bad; END IF;
END $g$;

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter)
VALUES (46, 'extraction_metadata', 'id', 'vehicle', 'vehicle_id', 'profile-backfill',
        'rows of private cars, or of deleted cars with no keeper: none readable outside their insiders; merged public cars stay readable, as on vehicles (20261224050000)',
        'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)')
ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;

ALTER VIEW public.low_confidence_extractions SET (security_invoker = true);
ALTER POLICY "Anyone can view extraction metadata" ON public.extraction_metadata
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = extraction_metadata.vehicle_id));
REVOKE INSERT, UPDATE, DELETE ON public.extraction_metadata FROM anon, authenticated;

COMMIT;
