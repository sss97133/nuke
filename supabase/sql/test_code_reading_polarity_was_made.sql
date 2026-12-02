-- Contract for 20261201202000_code_reading_polarity_was_made (empty disposable PG17).
-- Builds on 20261124193900 and the five 20261201120000 polarity rows; does not duplicate those rows.
-- Asserts: "the M22 was made …" is reference after this rule and was asserted before it; catalogue /
-- lettering / 'not a real' / 'does not establish' rows stay as they were; the producer dry-runs, retires
-- only non-asserted active readings, and is revertible; the migration is idempotent.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, description text, listing_title text, title text, highlights text,
  bat_listing_title text, equipment text, modifications text, numbers_quote text);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, content_text text);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY, comment_text text);
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY, proposed_value text);
CREATE TABLE public.vehicle_code_readings (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind text, code text, state text CONSTRAINT vehicle_code_readings_state_check CHECK (state IN ('active','reverted')),
  origin_table text, origin_id uuid, origin_column text, match_offset int, match_text text, reverted_at timestamptz);
CREATE TABLE public.data_set_kind_properties (set_kind text PRIMARY KEY, exclusive boolean);
INSERT INTO public.data_set_kind_properties VALUES ('trans_type', true), ('trans_speeds', true), ('rpo_code', false),
  ('trans_model', true), ('engine_code', true), ('engine_cid', true), ('engine_block_casting', true);
CREATE FUNCTION public.data_set_code_candidates_v1(p_vehicles uuid[], p_kinds text[] DEFAULT NULL)
RETURNS TABLE(set_kind text, code text, basis_id uuid) LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  WITH crd AS (
    SELECT r.id, r.kind, r.code
      FROM public.vehicle_code_readings r
     WHERE r.state = 'active' AND (p_kinds IS NULL OR r.kind = ANY (p_kinds))),
  keyed AS (SELECT * FROM crd WHERE true)
  SELECT k.kind, k.code, k.id FROM keyed k
$function$;

INSERT INTO public.vehicles (id, make, description) VALUES
 ('10000000-0000-0000-0000-000000000001', 'Pontiac',
  'It now runs a 4-speed manual. The scoop lettering is SD-455. Not a real Super Duty. The M22 was made 1967-74.');
INSERT INTO public.vehicle_observations VALUES
 ('0b000000-0000-0000-0000-000000000001',
  'The chart lists a 3-speed manual standard. This does not establish a Super Duty engine. The SD-455 block is 490132.');
