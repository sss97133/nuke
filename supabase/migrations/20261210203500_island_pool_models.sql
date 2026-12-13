-- island.invite_pool: model feeders. Adds reach 'magazine_shoot' (credited in our own St Barth issues), kind
-- (model / executive / ...) and agencies (the booking route, from issue credits or Wikidata P1875).
SET statement_timeout = '60s';
SET lock_timeout = '5s';

ALTER TABLE island.invite_pool DROP CONSTRAINT invite_pool_reach_basis_check;
ALTER TABLE island.invite_pool ADD CONSTRAINT invite_pool_reach_basis_check CHECK (reach_basis IN ('warm', 'island_based',
  'island_business', 'every_season', 'attended_island_event', 'magazine_shoot', 'regatta', 'press_mention_only', 'none'));
ALTER TABLE island.invite_pool ADD COLUMN kind text;
ALTER TABLE island.invite_pool ADD COLUMN agencies text[] NOT NULL DEFAULT '{}';
COMMENT ON COLUMN island.invite_pool.agencies IS 'Model agencies representing the person: the booking route for an ambassador hire. From issue credits or Wikidata P1875.';

CREATE OR REPLACE FUNCTION public.island_land_invite_pool(p jsonb)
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
                                         registry_possible_match, n_sources, first_evidence_url, last_seen_season, kind, agencies, document_id)
    SELECT r->>'person_key', r->>'display_name', r->>'grade', r->>'reach_basis',
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'feeders')), '{}'),
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'lens')), '{}'),
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'biz_class')), '{}'),
           coalesce((r->>'jewelry_signal')::boolean, false), coalesce((r->>'registry_possible_match')::boolean, false),
           coalesce((r->>'n_sources')::int, 0), nullif(r->>'first_evidence_url', ''), nullif(r->>'last_seen_season', ''), nullif(r->>'kind', ''),
           coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'agencies')), '{}'),
           (r->>'document_id')::uuid
    FROM jsonb_array_elements(p) r
    ON CONFLICT ON CONSTRAINT invite_pool_pkey DO UPDATE
      SET display_name = EXCLUDED.display_name, grade = EXCLUDED.grade, reach_basis = EXCLUDED.reach_basis,
          feeders = EXCLUDED.feeders, lens = EXCLUDED.lens, biz_class = EXCLUDED.biz_class,
          jewelry_signal = EXCLUDED.jewelry_signal, registry_possible_match = EXCLUDED.registry_possible_match,
          n_sources = EXCLUDED.n_sources, first_evidence_url = EXCLUDED.first_evidence_url,
          last_seen_season = EXCLUDED.last_seen_season, kind = EXCLUDED.kind, agencies = EXCLUDED.agencies, document_id = EXCLUDED.document_id, updated_at = now()
    RETURNING (t.xmax = 0) AS inserted
  )
  SELECT count(*) FILTER (WHERE inserted), count(*) INTO n_ins, n_all FROM up;
  RETURN jsonb_build_object('inserted', n_ins, 'updated', n_all - n_ins);
END
$$;

REVOKE ALL ON FUNCTION public.island_land_invite_pool(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_invite_pool(jsonb) TO service_role;
