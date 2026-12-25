-- Disposable PG17 only. Synthetic fixtures; the artist step reads its waiting lots only (20261225061000), over the actual lot writer and fold.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.assets') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable database required';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Live shapes (subset of columns), as of 2026-11-08.
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text,
  base_trust_score numeric);
CREATE TABLE public.assets(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_type text NOT NULL, title text, description text,
  creator_id uuid, owner_id uuid, organization_id uuid, status text DEFAULT 'active', visibility text DEFAULT 'private',
  attributes jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT assets_asset_type_check CHECK (asset_type = ANY (ARRAY['image','vehicle','garment','publication','issue','article','shoot',
    'equipment','tool','part','material','goods'])));
CREATE TABLE public.asset_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_id uuid REFERENCES public.assets(id) ON DELETE CASCADE,
  source_id uuid, kind text NOT NULL, observed_at timestamptz NOT NULL, content_text text, structured_data jsonb DEFAULT '{}'::jsonb, content_hash text NOT NULL,
  confidence numeric DEFAULT 0.5, source_url text, source_identifier text, extraction_method text, agent_model text, superseded_by uuid,
  supersedes uuid, created_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX asset_observations_photo_sighting_uidx ON public.asset_observations (asset_id, source_identifier, extraction_method)
  WHERE kind = 'photo_sighting';
CREATE TABLE public.source_census(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid REFERENCES public.observation_sources(id),
  universe_total integer, universe_active integer, census_method text NOT NULL, census_confidence numeric, census_url text, census_notes text,
  census_at timestamptz NOT NULL DEFAULT now(), by_year jsonb DEFAULT '{}', by_make jsonb DEFAULT '{}', by_category jsonb DEFAULT '{}',
  raw_response jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.external_identities(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL, profile_url text,
  display_name text, claimed_by_user_id uuid, claimed_at timestamptz, claim_confidence integer DEFAULT 0, first_seen_at timestamptz DEFAULT now(),
  last_seen_at timestamptz DEFAULT now(), metadata jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), user_id uuid,
  CONSTRAINT external_identities_platform_handle_key UNIQUE (platform, handle));
ALTER TABLE public.assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_observations ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.profiles(id uuid PRIMARY KEY, username text, full_name text, is_public boolean DEFAULT true);
INSERT INTO public.profiles (id, username, full_name) VALUES ('0b9f107a-0000-4000-8000-000000000001', 'holder', 'A Working Photographer');
INSERT INTO public.observation_sources (id, slug, display_name, base_trust_score)
VALUES ('ad7104a3-48aa-486e-afff-f9f8af614883', 'bonhams', 'Bonhams', 0.90), ('ad7104a3-48aa-486e-afff-f9f8af614800', 'owner-input', 'Owner input', 0.95);

\ir ../migrations/20261108170000_asset_lots.sql
\ir ../migrations/20261108200000_asset_lot_walk.sql
\ir ../migrations/20261108230000_asset_creation_claims.sql
\ir ../migrations/20261108233000_asset_creation_fold_layouts.sql
\ir ../migrations/20261113000000_art_school_labels.sql
\ir ../migrations/20261113210000_asset_lots_house_statements.sql
-- Production's writer differs from that file by one condition (recorded in 20261224235850 with four unrelated functions).
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.record_asset_lots(text,jsonb)'::regprocedure),
    'WHERE a.attributes->>''identity_key'' = ikey', 'WHERE a.attributes ? ''identity_key'' AND a.attributes->>''identity_key'' = ikey');
END $$;
ALTER FUNCTION public.record_asset_lots(text,jsonb) SET plan_cache_mode = 'force_generic_plan';
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);

-- Lands n lots through the writer; the printed lines follow p_kind.
CREATE FUNCTION pg_temp.land(p_source text, p_type text, p_from int, p_to int, p_kind text, p_result text DEFAULT 'sold') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.record_asset_lots(p_source, jsonb_agg(jsonb_build_object('identity_key', p_source || ':' || i, 'asset_type', p_type, 'title', 'Lot ' || i,
    'source_identifier', i::text, 'observed_at', '2026-11-08T12:00:00Z', 'department_code', 'PIC-GEN', 'department_name', 'Pictures', 'result', p_result,
    'source_url', 'https://example.test/' || i, 'ts_page', 1, 'ts_pass', 0,
    'lines', CASE p_kind
      WHEN 'artist' THEN jsonb_build_array('Painter ' || chr(65 + i % 26) || ' Example', '(British, 1850-1910)')
      WHEN 'executor' THEN jsonb_build_array('After Painter Example', '(French, 1887-1985) by Printer Example (French, 1921-1989)')
      WHEN 'colon' THEN jsonb_build_array('Painter Colon: A quiet harbour at dusk', 'A quiet harbour at dusk')
      WHEN 'school' THEN jsonb_build_array('British School', '(19th century)')
      WHEN 'various' THEN jsonb_build_array('Various Artists', '(20th century)')
      ELSE jsonb_build_array('A pair of candlesticks', 'silver') END)))
  FROM generate_series(p_from, p_to) i $$;
