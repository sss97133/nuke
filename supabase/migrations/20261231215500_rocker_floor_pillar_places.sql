-- Places for the rocker, the floor and the front pillar, the names people use for a place, and "a new panel is fitted here".
--
-- Why: a photo claim says which part it saw by key. The panels that rust first had no key, so a claim about a rocker
-- named a part the registry does not know (keyed_claims_by_part answers part_in_registry = false). And rust on a panel
-- could be said while a new panel in its place could not.
--
--   subject_taxonomy           four places. None has a side: the claim says it in part_side, or leaves it out when
--                              nobody said which side it was.
--   subject_taxonomy_aliases   one row per name, one place per name, each with where the name comes from
--   condition_taxonomy         one state, exterior.body.panel_replaced: a new panel stands where the old one was. The same
--                              shape as interior.upholstery.replaced. It says nothing about paint, primer or welds.
--   map_label_norm(label)      how a name is compared: lower case, everything that is not a letter or digit is one space
--   map_resolve_key(part, x)   the place for a key or a name: the key itself, then a name, then nothing
--
-- A name stands for exactly its place and matches as a whole. "maroon rocker panel" resolves to nothing, and so does a
-- name for less than the place ("inner rocker panel"): the reader gets no key and has to ask. Left and right depend on
-- where you stand, so a name that says them is refused.
--
-- The table, both functions and these rules are section 6 of docs/ledger/2026-11-10_image-keys-build-design.md. One
-- difference: what decided a name is its citation, as in every rule table since 20261215204500, so there is no column
-- for the judgment that decided it.
--
-- Touches: four rows added to subject_taxonomy, one to condition_taxonomy, one new table, two new functions. No claim is
-- moved or changed.
-- Contract: supabase/sql/test_rocker_floor_pillar_places.sql
-- Undo: supabase/rollbacks/20261231215500_rocker_floor_pillar_places_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.subject_taxonomy
  (subject_key, display_name, description, domain, category, vertical_position, longitudinal_position, citation, provenance_kind)
VALUES
  ('exterior.rocker', 'Rocker Panel',
   'The panel under the door, from the front post to the rear post: inner and outer sheet, the sill on top and the corners at both ends.',
   'exterior', 'body', 'lower', NULL,
   'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: exterior.rocker', 'repo_definition'),
  ('interior.floor', 'Floor',
   'Sheet metal of the floor, seen from above or below: the cabin''s, or where nobody said which.',
   'interior', 'cabin', 'lower', NULL,
   'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: interior.floor', 'repo_definition'),
  ('interior.cargo.floor', 'Cargo Floor',
   'Sheet metal of the cargo area''s floor, seen from above or below.',
   'interior', 'storage', 'lower', 'rear',
   'supabase/migrations/20261231215500_rocker_floor_pillar_places.sql: defined here', 'repo_definition'),
  ('exterior.pillar.front', 'Front Pillar',
   'The windshield post and the hinge post below it, down to the rocker.',
   'exterior', 'body', NULL, 'front',
   '49 CFR 571.201 S3, "A-pillar" (ecfr.gov, read 2026-12-31); the hinge post below it is added here', 'source_document')
ON CONFLICT (subject_key) DO NOTHING;

INSERT INTO public.condition_taxonomy
  (canonical_key, domain, descriptor_type, display_label, lifecycle_affinity, severity_scale, taxonomy_version, citation, provenance_kind)
VALUES
  ('exterior.body.panel_replaced', 'exterior', 'state', 'Body Panel Replaced', '{restored}', 'binary', 'c17_2026_12',
   'supabase/migrations/20261231215500_rocker_floor_pillar_places.sql: defined here, a new panel stands where the old one was', 'repo_definition')
