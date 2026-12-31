-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_vehicle_side_table_select_policies.sql
-- Proves 20261223040000_vehicle_side_table_select_policies.sql: a visitor and a stranger read rows of the public car
-- and of the public car merged into it (not the private or deleted one), as on vehicles; a tied viewer also reads its private car's rows; service_role and a
-- SECURITY DEFINER reader read all; the three owner-run views refuse visitors; the revert restores the open reads.
-- Fixture cars: A public, B private, C public but deleted; D (public, merged into A, so deleted_at is set) is added here.
\ir fixtures/photo_reading_select_base.sql

-- production's read policies on vehicles, 2026-12-22 (the fixture carries an older form)
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS merged_into_vehicle_id uuid;
GRANT SELECT (merged_into_vehicle_id) ON public.vehicles TO anon, authenticated;
CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable(p boolean, d timestamptz, m uuid) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT coalesce(p, false) AND (d IS NULL OR m IS NOT NULL) $$;
DROP POLICY vehicles_public_select ON public.vehicles;
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT
  USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR auth.role() = 'service_role');
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id)
  VALUES ('d0000000-0000-0000-0000-00000000000d', true, now(), 'a0000000-0000-0000-0000-00000000000a');

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_field_provenance','vehicle_identifiers','nuke_estimates','analysis_signals'] LOOP
    EXECUTE format('CREATE TABLE public.%I (vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), label text)', t);
    EXECUTE format('INSERT INTO public.%I SELECT id, left(id::text, 1) FROM public.vehicles', t);
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO anon, authenticated, service_role', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT USING (true)',
                   CASE t WHEN 'vehicle_field_provenance' THEN 'Anyone can view provenance' ELSE t || '_read' END, t);
  END LOOP;
END $$;
CREATE VIEW public.vehicle_field_source_map AS SELECT * FROM public.vehicle_field_provenance;
CREATE VIEW public.forensic_evidence_dashboard AS SELECT * FROM public.vehicle_field_provenance;
CREATE VIEW public.identifier_dedup_candidates AS SELECT * FROM public.vehicle_identifiers;
GRANT SELECT ON public.vehicle_field_source_map, public.forensic_evidence_dashboard, public.identifier_dedup_candidates
  TO anon, authenticated;

-- the watch's registry, in production's shape
CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  added_at timestamptz NOT NULL DEFAULT now(), reader text NOT NULL DEFAULT '', sample_filter text,
  PRIMARY KEY (relation, subject_kind, subject_column, reader));

-- What the caller reads from each table, in table order: provenance/identifiers/estimates/signals.
CREATE FUNCTION public.t_side() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('/',
    (SELECT coalesce(string_agg(label, '' ORDER BY label), '') FROM public.vehicle_field_provenance),
    (SELECT coalesce(string_agg(label, '' ORDER BY label), '') FROM public.vehicle_identifiers),
    (SELECT coalesce(string_agg(label, '' ORDER BY label), '') FROM public.nuke_estimates),
    (SELECT coalesce(string_agg(label, '' ORDER BY label), '') FROM public.analysis_signals)) $$;
CREATE FUNCTION public.t_side_definer() RETURNS text LANGUAGE sql SECURITY DEFINER AS $$ SELECT public.t_side() $$;
CREATE FUNCTION public.t_refused(q text) RETURNS boolean LANGUAGE plpgsql AS $$
  BEGIN EXECUTE q; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
GRANT EXECUTE ON FUNCTION public.t_side(), public.t_side_definer(), public.t_refused(text) TO anon, authenticated, service_role;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_side() = 'abcd/abcd/abcd/abcd', 'before: anon reads every car''s rows (the defect)');
RESET ROLE;

\ir ../migrations/20261223040000_vehicle_side_table_select_policies.sql
\ir ../migrations/20261223040000_vehicle_side_table_select_policies.sql

SELECT t_assert((SELECT count(*) FROM public.private_row_probes WHERE active) = 4, 'the hourly watch holds one probe per table');

-- 20261223090000: the watch's vehicle test plus the probe's sample_filter picks the private and deleted cars, not the merged one
\ir ../migrations/20261223090000_merged_public_cars_not_private_probes.sql
DO $$ DECLARE p record; got text; BEGIN
  FOR p IN SELECT * FROM public.private_row_probes LOOP
    EXECUTE format('SELECT string_agg(x.label, '''' ORDER BY x.label) FROM public.%I x WHERE NOT EXISTS (SELECT 1 FROM public.vehicles v
      WHERE v.id = x.%I AND v.is_public AND v.deleted_at IS NULL) AND (%s)', p.relation, p.subject_column, coalesce(p.sample_filter, 'true')) INTO got;
    PERFORM t_assert(got = 'bc', p.relation || ': the probe samples the private and deleted cars only, got ' || coalesce(got, 'none'));
  END LOOP;
END $$;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_side() = 'ad/ad/ad/ad', 'anon: the public car and the public car merged into it');
SELECT t_assert(t_side_definer() = 'abcd/abcd/abcd/abcd', 'a SECURITY DEFINER reader is not bound');
SELECT t_assert(t_refused('SELECT 1 FROM public.vehicle_field_source_map') AND t_refused('SELECT 1 FROM public.forensic_evidence_dashboard')
  AND t_refused('SELECT 1 FROM public.identifier_dedup_candidates'), 'anon: the three owner-run views refuse');
SELECT t_assert(t_refused($q$INSERT INTO public.nuke_estimates VALUES ('a0000000-0000-0000-0000-00000000000a', 'x')$q$),
  'anon: still writes nothing');
RESET ROLE;

SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(t_side() = 'ad/ad/ad/ad', 'a signed-in stranger: the same two cars');
SELECT t_assert(t_refused('SELECT 1 FROM public.vehicle_field_source_map'), 'a signed-in stranger: the view refuses');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert((SELECT bool_and(position('b' IN x) > 0) FROM unnest(string_to_array(t_side(), '/')) x),
  'the owner reads the rows of their private car in all four tables');
RESET ROLE;

SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert(t_side() = 'abcd/abcd/abcd/abcd', 'service_role reads every row');
RESET ROLE;

\ir revert_20261223040000_vehicle_side_table_select_policies.sql
SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_side() = 'abcd/abcd/abcd/abcd' AND NOT t_refused('SELECT 1 FROM public.identifier_dedup_candidates'), 'revert: open again');
RESET ROLE;