-- description offsets are 1-based (as stored on vehicles.* readings); observation offsets are 0-based.
INSERT INTO public.vehicle_code_readings VALUES
 ('c0000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'trans_speeds', '4', 'active', 'vehicles', '10000000-0000-0000-0000-000000000001', 'description', 15, '4-speed'),
 ('c0000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 'engine_cid', '455', 'active', 'vehicles', '10000000-0000-0000-0000-000000000001', 'description', 54, 'SD-455'),
 ('c0000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 'engine_code', 'SD455', 'active', 'vehicles', '10000000-0000-0000-0000-000000000001', 'description', 73, 'Super Duty'),
 ('c0000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000001', 'trans_model', 'M22', 'active', 'vehicles', '10000000-0000-0000-0000-000000000001', 'description', 89, 'M22'),
 ('c0000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000001', 'trans_speeds', '3', 'active', 'vehicle_observations', '0b000000-0000-0000-0000-000000000001', 'content_text', 18, '3-speed'),
 ('c0000000-0000-0000-0000-000000000006', '10000000-0000-0000-0000-000000000001', 'engine_code', 'SD455', 'active', 'vehicle_observations', '0b000000-0000-0000-0000-000000000001', 'content_text', 69, 'Super Duty'),
 ('c0000000-0000-0000-0000-000000000007', '10000000-0000-0000-0000-000000000001', 'engine_cid', '455', 'active', 'vehicle_observations', '0b000000-0000-0000-0000-000000000001', 'content_text', 92, 'SD-455');

\ir ../migrations/20261124193900_code_reading_polarity.sql

-- polarity rows from 20261201120000 (the rest of that migration is not under test here)
ALTER TABLE public.code_reading_polarity_rules DROP CONSTRAINT IF EXISTS code_reading_polarity_rules_polarity_check;
ALTER TABLE public.code_reading_polarity_rules ADD CONSTRAINT code_reading_polarity_rules_polarity_check
  CHECK (polarity IN ('negated', 'changed_from', 'candidates', 'lettering', 'reference', 'unestablished'));
INSERT INTO public.code_reading_polarity_rules (rule_key, polarity, side, pattern, priority, note) VALUES
  ('unestablished_before', 'unestablished', 'before',
   '\y(not|never|cannot|can''t|doesn''t|don''t|does not|do not|did not|didn''t)\W+(establish|prove|confirm|verify|show|demonstrate)\w*\W+(\w+\W+){0,4}$|\y(no evidence of|unverified|unconfirmed)\W+(\w+\W+){0,3}$', 9,
   'this does not establish a Super Duty engine: absence of proof, not a negation of the claim (20261201120000)'),
  ('negation_after_real', 'negated', 'after',
   '^\W*(\w+\W+){0,3}(is not|isn''t|was not|wasn''t|are not|aren''t|not)\W+(an?\W+)?(real|true|genuine|factory|original|numbers[- ]matching)\y', 11,
   'SD-455 badge, but it is not a real one (20261201120000)'),
  ('lettering_before', 'lettering', 'before',
   '\y(lettering|lettered|decal|decals|decl|badge|badged|badging|emblem|emblems|sticker|stickers|inscription|inscribed|script)\W+(\w+\W+){0,2}$', 14,
   'scoop lettered SD-455; a decal: Super Duty (20261201120000)'),
  ('lettering_after', 'lettering', 'after',
   '^\W*(-?\w+\W+){0,3}-?(lettering|lettered|marked|marking|markings|decal|decals|decl|badge|badges|badging|emblem|emblems|sticker|stickers|inscription|graphic|graphics|script)\y', 15,
   'SD-455 scoop lettering; SD455 hood decal; SD-455-lettered shaker (20261201120000)'),
  ('reference_after', 'reference', 'after',
   '^\W*(\w+\W+){0,1}(block|engine|heads?|intake|carb\w*|manifolds?|code)\W+(is|are|was|were|carries|carried)\W+(casting\W+|code\W+|number\W+)?#?(?=[0-9A-Z]*[0-9])[0-9A-Z]{2,7}\y', 16,
   'the 1973-74 SD-455 block is 490132: a reference value, not this car (20261201120000)')
ON CONFLICT (rule_key) DO UPDATE SET polarity = excluded.polarity, side = excluded.side, pattern = excluded.pattern,
  priority = excluded.priority, note = excluded.note;


DO $$
DECLARE got text;
BEGIN
  SELECT public.code_reading_polarity_v1('c0000000-0000-0000-0000-000000000004') INTO got;
  ASSERT got = 'asserted', 'M22 "was made" is still asserted before the new rule; got ' || got;
  SELECT string_agg(right(id::text, 2) || '=' || public.code_reading_polarity_v1(id), ',' ORDER BY id) INTO got
    FROM public.vehicle_code_readings;
  ASSERT got = '01=asserted,02=lettering,03=negated,04=asserted,05=candidates,06=unestablished,07=reference',
    'pre-existing 20261201120000 polarities; got ' || got;
END $$;

\ir ../migrations/20261201202000_code_reading_polarity_was_made.sql
\ir ../migrations/20261201202000_code_reading_polarity_was_made.sql
\ir ../migrations/20261201204000_code_reading_state_superseded.sql
\ir ../migrations/20261201204000_code_reading_state_superseded.sql
\ir ../migrations/20261201210000_code_reading_retire_state_fix.sql
\ir ../migrations/20261201210000_code_reading_retire_state_fix.sql
\ir ../migrations/20261201230000_producer_drain_crons.sql
\ir ../migrations/20261201230000_producer_drain_crons.sql

DO $$
DECLARE got text;
        rec jsonb;
        n int;
BEGIN
  SELECT public.code_reading_polarity_v1('c0000000-0000-0000-0000-000000000004') INTO got;
  ASSERT got = 'reference', 'M22 "was made" is a reference after the new rule; got ' || got;
  SELECT string_agg(right(id::text, 2) || '=' || public.code_reading_polarity_v1(id), ',' ORDER BY id) INTO got
    FROM public.vehicle_code_readings;
  ASSERT got = '01=asserted,02=lettering,03=negated,04=reference,05=candidates,06=unestablished,07=reference',
    'other polarities unchanged; got ' || got;
  ASSERT (SELECT count(*) FROM public.code_reading_polarity_rules WHERE rule_key = 'reference_was_made') = 1,
    'one new rule, re-run idempotent';
  ASSERT (SELECT count(*) FROM public.code_reading_polarity_rules) = 13,
    'seven original + five from 20261201120000 + one new';

  rec := public.code_reading_non_asserted_retire_v1(true, 500, 'test-dry');
  ASSERT (rec->>'dry_run')::boolean AND (rec->>'eligible')::int = 6, 'six non-asserted readings (all but the 4-speed)';
  ASSERT (SELECT count(*) FROM public.vehicle_code_readings WHERE state = 'active') = 7, 'dry run writes no state change';

  rec := public.code_reading_non_asserted_retire_v1(false, 500, 'test-apply');
  ASSERT (rec->>'retired')::int = 6, 'six readings retired';
  BEGIN
    PERFORM public.code_reading_non_asserted_retire_v1(false, 500, 'test-apply');
    RAISE EXCEPTION 'expected reused retire run_id to fail';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM NOT LIKE '%already has a stored receipt%' THEN RAISE; END IF;
  END;
  ASSERT (SELECT state FROM public.vehicle_code_readings WHERE id = 'c0000000-0000-0000-0000-000000000001') = 'active',
    'asserted 4-speed stays active';
  ASSERT (SELECT count(*) FROM public.vehicle_code_readings WHERE state = 'reverted') = 6, 'no hard delete';

  rec := public.code_reading_non_asserted_retire_revert_v1('test-apply');
  ASSERT (rec->>'restored')::int = 6 AND (rec->>'skipped_conflict')::int = 0, 'revert restores all six';
  ASSERT (SELECT count(*) FROM public.vehicle_code_readings WHERE state = 'active') = 7, 'all active again';
  ASSERT NOT has_function_privilege('anon', 'public.code_reading_non_asserted_retire_v1(boolean,integer,text)', 'EXECUTE'),
    'anon cannot execute the producer';
END $$;
\echo code_reading_polarity_was_made: ok
