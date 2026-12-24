-- canonical_model_foreign_names: the names that, when they open a vehicle's model text, say it is a different car.
--
-- A model group (cohort) takes every vehicle of the make whose model text holds the model's name or one of its aliases,
-- anywhere in the text. "Turbo" is an alias of the Porsche 911, so the 911 groups held 944 Turbos, Cayennes, Panameras,
-- Macans and Taycans; the 2005 Ford GT group held Mustang GTs. Their sales went into the group's median, its page, its
-- valuation and its comparables. Read on production 2026-12-20, by make, over 514 year groups.
--
-- Retiring the alias (canonical_model_alias_retirements) does not serve: "GT" is the Ford's own name, and a 911 recorded
-- only as "Turbo" would be lost. Pairs where both names are right stay as they were and have no row here: "Firebird
-- Trans Am" is a Trans Am, "E46 M3" an M3, "C5 Corvette" a Corvette, "Bel Air Nomad" a Nomad.
--
-- Table: one row per group model and foreign name, with its basis. Reader: cohort_scope_rule(uuid) puts the names in
-- front of its pattern; both cohort_members() and cohort_members_public() now take that one pattern instead of each
-- building it. A model with no rows keeps the pattern it had, character for character.
--
-- Changed: creates public.canonical_model_foreign_names; replaces the bodies of cohort_scope_rule(uuid),
-- cohort_members(uuid) and cohort_members(uuid, uuid[]). No vehicle, event or observation row is written.
-- Stored cohort pages (make_model_terminal_snapshot) pick it up as their job rebuilds them.
-- Revert: delete the rows; the pattern is then the old one.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.canonical_model_foreign_names (
  make text NOT NULL CHECK (make = lower(btrim(make)) AND make <> ''),
  canonical_model text NOT NULL CHECK (canonical_model = lower(btrim(canonical_model)) AND canonical_model <> ''),
  foreign_name text NOT NULL CHECK (foreign_name = lower(btrim(foreign_name)) AND length(foreign_name) > 1),
  basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  added_by text NOT NULL CHECK (added_by ~ '^(agent|job|owner):'),
  added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (make, canonical_model, foreign_name),
  CHECK (foreign_name <> canonical_model)
);
COMMENT ON TABLE public.canonical_model_foreign_names IS
  'Rule rows for model groups: a vehicle of this make whose model text opens with foreign_name is not a member of the canonical_model group, whatever alias it also holds. Read by cohort_scope_rule(uuid).';
ALTER TABLE public.canonical_model_foreign_names ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS canonical_model_foreign_names_read ON public.canonical_model_foreign_names;
CREATE POLICY canonical_model_foreign_names_read ON public.canonical_model_foreign_names FOR SELECT USING (true);
REVOKE ALL ON public.canonical_model_foreign_names FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.canonical_model_foreign_names TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.canonical_model_foreign_names TO service_role;

