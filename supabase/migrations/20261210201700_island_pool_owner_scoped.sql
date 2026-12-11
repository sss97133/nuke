-- island.invite_pool + island.sighting: one owner's St Barth invitation pool and first-hand sightings.
--
-- Extends the island schema (20261209013000), which already carries island.private_note for prospects. The pool needs
-- typed, countable columns (grade, reach_basis, season), so it gets its own table under the same rules:
--   * schema island has no USAGE for anon or authenticated; rows are reachable only by service_role and the writers
--   * RLS on; the owner policy is the ceiling, not an opening (no grant reaches authenticated today)
--   * every row points at the island.document it was landed from
--   * writers are SECURITY DEFINER, executable by service_role only, and upsert on the table key
-- public.external_identities is anon-readable, so grade, reach and season never go there.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE TABLE island.invite_pool (
  owner_user_id           uuid        NOT NULL DEFAULT public.owner_delegation_owner_id(),
  person_key              text        NOT NULL CHECK (person_key ~ '^[a-z]+( [a-z]+)+$'),
  display_name            text        NOT NULL CHECK (length(display_name) BETWEEN 3 AND 60),
  grade                   text        NOT NULL CHECK (grade IN ('A', 'B', 'C', 'D', 'E')),
  reach_basis             text        NOT NULL CHECK (reach_basis IN ('warm', 'island_based', 'island_business', 'every_season',
                                                                      'attended_island_event', 'regatta', 'press_mention_only', 'none')),
  feeders                 text[]      NOT NULL DEFAULT '{}',
  lens                    text[]      NOT NULL DEFAULT '{}',
  biz_class               text[]      NOT NULL DEFAULT '{}',
  jewelry_signal          boolean     NOT NULL DEFAULT false,
  registry_possible_match boolean     NOT NULL DEFAULT false,
  consent_basis           text        NOT NULL DEFAULT 'none'
                                      CHECK (consent_basis IN ('none', 'warm_contact', 'opt_in', 'legitimate_interest')),
  n_sources               integer     NOT NULL DEFAULT 0 CHECK (n_sources >= 0),
  first_evidence_url      text        CHECK (first_evidence_url IS NULL OR first_evidence_url ~ '^https?://'),
  last_seen_season        text        CHECK (last_seen_season IS NULL OR last_seen_season ~ '^20[0-9]{2}-[0-9]{2}$'),
  document_id             uuid        NOT NULL REFERENCES island.document(id),
  landed_at               timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT invite_pool_pkey PRIMARY KEY (owner_user_id, person_key)
);
CREATE INDEX invite_pool_grade ON island.invite_pool (owner_user_id, grade, reach_basis);

COMMENT ON TABLE island.invite_pool IS 'One owner''s St Barth invite pool, one row per person. grade is computed reach-first (warm > island_based/every_season > island_business > attended_island_event/regatta > press_mention_only > none), jewelry/executive/model signal second; fame never lifts it. consent_basis none = cold: no send until a basis is recorded. The rebuild writer never overwrites consent_basis.';
COMMENT ON COLUMN island.invite_pool.registry_possible_match IS 'Company-registry officer whose name string also appears in another feeder. A possible match only: never lifts grade or reach.';
COMMENT ON COLUMN island.invite_pool.last_seen_season IS 'Latest island season (Jul..Jun, e.g. 2026-27) with dated evidence of presence. Registry creation dates never count.';

CREATE TABLE island.sighting (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid        NOT NULL DEFAULT public.owner_delegation_owner_id(),
  person_key     text        NOT NULL CHECK (person_key ~ '^[a-z]+( [a-z]+)+$'),
  place          text        NOT NULL CHECK (place <> ''),
  seen_on        date        NOT NULL,
  witness        text        NOT NULL DEFAULT 'owner',
  document_id    uuid        NOT NULL REFERENCES island.document(id),
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sighting_key UNIQUE (owner_user_id, person_key, seen_on)
);
CREATE INDEX sighting_owner_seen ON island.sighting (owner_user_id, seen_on DESC);
COMMENT ON TABLE island.sighting IS 'First-hand "saw X at Y" testimony from the owner or team: who, where, which day, who saw. No relations, residences or hosts. Precursor of dossier_signal(on_island).';

ALTER TABLE island.invite_pool ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.sighting    ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.invite_pool, island.sighting FROM PUBLIC, anon, authenticated;
CREATE POLICY invite_pool_owner_read ON island.invite_pool
  FOR SELECT TO authenticated USING (owner_user_id = (SELECT auth.uid()));
CREATE POLICY sighting_owner_read ON island.sighting
  FOR SELECT TO authenticated USING (owner_user_id = (SELECT auth.uid()));

-- Writers -------------------------------------------------------------------------------------------------------

CREATE FUNCTION public.island_land_invite_pool(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n_ins int; n_all int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_invite_pool: expects a JSON array of rows' USING ERRCODE = '22023';
  END IF;
  WITH up AS (
    INSERT INTO island.invite_pool AS t (person_key, display_name, grade, reach_basis, feeders, lens, biz_class, jewelry_signal,
                                         registry_possible_match, n_sources, first_evidence_url, last_seen_season, document_id)
    SELECT r->>'person_key', r->>'display_name', r->>'grade', r->>'reach_basis',
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'feeders')), '{}'),
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'lens')), '{}'),
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'biz_class')), '{}'),
           coalesce((r->>'jewelry_signal')::boolean, false), coalesce((r->>'registry_possible_match')::boolean, false),
           coalesce((r->>'n_sources')::int, 0), nullif(r->>'first_evidence_url', ''), nullif(r->>'last_seen_season', ''),
           (r->>'document_id')::uuid
    FROM jsonb_array_elements(p) r
    ON CONFLICT ON CONSTRAINT invite_pool_pkey DO UPDATE
      SET display_name = EXCLUDED.display_name, grade = EXCLUDED.grade, reach_basis = EXCLUDED.reach_basis,
          feeders = EXCLUDED.feeders, lens = EXCLUDED.lens, biz_class = EXCLUDED.biz_class,
          jewelry_signal = EXCLUDED.jewelry_signal, registry_possible_match = EXCLUDED.registry_possible_match,
          n_sources = EXCLUDED.n_sources, first_evidence_url = EXCLUDED.first_evidence_url,
          last_seen_season = EXCLUDED.last_seen_season, document_id = EXCLUDED.document_id, updated_at = now()
    RETURNING (t.xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) INTO n_ins, n_all FROM up;
  RETURN jsonb_build_object('inserted', n_ins, 'updated', n_all - n_ins);
END
$$;

CREATE FUNCTION public.island_land_sighting(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_sighting: expects a JSON array of rows' USING ERRCODE = '22023';
  END IF;
  INSERT INTO island.sighting (person_key, place, seen_on, witness, document_id)
  SELECT r->>'person_key', r->>'place', (r->>'seen_on')::date, coalesce(nullif(r->>'witness', ''), 'owner'),
         (r->>'document_id')::uuid
  FROM jsonb_array_elements(p) r
  ON CONFLICT ON CONSTRAINT sighting_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('inserted', n);
END
$$;

REVOKE ALL ON FUNCTION public.island_land_invite_pool(jsonb), public.island_land_sighting(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_invite_pool(jsonb), public.island_land_sighting(jsonb) TO service_role;
