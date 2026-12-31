-- vehicle_field_provenance, vehicle_identifiers, nuke_estimates, analysis_signals: a row is readable where its vehicle is.
--
-- Measured 2026-12-22 on production, over PostgREST with the public key:
--   Each table had one SELECT policy, TO public USING (true). For 100 sampled cars with is_public = false, vehicles
--   returned 0 rows and these returned 91 (provenance), 63 (identifiers), 38 (estimates) and 52 (signals). For the 22
--   private cars tied to a person they returned field values that include plates and a VIN.
--
-- Change:
--   * The open policy on each table is replaced by EXISTS (its vehicle), read under the caller's own row policies on
--     vehicles. vehicles stays the one place that decides who sees a car: a visitor reads rows of public, undeleted,
--     unmerged cars; an owner, uploader or access holder also reads the rows of their private car.
--   * anon and authenticated lose their grants on three views that run as their owner and would skip the policy:
--     vehicle_field_source_map, forensic_evidence_dashboard, identifier_dedup_candidates. No page, function or script
--     names them (git grep; two docs do), and PostgREST served none of them in the 24 h before this was written.
--   * private_row_probes gets one row per table, so private-row-exposure-watch (hourly) fails if one opens again.
--     Provenance is keyed by (vehicle_id, field_name), so its probe samples vehicle_id.
-- Consumers checked: useNukeEstimate, profileStatsService and useAnalysisSignals read by vehicle_id for a car on screen;
--   edge functions use the service role and SECURITY DEFINER readers run as the table owner, so neither is bound.
-- Cost, EXPLAIN ANALYZE as anon for one car: 3.6, 12.7, 2.1 and 5.6 ms.
-- Unchanged: every write policy, every table grant, every row. Not covered: the matviews mv_finds and
--   vehicle_valuation_feed, which hold copies of estimates, and vehicle_events.
-- Contract: supabase/sql/test_vehicle_side_table_select_policies.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DROP POLICY IF EXISTS "Anyone can view provenance" ON public.vehicle_field_provenance;
DROP POLICY IF EXISTS vehicle_field_provenance_select ON public.vehicle_field_provenance;
CREATE POLICY vehicle_field_provenance_select ON public.vehicle_field_provenance FOR SELECT
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_field_provenance.vehicle_id));

DROP POLICY IF EXISTS vehicle_identifiers_read ON public.vehicle_identifiers;
CREATE POLICY vehicle_identifiers_read ON public.vehicle_identifiers FOR SELECT
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_identifiers.vehicle_id));

DROP POLICY IF EXISTS nuke_estimates_read ON public.nuke_estimates;
CREATE POLICY nuke_estimates_read ON public.nuke_estimates FOR SELECT
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = nuke_estimates.vehicle_id));

DROP POLICY IF EXISTS analysis_signals_read ON public.analysis_signals;
CREATE POLICY analysis_signals_read ON public.analysis_signals FOR SELECT
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = analysis_signals.vehicle_id));

REVOKE ALL ON public.vehicle_field_source_map, public.forensic_evidence_dashboard, public.identifier_dedup_candidates
  FROM PUBLIC, anon, authenticated;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_policy p
             WHERE p.polrelid IN ('public.vehicle_field_provenance'::regclass, 'public.vehicle_identifiers'::regclass,
                                  'public.nuke_estimates'::regclass, 'public.analysis_signals'::regclass)
               AND p.polcmd IN ('r', '*') AND pg_get_expr(p.polqual, p.polrelid) = 'true'
               AND NOT p.polroles @> ARRAY['service_role'::regrole::oid]) THEN
    RAISE EXCEPTION 'an open SELECT policy is left on a vehicle side table';
  END IF;
END $$;

DO $w$ BEGIN
  IF to_regclass('public.private_row_probes') IS NOT NULL THEN
    INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note)
    VALUES (32, 'vehicle_field_provenance', 'vehicle_id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'field provenance of private, deleted or merged cars: none readable outside their insiders (20261223040000)'),
           (33, 'vehicle_identifiers', 'id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'identifiers of private, deleted or merged cars: none readable outside their insiders (20261223040000)'),
           (34, 'nuke_estimates', 'id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'estimates of private, deleted or merged cars: none readable outside their insiders (20261223040000)'),
           (35, 'analysis_signals', 'id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'analysis signals of private, deleted or merged cars: none readable outside their insiders (20261223040000)')
    ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;
    IF (SELECT count(*) FROM public.private_row_probes
         WHERE active AND reader = '' AND subject_kind = 'vehicle' AND subject_column = 'vehicle_id' AND sample_filter IS NULL
           AND relation IN ('vehicle_field_provenance', 'vehicle_identifiers', 'nuke_estimates', 'analysis_signals')) <> 4 THEN
      RAISE EXCEPTION 'private_row_probes already holds a probe for these tables with another filter or inactive; review';
    END IF;
  END IF;
END $w$;

COMMIT;
