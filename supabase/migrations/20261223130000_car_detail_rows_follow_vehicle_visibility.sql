-- Three per-car tables were readable by anyone for every car: description_discoveries (what a model read in a listing),
-- vehicle_intelligence (owner counts, modifications, service history) and vehicle_card_numbers (card number per car).
-- Their read policies were USING (true). Live, 2026-12-22, rows of private cars: 464 of 8,000, 121 of 8,000 and 193 of
-- 6,851 sampled.
--
-- What changes: a row is readable when its car is. The lookup runs under the policies on vehicles, so a visitor reads
-- public cars (merged ones included), a tied user also reads their own private cars and service_role reads everything.
-- private_row_probes gets the three tables, so private-row-exposure-watch (hourly) fails if one reopens.
-- Readers checked: vehicle_card_face_live, vehicle_card_face_fold_compute, popup_vehicle_intel (all read vehicles
-- first), listing_work_plan_read (owner-run, refuses a private car), the web vehicle popup and the iOS card (by car).
-- Tables touched: the three (policy only) and private_row_probes (three rows).
-- Contract: supabase/sql/test_car_detail_rows_follow_vehicle_visibility.sql
DO $g$
DECLARE bad text;
BEGIN
  SELECT string_agg(e.t || '.' || e.p, ', ') INTO bad
    FROM (VALUES ('description_discoveries', 'discovery_select'), ('vehicle_intelligence', 'vehicle_intelligence_select'),
                 ('vehicle_card_numbers', 'vehicle_card_numbers_read')) e(t, p)
   WHERE NOT EXISTS (SELECT 1 FROM pg_policies x WHERE x.schemaname = 'public' AND x.tablename = e.t AND x.policyname = e.p
                        AND x.cmd = 'SELECT' AND x.permissive = 'PERMISSIVE' AND (x.qual = 'true' OR x.qual LIKE '%FROM vehicles v%'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'read policy is not the one this migration was written for: %', bad; END IF;
  SELECT string_agg(x.tablename || '.' || x.policyname, ', ') INTO bad FROM pg_policies x
   WHERE x.schemaname = 'public' AND x.tablename IN ('description_discoveries', 'vehicle_intelligence', 'vehicle_card_numbers')
     AND x.permissive = 'PERMISSIVE' AND x.cmd IN ('SELECT', 'ALL')
     AND x.policyname NOT IN ('discovery_select', 'vehicle_intelligence_select', 'vehicle_card_numbers_read',
                              'discovery_service', 'vehicle_intelligence_service');
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'another read policy would keep rows open: %', bad; END IF;
END $g$;

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter)
SELECT r.rank, r.relation, r.row_key, 'vehicle', 'vehicle_id', 'profile-backfill',
       'rows of private cars, or of deleted cars with no keeper: none readable outside their insiders; merged public cars stay readable, as on vehicles (20261223130000)',
       'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)'
  FROM (VALUES (43, 'description_discoveries', 'id'), (44, 'vehicle_intelligence', 'id'),
               (45, 'vehicle_card_numbers', 'vehicle_id')) r(rank, relation, row_key)
ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;

ALTER POLICY discovery_select ON public.description_discoveries
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = description_discoveries.vehicle_id));
ALTER POLICY vehicle_intelligence_select ON public.vehicle_intelligence
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_intelligence.vehicle_id));
ALTER POLICY vehicle_card_numbers_read ON public.vehicle_card_numbers
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_card_numbers.vehicle_id));

COMMIT;