-- What a claim says, without row ids that differ from run to run.
CREATE FUNCTION pg_temp.claims(p_from int, p_to int) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_array(c.source_identifier, c.asset_id, c.source_id, c.content_hash, c.content_text, c.observed_at, c.confidence,
      c.source_url, c.extraction_method, c.superseded_by, (c.structured_data #- '{party_identity_id}') #- '{executor,party_identity_id}') ORDER BY c.source_identifier::int, c.content_hash)
  FROM public.asset_observations c WHERE c.kind = 'creation_claim' AND c.source_identifier::int BETWEEN p_from AND p_to $$;
-- Entries read from asset_observations and its indexes, and full scans of it. The counters also hold earlier unflushed
-- transactions of the session, so each measurement is a difference.
CREATE FUNCTION pg_temp.reads() RETURNS TABLE (entries bigint, scans bigint) LANGUAGE sql VOLATILE AS $$
  SELECT (pg_stat_get_xact_tuples_returned('public.asset_observations'::regclass)
          + (SELECT sum(pg_stat_get_xact_tuples_returned(x.indexrelid)) FROM pg_index x WHERE x.indrelid = 'public.asset_observations'::regclass))::bigint,
         pg_stat_get_xact_numscans('public.asset_observations'::regclass) $$;

-- 1. A house with 40,000 claimed lots, written before the migration.
INSERT INTO public.assets (asset_type, title, attributes)
SELECT 'artwork', 'Old ' || i, jsonb_build_object('identity_key', 'bonhams:' || i) FROM generate_series(1000001, 1040000) i;
INSERT INTO public.asset_observations (asset_id, source_id, kind, observed_at, structured_data, content_hash, source_identifier, extraction_method, created_at)
SELECT a.id, 'ad7104a3-48aa-486e-afff-f9f8af614883', k.kind, now(), '{"lines":["Old Painter","(British, 1800-1850)"]}', md5(k.kind || a.id),
       substr(a.attributes->>'identity_key', 9), k.method, now() - interval '30 days'
FROM public.assets a CROSS JOIN (VALUES ('auction_lot', 'asset_lot_v1'), ('creation_claim', 'house_catalogue_lines_v1')) k(kind, method);
-- And the lots that wait: every printed layout, an automobilia lot, a lot whose result changed.
SELECT pg_temp.land('bonhams', 'artwork', 1, 60, 'artist'), pg_temp.land('bonhams', 'artwork', 61, 70, 'executor'), pg_temp.land('bonhams', 'artwork', 71, 80, 'colon'),
       pg_temp.land('bonhams', 'artwork', 81, 90, 'school'), pg_temp.land('bonhams', 'artwork', 91, 100, 'various'), pg_temp.land('bonhams', 'artwork', 101, 110, 'none'),
       pg_temp.land('bonhams', 'automobilia', 111, 115, 'artist');
SELECT pg_temp.land('bonhams', 'artwork', 1, 5, 'artist', 'withdrawn');
VACUUM ANALYZE public.asset_observations; ANALYZE public.assets;

-- 2. What the old fold makes of them, rolled back.
BEGIN;
SELECT entries AS e0 FROM pg_temp.reads() \gset
SELECT public.fold_asset_creation_claims('bonhams', 500) AS old_receipt \gset
SELECT entries - :e0 AS old_entries FROM pg_temp.reads() \gset
SELECT pg_temp.claims(1, 115) AS old_claims, (SELECT count(*) FROM public.external_identities) AS old_parties \gset
ROLLBACK;

-- 3. The migration, twice: the second run changes nothing.
\ir ../migrations/20261225061000_asset_creation_claims_pending.sql
\ir ../migrations/20261225061000_asset_creation_claims_pending.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.asset_creation_claim_pending) <> 0 OR (SELECT count(*) FROM public.asset_creation_claim_sweep WHERE done_at IS NULL) <> 1 THEN
    RAISE EXCEPTION 'the migration itself must queue nothing and leave one open sweep'; END IF;
  IF has_function_privilege('service_role', 'public.queue_unclaimed_asset_lots(integer)', 'EXECUTE') OR has_function_privilege('anon', 'public.fold_asset_creation_claims(text,integer)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.fold_asset_creation_claims(text,integer)', 'EXECUTE')
     OR has_table_privilege('anon', 'public.asset_creation_claim_pending', 'SELECT') OR has_table_privilege('service_role', 'public.asset_creation_claim_pending', 'INSERT') THEN
    RAISE EXCEPTION 'grants wrong'; END IF;
END $$;

-- 4. The same lots through the new fold, found by the sweep alone: same claims, same hashes, same receipt.
BEGIN;
UPDATE public.asset_creation_claim_sweep SET through_asset_id = through_asset_id;
DO $$ BEGIN WHILE EXISTS (SELECT 1 FROM public.asset_creation_claim_sweep WHERE done_at IS NULL) LOOP PERFORM public.queue_unclaimed_asset_lots(20000); END LOOP; END $$;
SELECT public.fold_asset_creation_claims('bonhams', 500) AS new_receipt \gset
SELECT pg_temp.claims(1, 115) AS new_claims, (SELECT count(*) FROM public.external_identities) AS new_parties, (SELECT count(*) FROM public.asset_creation_claim_pending) AS left_over \gset
ROLLBACK;
SELECT :'old_receipt'::jsonb = :'new_receipt'::jsonb AND :'old_claims'::jsonb = :'new_claims'::jsonb AND :old_parties = :new_parties AND :left_over = 0
   AND jsonb_array_length(:'new_claims'::jsonb) = 110 AND (:'new_receipt'::jsonb->>'school_labels')::int = 10 AND (:'new_receipt'::jsonb->>'no_party_printed')::int = 20 AS same \gset
\if :same
\else
  \echo old :old_receipt new :new_receipt
  DO $$ BEGIN RAISE EXCEPTION 'old and new fold differ'; END $$;
\endif

-- 5. The normal path alone empties the backlog: fold calls with the callers' limit, nothing else. Newest lots first.
SELECT pg_temp.land('bonhams', 'artwork', 201, 210, 'artist');
DO $$ DECLARE r jsonb; calls int := 0; BEGIN
  IF (SELECT count(*) FROM public.asset_creation_claim_pending) <> 10 THEN RAISE EXCEPTION 'the writer queues what it lands'; END IF;
  r := public.fold_asset_creation_claims('bonhams', 10);
  IF jsonb_array_length(pg_temp.claims(201, 210)) <> 10 OR (r->>'claims_new')::int <> 10 THEN RAISE EXCEPTION 'the new lots come first: %', r; END IF;
  IF (SELECT through_asset_id FROM public.asset_creation_claim_sweep) = '00000000-0000-0000-0000-000000000000' THEN RAISE EXCEPTION 'a fold call moves the sweep'; END IF;
  WHILE EXISTS (SELECT 1 FROM public.asset_creation_claim_sweep WHERE done_at IS NULL) OR EXISTS (SELECT 1 FROM public.asset_creation_claim_pending) LOOP
    PERFORM public.fold_asset_creation_claims('bonhams', 100); calls := calls + 1;
    IF calls > 30 THEN RAISE EXCEPTION 'the backlog does not end'; END IF;
  END LOOP;
  IF jsonb_array_length(pg_temp.claims(1, 115)) <> 110 OR (SELECT lots_queued FROM public.asset_creation_claim_sweep) <> 110 THEN RAISE EXCEPTION 'every waiting artwork lot is claimed once'; END IF;
  r := public.fold_asset_creation_claims('bonhams', 500);
  IF (r->>'lots_read')::int <> 0 THEN RAISE EXCEPTION 'nothing waits, nothing is read: %', r; END IF;
END $$;

-- 6. The list: a claimed lot with a new result, an unchanged lot and automobilia stay off it; a failed call keeps it; sources stay apart.
DO $$ DECLARE r jsonb; BEGIN
  PERFORM pg_temp.land('bonhams', 'artwork', 201, 205, 'artist', 'withdrawn');
  PERFORM pg_temp.land('bonhams', 'artwork', 206, 210, 'artist');
  PERFORM pg_temp.land('bonhams', 'automobilia', 211, 215, 'artist');
  IF EXISTS (SELECT 1 FROM public.asset_creation_claim_pending) THEN RAISE EXCEPTION 'claimed, unchanged or non-artwork lot queued'; END IF;
  -- Landed, then changed before the fold ran: one list row, one claim, made from the current statement.
  PERFORM pg_temp.land('bonhams', 'artwork', 221, 221, 'artist', 'upcoming');
  PERFORM pg_temp.land('bonhams', 'artwork', 221, 221, 'artist', 'sold');
  PERFORM pg_temp.land('owner-input', 'artwork', 231, 233, 'artist');
  BEGIN
    PERFORM public.fold_asset_creation_claims('bonhams', 500);
    RAISE EXCEPTION 'later failure' USING ERRCODE = 'P0099';
  EXCEPTION WHEN SQLSTATE 'P0099' THEN NULL; END;
  IF (SELECT count(*) FROM public.asset_creation_claim_pending) <> 4 THEN RAISE EXCEPTION 'a rolled-back fold keeps its lots waiting'; END IF;
  PERFORM public.fold_asset_creation_claims('bonhams', 500);
  IF (SELECT count(*) FROM public.asset_observations c JOIN public.asset_observations o ON o.id = (c.structured_data->>'lot_observation_id')::uuid
      WHERE c.kind = 'creation_claim' AND c.source_identifier = '221' AND o.structured_data->>'result' = 'sold') <> 1 THEN RAISE EXCEPTION 'claim from the current lot row'; END IF;
  IF (SELECT count(*) FROM public.asset_creation_claim_pending) <> 3 THEN RAISE EXCEPTION 'another source''s lots stay'; END IF;
  PERFORM public.fold_asset_creation_claims('owner-input', 500);
  -- A listed lot whose asset is gone leaves the list without a claim.
  INSERT INTO public.asset_creation_claim_pending (asset_id, source_identifier, source_id) VALUES (gen_random_uuid(), '999', 'ad7104a3-48aa-486e-afff-f9f8af614883');
  r := public.fold_asset_creation_claims('bonhams', 500);
  IF (r->>'lots_read')::int <> 0 OR EXISTS (SELECT 1 FROM public.asset_creation_claim_pending) THEN RAISE EXCEPTION 'a dead entry leaves the list: %', r; END IF;
END $$;

-- 7. The cost follows the waiting lots: 50 of them beside 40,000 claimed ones, with and without a sweep step.
SELECT pg_temp.land('bonhams', 'artwork', 301, 350, 'artist');
BEGIN;
SELECT entries AS e0, scans AS s0 FROM pg_temp.reads() \gset
SELECT public.fold_asset_creation_claims('bonhams', 500)->>'claims_new' AS made \gset
SELECT entries - :e0 AS new_entries, scans - :s0 AS new_scans FROM pg_temp.reads() \gset
COMMIT;
BEGIN;
UPDATE public.asset_creation_claim_sweep SET through_asset_id = '00000000-0000-0000-0000-000000000000', done_at = NULL;
SELECT entries AS e0, scans AS s0 FROM pg_temp.reads() \gset
SELECT public.fold_asset_creation_claims('bonhams', 500) AS receipt \gset step_
SELECT entries - :e0 AS step_entries, scans - :s0 AS step_scans FROM pg_temp.reads() \gset
ROLLBACK;
\echo asset_observations entries read: old fold :old_entries (110 lots), new fold :new_entries (50 lots), new fold with a 5,000-lot sweep step :step_entries
SELECT :made = 50 AND :new_scans = 0 AND :new_entries < 50 * 10 AND :step_scans = 0 AND :step_entries < 5000 * 5 AND :old_entries > 40000 AS bounded \gset
\if :bounded
\else
  DO $$ BEGIN RAISE EXCEPTION 'the fold reads more than its waiting lots'; END $$;
\endif

-- 8. The undo restores both bodies and the old fold works; then a changed body stops the whole migration.
\ir revert_20261225061000_asset_creation_claims_pending.sql
DO $$ BEGIN
  IF to_regclass('public.asset_creation_claim_pending') IS NOT NULL OR to_regprocedure('public.queue_unclaimed_asset_lots(integer)') IS NOT NULL THEN RAISE EXCEPTION 'undo incomplete'; END IF;
  PERFORM pg_temp.land('bonhams', 'artwork', 401, 403, 'artist');
  IF (public.fold_asset_creation_claims('bonhams', 500)->>'claims_new')::int <> 3 THEN RAISE EXCEPTION 'the old fold works after the undo'; END IF;
END $$;
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.fold_asset_creation_claims(text,integer)'::regprocedure), 'BETWEEN 2 AND 80', 'BETWEEN 2 AND 81');
END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225061000_asset_creation_claims_pending.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.asset_creation_claim_pending') IS NOT NULL OR position('claim_pending' IN pg_get_functiondef('public.record_asset_lots(text,jsonb)'::regprocedure)) > 0 THEN
    RAISE EXCEPTION 'an unknown body must stop the whole file'; END IF;
END $$;
\echo asset_creation_claims_pending contract passed
