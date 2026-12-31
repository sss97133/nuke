-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_rocker_floor_pillar_places -f this-file.sql
-- Contract for 20261231215500_rocker_floor_pillar_places.sql: four cited places without a side and one cited state; a name
-- finds its place only as a whole; a name without a source, with a side, or already in use is refused; a retired name is
-- free again; only the service role reads, and nobody but a migration writes.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
-- As production: a new table is open to the API roles until its migration closes it.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', label; END IF; RAISE NOTICE 'ok: %', label; END $$;
CREATE FUNCTION pg_temp.refused(label text, command text, state text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE command; EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = state THEN RAISE NOTICE 'ok: %', label; RETURN; END IF;
    RAISE EXCEPTION 'not ok: % (% %)', label, SQLSTATE, SQLERRM;
  END;
  RAISE EXCEPTION 'not ok: % (it went through)', label;
END $$;

CREATE TABLE public.subject_taxonomy (
  subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), subject_key text NOT NULL UNIQUE, display_name text NOT NULL,
  description text, domain text NOT NULL, category text NOT NULL, position_type text NOT NULL DEFAULT 'fixed', side text,
  vertical_position text, longitudinal_position text, parent_subject_id uuid REFERENCES public.subject_taxonomy(subject_id),
  created_at timestamptz DEFAULT now(), is_active boolean DEFAULT true, citation text, provenance_kind text, provenance_ref text,
  CHECK (provenance_kind IN ('source_document', 'repo_definition', 'live_migration', 'generated', 'unknown')),
  CHECK ((provenance_kind IN ('generated', 'unknown')) = (citation IS NULL)));
INSERT INTO public.subject_taxonomy (subject_key, display_name, domain, category, side, provenance_kind)
VALUES ('door.front.driver', 'Front Driver Door', 'exterior', 'door', 'driver', 'unknown');
CREATE TABLE public.condition_taxonomy (
  descriptor_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_key text NOT NULL UNIQUE, domain text NOT NULL,
  descriptor_type text NOT NULL, display_label text NOT NULL, lifecycle_affinity text[], severity_scale text,
  deprecated_at timestamptz, taxonomy_version text NOT NULL DEFAULT 'v1_2026_03', citation text, provenance_kind text,
  CHECK (length(btrim(citation)) > 0));
CREATE TABLE public.pipeline_registry (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL,
  column_name text, owned_by text NOT NULL, description text, do_not_write_directly boolean, write_via text, UNIQUE (table_name, column_name));
CREATE TABLE public.reference_table_registry (table_name text PRIMARY KEY, status text, kind text, citation_column text);
CREATE FUNCTION public.register_reference_table(p_table text, p_status text, p_kind text, p_citation_column text DEFAULT NULL,
  p_reason text DEFAULT NULL, p_uncited_marker text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.reference_table_registry VALUES (p_table, p_status, p_kind, p_citation_column) ON CONFLICT DO NOTHING $$;

\ir ../migrations/20261231215500_rocker_floor_pillar_places.sql
UPDATE public.subject_taxonomy SET description = 'kept' WHERE subject_key = 'interior.floor';
UPDATE public.condition_taxonomy SET display_label = 'kept';
\ir ../migrations/20261231215500_rocker_floor_pillar_places.sql

SELECT pg_temp.ok('four places are added, once', (SELECT count(*) = 5 FROM public.subject_taxonomy));
SELECT pg_temp.ok('none of them says a side, and each is cited',
  (SELECT bool_and(side IS NULL AND length(citation) > 20 AND is_active) FROM public.subject_taxonomy WHERE subject_key <> 'door.front.driver'));
SELECT pg_temp.ok('a second run keeps a corrected description', (SELECT description = 'kept' FROM public.subject_taxonomy WHERE subject_key = 'interior.floor'));
SELECT pg_temp.ok('one state is added, once, and a corrected label stays',
  (SELECT string_agg(canonical_key || ' ' || descriptor_type || ' ' || severity_scale || ' ' || display_label, ',') = 'exterior.body.panel_replaced state binary kept'
     FROM public.condition_taxonomy WHERE deprecated_at IS NULL AND length(citation) > 20));
SELECT pg_temp.ok('ten names, once', (SELECT count(*) = 10 FROM public.subject_taxonomy_aliases));
SELECT pg_temp.ok('the names are enrolled as a table whose rows must be cited',
  (SELECT status = 'enforced' AND citation_column = 'citation' FROM public.reference_table_registry WHERE table_name = 'subject_taxonomy_aliases')
  AND (SELECT count(*) = 1 FROM public.pipeline_registry WHERE table_name = 'subject_taxonomy_aliases'));

SET ROLE service_role;
SELECT pg_temp.ok('each name finds its place', (SELECT string_agg(coalesce(r.key || '/' || r.via, 'nothing'), ' ' ORDER BY x.n)
  = 'exterior.rocker/alias exterior.rocker/alias interior.floor/alias interior.floor/alias interior.cargo.floor/alias exterior.pillar.front/alias exterior.pillar.front/alias'
  FROM unnest(ARRAY['rocker', '  Rocker-Panel. ', 'Floor pan (inside)', 'FLOOR', 'cargo floor', 'front pillar', 'A-pillar']) WITH ORDINALITY x(label, n)
  LEFT JOIN LATERAL public.map_resolve_key('part', x.label) r ON true));
SELECT pg_temp.ok('a key finds itself', (SELECT key = 'exterior.rocker' AND via = 'key' FROM public.map_resolve_key('part', 'exterior.rocker')));
SELECT pg_temp.ok('part of a phrase is not a name', NOT EXISTS (SELECT 1 FROM
  unnest(ARRAY['maroon rocker panel', 'inner rocker panel', 'rocker arm', 'floor jack', 'two post lift', 'pillar', 'left rocker panel', '', NULL]) label,
  LATERAL public.map_resolve_key('part', label)));
SELECT pg_temp.refused('only parts are resolved', $q$SELECT * FROM public.map_resolve_key('kind', 'rust')$q$, '22023');
SELECT pg_temp.refused('the service role cannot add a name', $q$INSERT INTO public.subject_taxonomy_aliases (alias_key, subject_id, citation) SELECT 'sill', subject_id, 'x' FROM public.subject_taxonomy LIMIT 1$q$, '42501');
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.refused('a visitor cannot read the names', 'SELECT 1 FROM public.subject_taxonomy_aliases', '42501');
SELECT pg_temp.refused('or resolve one', $q$SELECT * FROM public.map_resolve_key('part', 'rocker')$q$, '42501');
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.refused('nor can someone signed in', 'SELECT 1 FROM public.subject_taxonomy_aliases', '42501');
SELECT pg_temp.refused('or resolve one', $q$SELECT * FROM public.map_resolve_key('part', 'rocker')$q$, '42501');
RESET ROLE;

SELECT pg_temp.ok('neither function is open to them', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated']) r,
  unnest(ARRAY['public.map_label_norm(text)', 'public.map_resolve_key(text,text)']) f WHERE has_function_privilege(r, f, 'EXECUTE')));

