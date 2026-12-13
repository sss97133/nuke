-- island.villa gets the two edges it was missing.
--
-- 1. Supersession. A villa that turns out to be another villa's duplicate is never deleted:
--    island_supersede_villas sets villa.superseded_by to its keeper and moves the duplicate's
--    current listing edges (and organization links) to the keeper as new edge rows, so the old
--    edges stay in the chain. island.villa_current(id) follows the chain; island_land_listings
--    resolves a landed villa_key through it, so a re-land of a superseded key lands on the keeper.
--
-- 2. Organization fold. The concierge supply holds villas as organizations (one per agency villa
--    page: 360 Sibarth, 6 Elan). island.villa_org links each organization to exactly one villa
--    (one current row per org_id), supersedable like listing_villa, written by
--    island_link_villa_orgs. villa.org_id is the villa's primary organization (an entity-build
--    link first, then the oldest link), unique among current villas.
--
-- Nothing here is read by anon: the island schema is not granted to anon or authenticated.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

ALTER TABLE island.villa
  ADD COLUMN superseded_by uuid REFERENCES island.villa(id) ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED,
  ADD COLUMN superseded_at timestamptz,
  ADD COLUMN supersede_reason text,
  ADD COLUMN org_id uuid REFERENCES public.organizations(id) ON DELETE RESTRICT,
  ADD CONSTRAINT villa_not_self_superseded CHECK (superseded_by <> id),
  ADD CONSTRAINT villa_supersede_complete CHECK ((superseded_by IS NULL) = (superseded_at IS NULL)
                                                AND (superseded_by IS NULL) = (supersede_reason IS NULL));

CREATE UNIQUE INDEX villa_org_current_key ON island.villa (org_id) WHERE org_id IS NOT NULL AND superseded_by IS NULL;
CREATE INDEX villa_superseded_by_idx ON island.villa (superseded_by) WHERE superseded_by IS NOT NULL;

COMMENT ON COLUMN island.villa.superseded_by IS 'The keeper villa this duplicate folded into (island_supersede_villas). Follow with island.villa_current(id).';
COMMENT ON COLUMN island.villa.org_id IS 'The villa''s primary organization (from island.villa_org: an entity-build link first, then the oldest). Unique among current villas.';

CREATE TABLE island.villa_org (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id        uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  villa_id      uuid NOT NULL REFERENCES island.villa(id) ON DELETE RESTRICT,
  method        text NOT NULL REFERENCES island.identity_method(method),
  asserted_by   text NOT NULL,
  document_id   uuid REFERENCES island.document(id),
  landed_at     timestamptz NOT NULL DEFAULT now(),
  superseded_by uuid REFERENCES island.villa_org(id) DEFERRABLE INITIALLY DEFERRED,
  superseded_at timestamptz,
  CHECK ((superseded_by IS NULL) = (superseded_at IS NULL))
);
CREATE UNIQUE INDEX villa_org_current_org_key ON island.villa_org (org_id) WHERE superseded_by IS NULL;
CREATE INDEX villa_org_villa_idx ON island.villa_org (villa_id) WHERE superseded_by IS NULL;
ALTER TABLE island.villa_org ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON island.villa_org TO service_role;

COMMENT ON TABLE island.villa_org IS 'Edge: this organization is this villa (an agency villa page landed as an organization). One current row per org; a change supersedes the row. Written by island_link_villa_orgs and island_supersede_villas.';