INSERT INTO public.canonical_model_foreign_names (make, canonical_model, foreign_name, basis, added_by)
SELECT r.make, r.canonical_model, f.foreign_name, r.basis, 'agent:visitor-walks'
FROM (VALUES
  ('porsche', '911', ARRAY['944', '924', '968', '928', 'cayenne', 'panamera', 'macan', 'taycan', 'boxster', 'cayman', '718', '912', '914', 'carrera gt'],
   'The aliases turbo, turbo s and carrera match any Porsche that carries the word. Public cars read 2026-12-20: 944 256, Cayenne 134, Panamera 62, Macan 44, Taycan 26, 924 15.'),
  ('ford', 'gt', ARRAY['mustang'],
   'The name itself is a Mustang trim. Public cars read 2026-12-20: 198 Mustangs in the 2005 Ford GT group.'),
  ('ford', 'f-250', ARRAY['f-350', 'f350', 'f-450', 'f450', 'f-550', 'f550', 'e-350', 'econoline'],
   'The alias super duty names the whole truck line. Public cars read 2026-12-20: F-350 118, F-450 5, F-550 4.'),
  ('ford', 'f-150', ARRAY['bronco', 'ranger'],
   'The alias raptor is also a Bronco and a Ranger. Public cars read 2026-12-20: Bronco 96, Ranger 3.'),
  ('ford', 'mustang', ARRAY['f-150', 'f150'],
   'The aliases shelby and super snake are also an F-150. Public cars read 2026-12-20: 36.'),
  ('ford', 'torino', ARRAY['mustang'],
   'The alias cobra is also a Mustang. Public cars read 2026-12-20: 24.'),
  ('jeep', 'wrangler', ARRAY['gladiator'],
   'The aliases rubicon and 6x6 are also a Gladiator. Public cars read 2026-12-20: 105.'),
  ('toyota', 'pickup', ARRAY['4runner', 'land cruiser', 'tacoma', 't100', 'corolla'],
   'The aliases 4x4, sr5, pickup and deluxe match other Toyotas. Public cars read 2026-12-20: 4Runner 94, Land Cruiser 44, Tacoma 13, Corolla 9, T100 4.'),
  ('gmc', 'c1500', ARRAY['suburban', 'savana', 'yukon'],
   'The alias 1500 is a weight class. Public cars read 2026-12-20: Suburban 26, Savana 5, Yukon 4.'),
  ('dodge', 'polara', ARRAY['dart'],
   'The aliases 330 and 440 are also Dart series. Public cars read 2026-12-20: 28.'),
  ('chevrolet', 'bel air', ARRAY['210 handyman', '210 townsman', '210 beauville', '210 2-door handyman', '3100'],
   'The aliases handyman, townsman and deluxe are body and trim names other Chevrolets carry. Public cars read 2026-12-20: 210 24, 3100 3.')
) r(make, canonical_model, foreign_names, basis), unnest(r.foreign_names) f(foreign_name)
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_subject_id uuid)
 RETURNS TABLE(canonical_make text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- The one membership rule, as data: make, years and the word-boundary model regex built from the canonical model and
  -- its aliases, refusing model text that opens with another car's name (canonical_model_foreign_names).
  -- NULL pattern = no usable model words (cohort_members() then returns nothing).
  WITH p AS (
    SELECT mp.canonical_make, mp.grain, mp.year, mp.year_start, mp.year_end, mp.canonical_model, mp.canonical_model_id
      FROM public.make_model_profiles mp
     WHERE mp.subject_id = p_subject_id
  ), alts AS (
    SELECT string_agg(regexp_replace(lower(s.t), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|') AS a
      FROM (
        SELECT lower(p.canonical_model) AS t FROM p
        UNION
        SELECT lower(al) FROM p JOIN public.canonical_models cm ON cm.id = p.canonical_model_id, unnest(cm.aliases) al
      ) s
     WHERE s.t IS NOT NULL AND length(trim(s.t)) > 0
  ), refused AS (
    SELECT string_agg(regexp_replace(f.foreign_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|' ORDER BY f.foreign_name) AS f
      FROM p JOIN public.canonical_model_foreign_names f
        ON f.make = lower(btrim(p.canonical_make)) AND f.canonical_model = lower(btrim(p.canonical_model))
  )
  SELECT p.canonical_make, p.grain, p.year, p.year_start, p.year_end,
         CASE WHEN alts.a IS NOT NULL AND alts.a <> '' THEN
           CASE WHEN refused.f IS NOT NULL THEN '^(?!\s*(' || refused.f || ')\y).*' ELSE '' END || '\y(' || alts.a || ')\y' END
    FROM p CROSS JOIN alts CROSS JOIN refused
$function$;

CREATE OR REPLACE FUNCTION public.cohort_members(p_subject_id uuid)
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE p record;
BEGIN
  SELECT * INTO p FROM public.cohort_scope_rule(p_subject_id);
  IF NOT FOUND OR p.pattern IS NULL THEN RETURN; END IF;
  IF p.grain = 'year' THEN
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year = %L::integer AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item''',
      p.canonical_make, p.year, p.pattern);
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year BETWEEN %L::integer AND %L::integer AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item''',
      p.canonical_make, p.year_start, p.year_end, p.pattern);
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cohort_members(p_subject_id uuid, p_candidate_ids uuid[])
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE p record;
BEGIN
  IF p_candidate_ids IS NULL OR cardinality(p_candidate_ids)>2000 THEN
    RAISE EXCEPTION 'Requires explicit cohort candidates, at most 2000 IDs' USING ERRCODE='22023';
  END IF;
  IF cardinality(p_candidate_ids)=0 THEN RETURN; END IF;
  SELECT * INTO p FROM public.cohort_scope_rule(p_subject_id);
  IF NOT FOUND OR p.pattern IS NULL THEN RETURN; END IF;
  IF p.grain='year' THEN
    RETURN QUERY EXECUTE
      'SELECT v.id FROM public.vehicles v WHERE v.id=ANY($1)
       AND lower(v.make)=lower($2) AND v.year=$3 AND lower(v.model)~$4
       AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'''
      USING p_candidate_ids,p.canonical_make,p.year,p.pattern;
  ELSE
    RETURN QUERY EXECUTE
      'SELECT v.id FROM public.vehicles v WHERE v.id=ANY($1)
       AND lower(v.make)=lower($2) AND v.year BETWEEN $3 AND $4 AND lower(v.model)~$5
       AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'''
      USING p_candidate_ids,p.canonical_make,p.year_start,p.year_end,p.pattern;
  END IF;
END;
$function$;

COMMIT;