ON CONFLICT (canonical_key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.map_label_norm(p_label text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO ''
AS $$ SELECT btrim(regexp_replace(lower(p_label), '[^a-z0-9]+', ' ', 'g')) $$;
COMMENT ON FUNCTION public.map_label_norm(text) IS
  'How two names for a part are compared: lower case, every run of other characters one space, trimmed.';

CREATE TABLE IF NOT EXISTS public.subject_taxonomy_aliases (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  alias_key  text NOT NULL,
  subject_id uuid NOT NULL REFERENCES public.subject_taxonomy(subject_id),
  citation   text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  CONSTRAINT subject_taxonomy_aliases_norm_chk CHECK (alias_key <> '' AND alias_key = public.map_label_norm(alias_key)),
  CONSTRAINT subject_taxonomy_aliases_side_chk CHECK (alias_key !~ '\m(left|right|lh|rh)\M')
);
CREATE UNIQUE INDEX IF NOT EXISTS subject_taxonomy_aliases_live_key
  ON public.subject_taxonomy_aliases (alias_key) WHERE retired_at IS NULL;
COMMENT ON TABLE public.subject_taxonomy_aliases IS
  'What people call a place in subject_taxonomy. A name stands for exactly its place, matches as a whole and has one place at a time. Read through map_resolve_key().';
COMMENT ON COLUMN public.subject_taxonomy_aliases.id IS 'Row id.';
COMMENT ON COLUMN public.subject_taxonomy_aliases.alias_key IS 'The whole name as map_label_norm() writes it. Never says left or right.';
COMMENT ON COLUMN public.subject_taxonomy_aliases.subject_id IS 'The place the name stands for.';
COMMENT ON COLUMN public.subject_taxonomy_aliases.citation IS 'Where the name, or the decision that it means this place, comes from.';
COMMENT ON COLUMN public.subject_taxonomy_aliases.created_at IS 'When the name was added.';
COMMENT ON COLUMN public.subject_taxonomy_aliases.retired_at IS 'When the name stopped counting; null while it counts.';

ALTER TABLE public.subject_taxonomy_aliases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.subject_taxonomy_aliases FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.subject_taxonomy_aliases TO service_role;

INSERT INTO public.subject_taxonomy_aliases (alias_key, subject_id, citation)
SELECT n.alias_key, t.subject_id, n.citation
FROM (VALUES
  ('rocker',           'exterior.rocker',       'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: exterior.rocker, "rocker"'),
  ('rocker panel',     'exterior.rocker',       'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: exterior.rocker, "rocker panel"'),
  ('sill outside',     'exterior.rocker',       'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: exterior.rocker, "sill (outside)"'),
  ('floor',            'interior.floor',        'supabase/migrations/20261231215500_rocker_floor_pillar_places.sql: the place''s own name'),
  ('floor pan',        'interior.floor',        '49 CFR 571.208 and 571.214: the heel rests on "the floor pan" (ecfr.gov, read 2026-12-31)'),
  ('floor pan inside', 'interior.floor',        'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: interior.floor, "floor pan (inside)"'),
  ('bare floor',       'interior.floor',        'scripts/photo-pipeline/keys-dry-run/decisions.pending.2026-11-10.json@3d2b13fc5: interior.floor, "bare floor"'),
  ('cargo floor',      'interior.cargo.floor',  'supabase/migrations/20261231215500_rocker_floor_pillar_places.sql: the place''s own name'),
  ('front pillar',     'exterior.pillar.front', 'supabase/migrations/20261231215500_rocker_floor_pillar_places.sql: the place''s own name'),
  ('a pillar',         'exterior.pillar.front', '49 CFR 571.201 S3, "A-pillar" (ecfr.gov, read 2026-12-31)')
) AS n(alias_key, subject_key, citation)
JOIN public.subject_taxonomy t USING (subject_key)
ON CONFLICT (alias_key) WHERE retired_at IS NULL DO NOTHING;

CREATE OR REPLACE FUNCTION public.map_resolve_key(p_dimension text, p_label text)
RETURNS TABLE(key text, id uuid, via text) LANGUAGE plpgsql STABLE SET search_path TO ''
AS $$
BEGIN
  IF p_dimension IS DISTINCT FROM 'part' THEN
    RAISE EXCEPTION 'map_resolve_key knows parts, not %', coalesce(p_dimension, 'null') USING ERRCODE = 'invalid_parameter_value';
  END IF;
  RETURN QUERY
    SELECT t.subject_key, t.subject_id, 'key'::text FROM public.subject_taxonomy t
    WHERE t.subject_key = p_label AND t.is_active IS NOT FALSE;
  IF FOUND THEN RETURN; END IF;
  RETURN QUERY
    SELECT t.subject_key, t.subject_id, 'alias'::text
    FROM public.subject_taxonomy_aliases a JOIN public.subject_taxonomy t ON t.subject_id = a.subject_id
    WHERE a.alias_key = public.map_label_norm(p_label) AND a.retired_at IS NULL AND t.is_active IS NOT FALSE;
END $$;
COMMENT ON FUNCTION public.map_resolve_key(text, text) IS
  'The place a label means: its key (via key), a name of it (via alias), or no row. First argument: part.';

REVOKE ALL ON FUNCTION public.map_label_norm(text), public.map_resolve_key(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.map_label_norm(text), public.map_resolve_key(text, text) TO service_role;

-- From now on the registry refuses a name without a citation.
SELECT public.register_reference_table('subject_taxonomy_aliases', 'enforced', 'mapping', 'citation');
INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT 'subject_taxonomy_aliases', NULL, 'supabase/migrations', 'What people call a place in subject_taxonomy.', true, 'Migrations.'
WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry WHERE table_name = 'subject_taxonomy_aliases');
COMMIT;