CREATE FUNCTION pg_temp.name(alias text, place text, source text DEFAULT 'an invented source') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO public.subject_taxonomy_aliases (alias_key, subject_id, citation) VALUES (%L, (SELECT subject_id FROM public.subject_taxonomy WHERE subject_key = %L), %L)', alias, place, source) $$;
SELECT pg_temp.refused('a name is stored the way it is compared', pg_temp.name('Sill Outer', 'exterior.rocker'), '23514');
SELECT pg_temp.refused('an empty name', pg_temp.name('', 'exterior.rocker'), '23514');
SELECT pg_temp.refused('left', pg_temp.name('left rocker', 'exterior.rocker'), '23514');
SELECT pg_temp.refused('rh', pg_temp.name('rocker panel rh', 'exterior.rocker'), '23514');
SELECT pg_temp.refused('no source', pg_temp.name('sill outer', 'exterior.rocker', NULL), '23502');
SELECT pg_temp.refused('no such place', pg_temp.name('sill outer', 'exterior.nowhere'), '23502');
SELECT pg_temp.refused('a name already means another place', pg_temp.name('floor', 'interior.cargo.floor'), '23505');
UPDATE public.subject_taxonomy_aliases SET retired_at = now() WHERE alias_key = 'floor';
SELECT pg_temp.ok('a retired name finds nothing', NOT EXISTS (SELECT 1 FROM public.map_resolve_key('part', 'floor')));
DO $$ BEGIN EXECUTE pg_temp.name('floor', 'interior.cargo.floor'); END $$;
SELECT pg_temp.ok('and is free for another place', (SELECT key = 'interior.cargo.floor' FROM public.map_resolve_key('part', 'floor')));
UPDATE public.subject_taxonomy SET is_active = false WHERE subject_key = 'exterior.pillar.front';
SELECT pg_temp.ok('a place no longer in use is not found by its key or its name', NOT EXISTS (SELECT 1 FROM
  unnest(ARRAY['exterior.pillar.front', 'a pillar']) label, LATERAL public.map_resolve_key('part', label)));

\ir ../rollbacks/20261231215500_rocker_floor_pillar_places_down.sql
SELECT pg_temp.ok('undo leaves the registry as it was', (SELECT count(*) = 1 FROM public.subject_taxonomy)
  AND to_regclass('public.subject_taxonomy_aliases') IS NULL AND to_regprocedure('public.map_resolve_key(text,text)') IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry) AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry));
SELECT pg_temp.ok('and retires the state', (SELECT count(*) = 1 AND bool_and(deprecated_at IS NOT NULL) FROM public.condition_taxonomy));