CREATE FUNCTION island.villa_current(p_id uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path = '' AS $$
  WITH RECURSIVE c(id, superseded_by, depth) AS (
    SELECT v.id, v.superseded_by, 0 FROM island.villa v WHERE v.id = p_id
    UNION ALL
    SELECT v.id, v.superseded_by, c.depth + 1
      FROM c JOIN island.villa v ON v.id = c.superseded_by
     WHERE c.depth < 16
  )
  SELECT c.id FROM c WHERE c.superseded_by IS NULL ORDER BY c.depth LIMIT 1
$$;
COMMENT ON FUNCTION island.villa_current(uuid) IS 'The current villa for a villa id: itself, or the end of its superseded_by chain.';

-- villa.org_id for the given villas, from their current organization links.
CREATE FUNCTION island.villa_org_refresh(p_villa_ids uuid[]) RETURNS int
LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE n int;
BEGIN
  UPDATE island.villa v SET org_id = x.org_id, updated_at = now()
    FROM (SELECT v2.id,
                 (SELECT vo.org_id FROM island.villa_org vo
                   WHERE vo.villa_id = v2.id AND vo.superseded_by IS NULL
                   ORDER BY (vo.method = 'villa_entity_build') DESC, vo.landed_at, vo.org_id
                   LIMIT 1) AS org_id
            FROM island.villa v2
           WHERE v2.id = ANY (p_villa_ids) AND v2.superseded_by IS NULL) x
   WHERE v.id = x.id AND v.org_id IS DISTINCT FROM x.org_id;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END
$$;
REVOKE ALL ON FUNCTION island.villa_org_refresh(uuid[]) FROM PUBLIC;

CREATE FUNCTION public.island_link_villa_orgs(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  r jsonb;
  v_org uuid;
  v_villa uuid;
  v_method text;
  v_edge island.villa_org%ROWTYPE;
  v_new uuid;
  v_touched uuid[] := '{}';
  n_new int := 0;
  n_super int := 0;
  n_same int := 0;
  n_primary int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_link_villa_orgs: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_link_villa_orgs', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    v_org := (r->>'org_id')::uuid;
    v_method := r->>'method';
    IF NOT EXISTS (SELECT 1 FROM public.organizations WHERE id = v_org) THEN
      RAISE EXCEPTION 'island_link_villa_orgs: unknown organization %', v_org USING ERRCODE = '23503';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM island.identity_method WHERE method = v_method) THEN
      RAISE EXCEPTION 'island_link_villa_orgs: unknown method %', v_method USING ERRCODE = '23503';
    END IF;
    SELECT island.villa_current(id) INTO v_villa FROM island.villa WHERE villa_key = r->>'villa_key';
    IF v_villa IS NULL THEN
      RAISE EXCEPTION 'island_link_villa_orgs: unknown villa %', r->>'villa_key' USING ERRCODE = '23503';
    END IF;
    SELECT * INTO v_edge FROM island.villa_org WHERE org_id = v_org AND superseded_by IS NULL;
    IF FOUND AND v_edge.villa_id = v_villa AND v_edge.method = v_method THEN
      n_same := n_same + 1;
      CONTINUE;
    END IF;
    v_new := gen_random_uuid();
    IF FOUND THEN
      UPDATE island.villa_org SET superseded_by = v_new, superseded_at = now() WHERE id = v_edge.id;
      v_touched := v_touched || v_edge.villa_id;
      n_super := n_super + 1;
    END IF;
    INSERT INTO island.villa_org (id, org_id, villa_id, method, asserted_by, document_id)
    VALUES (v_new, v_org, v_villa, v_method, coalesce(nullif(r->>'asserted_by', ''), 'unknown'),
            (r->>'document_id')::uuid);
    v_touched := v_touched || v_villa;
    n_new := n_new + 1;
  END LOOP;
  n_primary := island.villa_org_refresh(v_touched);
  RETURN jsonb_build_object('links_written', n_new, 'links_superseded', n_super, 'links_unchanged', n_same,
                            'villa_org_set', n_primary,
                            'villas_with_org', (SELECT count(*) FROM island.villa WHERE org_id IS NOT NULL AND superseded_by IS NULL));
END
$$;
COMMENT ON FUNCTION public.island_link_villa_orgs(jsonb) IS 'Sanctioned writer for island.villa_org. p = [{org_id, villa_key, method (island.identity_method), asserted_by, document_id}]. A superseded villa_key lands on its keeper; a changed link supersedes the old row; villa.org_id is refreshed for every villa touched. service_role only.';

CREATE FUNCTION public.island_supersede_villas(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  r jsonb;
  v_loser island.villa%ROWTYPE;
  v_keeper uuid;
  v_edge island.listing_villa%ROWTYPE;
  v_org island.villa_org%ROWTYPE;
  v_new uuid;
  v_touched uuid[] := '{}';
  n_villa int := 0;
  n_same int := 0;
  n_edge int := 0;
  n_org int := 0;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_supersede_villas: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_supersede_villas', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    IF nullif(btrim(r->>'reason'), '') IS NULL THEN
      RAISE EXCEPTION 'island_supersede_villas: a reason is required (%)', r->>'villa_key' USING ERRCODE = '23502';
    END IF;
    SELECT * INTO v_loser FROM island.villa WHERE villa_key = r->>'villa_key';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'island_supersede_villas: unknown villa %', r->>'villa_key' USING ERRCODE = '23503';
    END IF;
    SELECT island.villa_current(id) INTO v_keeper FROM island.villa WHERE villa_key = r->>'keeper_key';
    IF v_keeper IS NULL THEN
      RAISE EXCEPTION 'island_supersede_villas: unknown keeper %', r->>'keeper_key' USING ERRCODE = '23503';
    END IF;
    IF v_loser.superseded_by IS NOT NULL THEN
      IF island.villa_current(v_loser.id) = v_keeper THEN
        n_same := n_same + 1;
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'island_supersede_villas: % is already superseded by another villa', r->>'villa_key' USING ERRCODE = '23505';
    END IF;
    IF v_keeper = v_loser.id THEN
      RAISE EXCEPTION 'island_supersede_villas: % cannot supersede itself', r->>'villa_key' USING ERRCODE = '22023';
    END IF;

    UPDATE island.villa SET superseded_by = v_keeper, superseded_at = now(), supersede_reason = r->>'reason', updated_at = now()
     WHERE id = v_loser.id;
    n_villa := n_villa + 1;

    -- Its current listing edges move to the keeper as new rows; the old rows stay in the chain.
    FOR v_edge IN SELECT * FROM island.listing_villa WHERE villa_id = v_loser.id AND superseded_by IS NULL LOOP
      v_new := gen_random_uuid();
      UPDATE island.listing_villa SET superseded_by = v_new, superseded_at = now() WHERE id = v_edge.id;
      INSERT INTO island.listing_villa (id, property_id, villa_id, method, method_raw, confidence, asserted_by, document_id)
      VALUES (v_new, v_edge.property_id, v_keeper, v_edge.method, v_edge.method_raw, v_edge.confidence,
              'island_supersede_villas', v_edge.document_id);
      n_edge := n_edge + 1;
    END LOOP;

    -- So do its organization links.
    FOR v_org IN SELECT * FROM island.villa_org WHERE villa_id = v_loser.id AND superseded_by IS NULL LOOP
      v_new := gen_random_uuid();
      UPDATE island.villa_org SET superseded_by = v_new, superseded_at = now() WHERE id = v_org.id;
      INSERT INTO island.villa_org (id, org_id, villa_id, method, asserted_by, document_id)
      VALUES (v_new, v_org.org_id, v_keeper, v_org.method, 'island_supersede_villas', v_org.document_id);
      n_org := n_org + 1;
    END LOOP;
    v_touched := v_touched || v_keeper;
  END LOOP;
  PERFORM island.villa_org_refresh(v_touched);
  RETURN jsonb_build_object('villas_superseded', n_villa, 'villas_unchanged', n_same,
                            'listing_edges_moved', n_edge, 'org_links_moved', n_org);
END
$$;
COMMENT ON FUNCTION public.island_supersede_villas(jsonb) IS 'Sanctioned writer: fold a duplicate villa into its keeper. p = [{villa_key, keeper_key, reason}]. Sets superseded_by and moves the duplicate''s current listing edges and organization links to the keeper as new rows (old rows superseded, never deleted). Idempotent. service_role only.';

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['island_link_villa_orgs', 'island_supersede_villas'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM PUBLIC', f);
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(jsonb) FROM anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(jsonb) TO service_role', f);
  END LOOP;
END
$$;

-- island_land_listings: resolve the landed villa_key through the supersede chain (one line changed).
CREATE OR REPLACE FUNCTION public.island_land_listings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  r jsonb;
  v_host text;
  v_key text;
  v_id uuid;
  v_cur_host text;
  v_cur_key text;
  v_via text;
  v_villa uuid;
  v_method text;
  v_conf text;
  v_edge island.listing_villa%ROWTYPE;
  v_new_edge uuid;
  v_doc uuid;
  n_new int := 0;
  n_upd int := 0;
  n_claim int := 0;
  n_same int := 0;
  n_edge int := 0;
  n_edge_super int := 0;
  n_edge_unresolved int := 0;
  n_rate int := 0;
  n int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_listings: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_listings', true);
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    v_host := r->>'host';
    v_key := nullif(btrim(r->>'listing_key'), '');
    v_doc := (r->>'document_id')::uuid;
    IF v_key IS NULL OR v_doc IS NULL THEN
      RAISE EXCEPTION 'island_land_listings: listing_key and document_id are required (host %)', v_host USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM island.host WHERE code = v_host) THEN
      RAISE EXCEPTION 'island_land_listings: unknown host %', v_host USING ERRCODE = '23503';
    END IF;

    IF r ? 'claim_property_id' THEN
      -- An existing properties row (the concierge build) is this host's listing: key it once, change nothing else.
      v_id := (r->>'claim_property_id')::uuid;
      SELECT listing_host, listing_key INTO v_cur_host, v_cur_key FROM public.properties WHERE id = v_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'island_land_listings: claim of a missing property %', v_id USING ERRCODE = '23503';
      END IF;
      IF v_cur_host IS NULL THEN
        UPDATE public.properties SET listing_host = v_host, listing_key = v_key WHERE id = v_id;
        n_claim := n_claim + 1;
      ELSIF (v_cur_host, v_cur_key) IS DISTINCT FROM (v_host, v_key) THEN
        RAISE EXCEPTION 'island_land_listings: property % is already keyed as (%, %)', v_id, v_cur_host, v_cur_key USING ERRCODE = '23505';
      ELSE
        n_same := n_same + 1;
      END IF;
    ELSE
      SELECT id, discovered_via INTO v_id, v_via FROM public.properties WHERE listing_host = v_host AND listing_key = v_key;
      IF v_id IS NULL THEN
        INSERT INTO public.properties (name, property_type, listing_type, region, country, latitude, longitude, specs,
                                       sale_price, sale_price_currency, external_id, source_url, discovered_via, is_public,
                                       status, listing_host, listing_key, metadata)
        VALUES (coalesce(nullif(r->>'name', ''), v_key), 'island_listing',
                coalesce(nullif(r->>'listing_type', ''), 'rental'), nullif(r->>'area', ''), 'BL',
                (r->>'lat')::numeric(10,8), (r->>'lon')::numeric(11,8), coalesce(r->'specs', '{}'::jsonb),
                (r->>'sale_price')::numeric(14,2), coalesce(nullif(r->>'sale_currency', ''), 'USD'), nullif(r->>'external_id', ''),
                nullif(r->>'url', ''), 'island_landing', false, 'active', v_host, v_key,
                jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb)))
        RETURNING id INTO v_id;
        n_new := n_new + 1;
      ELSIF v_via = 'island_landing' THEN
        UPDATE public.properties pr SET
          name = coalesce(nullif(r->>'name', ''), v_key),
          listing_type = coalesce(nullif(r->>'listing_type', ''), 'rental'), region = nullif(r->>'area', ''),
          latitude = (r->>'lat')::numeric(10,8), longitude = (r->>'lon')::numeric(11,8), specs = coalesce(r->'specs', '{}'::jsonb),
          sale_price = (r->>'sale_price')::numeric(14,2), sale_price_currency = coalesce(nullif(r->>'sale_currency', ''), 'USD'),
          external_id = nullif(r->>'external_id', ''), source_url = nullif(r->>'url', ''),
          metadata = jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb))
        WHERE pr.id = v_id
          AND (pr.name, pr.listing_type, pr.region, pr.latitude, pr.longitude, pr.specs, pr.sale_price,
               pr.sale_price_currency, pr.external_id, pr.source_url, pr.metadata)
            IS DISTINCT FROM
              (coalesce(nullif(r->>'name', ''), v_key),
               coalesce(nullif(r->>'listing_type', ''), 'rental'), nullif(r->>'area', ''), (r->>'lat')::numeric(10,8),
               (r->>'lon')::numeric(11,8), coalesce(r->'specs', '{}'::jsonb), (r->>'sale_price')::numeric(14,2),
               coalesce(nullif(r->>'sale_currency', ''), 'USD'), nullif(r->>'external_id', ''), nullif(r->>'url', ''),
               jsonb_build_object('island', coalesce(r->'island', '{}'::jsonb)));
        GET DIAGNOSTICS n = ROW_COUNT;
        IF n > 0 THEN n_upd := n_upd + 1; ELSE n_same := n_same + 1; END IF;
      ELSE
        n_same := n_same + 1;  -- a claimed concierge row: its fields stay as the concierge build wrote them
      END IF;
    END IF;

    -- Identity edge (listing -> villa), supersedable.
    IF r ? 'identity' AND jsonb_typeof(r->'identity') = 'object' THEN
      v_method := r->'identity'->>'method';
      SELECT confidence INTO v_conf FROM island.identity_method WHERE method = v_method;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'island_land_listings: unknown identity method % (host %, key %)', v_method, v_host, v_key USING ERRCODE = '23503';
      END IF;
      v_villa := NULL;
      IF v_method <> 'unmatched' THEN
        SELECT island.villa_current(id) INTO v_villa FROM island.villa WHERE villa_key = r->'identity'->>'villa_key';  -- a superseded villa lands on its keeper
        IF v_villa IS NULL THEN
          n_edge_unresolved := n_edge_unresolved + 1;
          v_method := 'unmatched';
          v_conf := 'none';
        END IF;
      END IF;
      SELECT * INTO v_edge FROM island.listing_villa WHERE property_id = v_id AND superseded_by IS NULL;
      IF (FOUND AND (v_edge.villa_id IS DISTINCT FROM v_villa OR v_edge.method <> v_method))
         OR (NOT FOUND AND v_villa IS NOT NULL) THEN
        IF FOUND THEN
          UPDATE island.listing_villa SET superseded_by = gen_random_uuid(), superseded_at = now() WHERE id = v_edge.id
          RETURNING superseded_by INTO v_new_edge;
          n_edge_super := n_edge_super + 1;
        ELSE
          v_new_edge := gen_random_uuid();
        END IF;
        INSERT INTO island.listing_villa (id, property_id, villa_id, method, method_raw, confidence, asserted_by, document_id)
        VALUES (v_new_edge, v_id, v_villa, v_method, nullif(r->'identity'->>'method_raw', ''), v_conf,
                coalesce(r->'identity'->>'asserted_by', 'unknown'), v_doc);
        n_edge := n_edge + 1;
      END IF;
    END IF;

    -- Rates of this read.
    IF jsonb_typeof(r->'rates') = 'array' AND jsonb_array_length(r->'rates') > 0 THEN
      INSERT INTO island.rate_period AS rp (property_id, source, fetched_at, ordinal, label, start_on, end_on, amount, currency,
                                            per, bedrooms, min_nights, detail, document_id)
      SELECT v_id, x.source, x.fetched_at, x.ordinal, nullif(x.label, ''), x.start_on, x.end_on, x.amount, upper(x.currency),
             x.per, x.bedrooms, x.min_nights, x.detail, coalesce(x.document_id, v_doc)
      FROM jsonb_to_recordset(r->'rates') AS x(source text, fetched_at timestamptz, ordinal int, label text, start_on date,
                                              end_on date, amount numeric, currency text, per text, bedrooms smallint,
                                              min_nights smallint, detail jsonb, document_id uuid)
      ON CONFLICT (property_id, source, fetched_at, ordinal) DO UPDATE SET
        label = EXCLUDED.label, start_on = EXCLUDED.start_on, end_on = EXCLUDED.end_on, amount = EXCLUDED.amount,
        currency = EXCLUDED.currency, per = EXCLUDED.per, bedrooms = EXCLUDED.bedrooms, min_nights = EXCLUDED.min_nights,
        detail = EXCLUDED.detail, document_id = EXCLUDED.document_id
      WHERE (rp.label, rp.start_on, rp.end_on, rp.amount, rp.currency, rp.per, rp.bedrooms, rp.min_nights, rp.detail)
        IS DISTINCT FROM (EXCLUDED.label, EXCLUDED.start_on, EXCLUDED.end_on, EXCLUDED.amount, EXCLUDED.currency, EXCLUDED.per,
                          EXCLUDED.bedrooms, EXCLUDED.min_nights, EXCLUDED.detail);
      GET DIAGNOSTICS n = ROW_COUNT;
      n_rate := n_rate + n;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('listings_inserted', n_new, 'listings_updated', n_upd, 'listings_claimed', n_claim,
                            'listings_unchanged', n_same, 'edges_written', n_edge, 'edges_superseded', n_edge_super,
                            'edges_villa_unresolved', n_edge_unresolved, 'rates_written', n_rate);
END
$function$;
