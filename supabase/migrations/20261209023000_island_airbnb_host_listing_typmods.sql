-- St Barth island follow-up (after 20261209013000):
-- 1. Seed host 'airbnb' (calendar from each listing's own Airbnb availability calendar).
-- 2. island_land_listings compares and writes lat, lon and sale_price at the column typmods of public.properties
--    (numeric(10,8), numeric(11,8), numeric(14,2)). Without the cast a value with more precision than the column
--    looked changed on every rerun: the second production run rewrote 1,700 unchanged rows. The body is otherwise
--    identical to 20261209013000; privileges and the comment carry over (CREATE OR REPLACE).
BEGIN;
SET lock_timeout = '5s';
SET statement_timeout = '60s';

INSERT INTO island.host (code, name, calendar_quality, mirror_of, end_semantics, calendar_note) VALUES
  ('airbnb', 'Airbnb', 'live', NULL, 'exclusive',
   'Each listing''s own availability calendar (pdpAvailabilityCalendar), unavailable days folded into runs whose end is the day after the last unavailable night. Listings are platform pages under many hosts, some of them agencies that sync the same calendar: an Airbnb read can repeat an agency read rather than confirm it independently. A listing offering fewer bedrooms than its villa (match name+400m) may rent part of the villa.')
ON CONFLICT (code) DO NOTHING;

CREATE OR REPLACE FUNCTION public.island_land_listings(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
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
        SELECT id INTO v_villa FROM island.villa WHERE villa_key = r->'identity'->>'villa_key';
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
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
