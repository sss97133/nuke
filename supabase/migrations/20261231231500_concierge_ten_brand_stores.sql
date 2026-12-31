-- Ten more shops with an open Shopify feed are read every three days: James Perse, Eric Bompard, Monday Swimwear, Fleur du Mal, Assouline,
-- Agua Bendita, Pierre Cardin, Agnona, Fisch and Creed.
--
-- WHY. Their 8,877 pieces were read once, between 14 and 21 July. A price shows for seven days after it was read, so none has shown one since.
--
-- WHAT.
--   concierge_partner_connections  ten rows as in 20261230221930: channel 'shopify', mandate 'display', consent says that the shop did not sign
--                                  up. On 2026-12-31 each answered its robots.txt and its product feed. A shop's first no is the end of it.
--   concierge_partner_land         July's rows of James Perse and Creed carry other methods ('web_scrape', 'shopify_products_json+pdp_scrape') and
--                                  the same shopify_product_id. An earlier row is now known by the number its own kind of shop gave it, or each
--                                  piece would stand on the shelf twice. The rest of the body is that of 20261230221930.
-- Not read: Dr. Barbara Sturm refuses automated requests; Goldfinger and Vilebrequin publish no such feed.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

CREATE OR REPLACE FUNCTION public.concierge_partner_land(p_run uuid, p_rows jsonb, p_reading jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  c public.concierge_partner_connections;
  v_currency text := p_reading->>'currency';
  v_method text := CASE WHEN p_reading->>'method' = 'shopify_admin_api' THEN 'shopify_admin_api' ELSE 'shopify_public_feed' END;
  v_store boolean; v_held text; v_earlier integer := 0;
  v_rows integer; v_pieces integer; v_first timestamptz; v_priced boolean; v_vouched boolean;
  v_landed integer; v_superseded integer; v_closed integer := 0; v_other integer;
  v_whole boolean;
  v_reading jsonb;
BEGIN
  SELECT x.* INTO c FROM public.concierge_partner_sync_runs r JOIN public.concierge_partner_connections x ON x.id = r.connection_id
   WHERE r.id = p_run AND r.finished_at IS NULL FOR UPDATE OF x;
  IF NOT FOUND THEN RAISE EXCEPTION 'concierge_partner_land: run % is not open', p_run; END IF;
  PERFORM set_config('app.writer', 'concierge_partner_land', true);
  -- An open store: its shop did not sign up, so its pieces are T2, which concierge_product_bindable refuses. The method is that of July's reading.
  v_store := c.open_store;
  IF v_store THEN v_method := CASE c.channel WHEN 'woocommerce' THEN 'woocommerce_store_api' ELSE 'shopify_products_json' END; END IF;

  -- The currency is read, never assumed: one piece's own page gives the price the feed gives and names the shop's currency for it.
  SELECT count(*), count(DISTINCT n.provenance->>'external_id'), min(n.observed_at), coalesce(bool_or(n.price > 0), false),
         coalesce(bool_or(n.price > 0 AND n.provenance->>'external_id' = p_reading #>> '{witness,external_id}'
                          AND n.price = (p_reading #>> '{witness,price}')::numeric AND p_reading #>> '{witness,price_currency}' = v_currency), false)
    INTO v_rows, v_pieces, v_first, v_priced, v_vouched
    FROM jsonb_populate_recordset(NULL::public.concierge_products, p_rows) n;
  IF v_rows = 0 OR v_pieces <> v_rows OR v_first IS NULL THEN
    RAISE EXCEPTION 'concierge_partner_land: % rows for % pieces, first read %', v_rows, v_pieces, v_first;
  END IF;
  IF coalesce(v_currency !~ '^[A-Z]{3}$', true) OR (v_priced AND NOT v_vouched) THEN
    RETURN public.concierge_partner_miss(p_run, coalesce(p_reading->>'stopped', 'currency not settled: the shop sells in '
      || coalesce(v_currency, 'no currency it names') || ', and the page of piece ' || coalesce(p_reading #>> '{witness,external_id}', '(none read)')
      || ' says ' || coalesce((p_reading #>> '{witness,price}') || ' ' || (p_reading #>> '{witness,price_currency}'), 'nothing')), p_reading, v_rows);
  END IF;
  -- A WooCommerce store can show its prices in the money of whoever asks. Another currency than its pieces have here lands nothing until somebody
  -- has looked. A Shopify shop is asked in its own country, and one piece's own page names the currency: that settles it.
  IF c.channel = 'woocommerce' AND v_priced THEN
    SELECT l.currency INTO v_held FROM public.concierge_products l
     WHERE l.org_id = c.org_id AND l.method = v_method AND l.status = 'live' AND NOT l.is_superseded AND l.price > 0 AND l.currency <> v_currency LIMIT 1;
    IF v_held IS NOT NULL THEN
      RETURN public.concierge_partner_miss(p_run, 'currency not settled: the store answers in ' || v_currency || ', and its pieces here are in ' || v_held, p_reading, v_rows);
    END IF;
  END IF;

  WITH incoming AS MATERIALIZED (
    -- What is new, or says something else than its live row. A piece a person has put in review or quarantine stays there.
    SELECT gen_random_uuid() AS new_id, l.id AS old_id, coalesce(l.access_tier, c.access_tier_default) AS tier,
           n.name, n.description, n.kind, n.price, coalesce(n.price_unit, 'each') AS price_unit, n.observed_at, n.provenance, n.media, n.structured_data
      FROM jsonb_populate_recordset(NULL::public.concierge_products, p_rows) n
      LEFT JOIN public.concierge_products l
        ON l.source = 'partner_feed' AND l.status = 'live' AND NOT l.is_superseded
       AND l.provenance->>'connection_id' = c.id::text AND l.provenance->>'external_id' = n.provenance->>'external_id'
     WHERE (l.id IS NULL
            OR (l.name, l.description, l.kind, l.price, l.price_unit, l.currency, l.provenance->>'currency_read', l.media, l.structured_data, l.provenance->>'url', l.method)
               IS DISTINCT FROM (n.name, n.description, n.kind, n.price, coalesce(n.price_unit, 'each'), v_currency, v_currency, n.media, n.structured_data, n.provenance->>'url', v_method))
       AND NOT EXISTS (SELECT 1 FROM public.concierge_products h
                        WHERE h.source = 'partner_feed' AND h.status IN ('review', 'quarantined') AND NOT h.is_superseded
                          AND h.provenance->>'connection_id' = c.id::text AND h.provenance->>'external_id' = n.provenance->>'external_id')
  ), gave_way AS (
    UPDATE public.concierge_products l SET is_superseded = true, superseded_by = i.new_id FROM incoming i WHERE l.id = i.old_id RETURNING l.id
  ), landed AS (
    -- Joined to gave_way, so a piece's old row is closed before its new one is written.
    INSERT INTO public.concierge_products (id, org_id, name, description, kind, price, currency, price_unit, source, method, observed_at, trust,
                                           confidence_score, provenance, media, structured_data, access_tier, status)
    SELECT i.new_id, c.org_id, i.name, i.description, i.kind, i.price, v_currency, i.price_unit, 'partner_feed', v_method, i.observed_at,
           CASE WHEN v_store THEN 'T2' ELSE 'T1' END, CASE v_method WHEN 'shopify_admin_api' THEN 0.99 WHEN 'shopify_public_feed' THEN 0.95 END,
           i.provenance || jsonb_build_object('connection_id', c.id, 'run_id', p_run, 'currency_read', v_currency),
           i.media, i.structured_data, i.tier, 'live'
      FROM incoming i LEFT JOIN gave_way g ON g.id = i.old_id WHERE i.old_id IS NULL OR g.id IS NOT NULL
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM landed), (SELECT count(*) FROM gave_way) INTO v_landed, v_superseded;

  -- Only a whole reading says that a piece is gone: the feed ended, and the count read reaches the shop's own.
  v_whole := coalesce((p_reading->>'ended')::boolean AND v_rows >= (p_reading->>'published')::integer, false);
  IF v_whole THEN
    UPDATE public.concierge_products l SET status = 'retired', provenance = l.provenance || jsonb_build_object('closed_by_run', p_run)
     WHERE l.source = 'partner_feed' AND l.status = 'live' AND NOT l.is_superseded AND l.provenance->>'connection_id' = c.id::text
       AND NOT EXISTS (SELECT 1 FROM jsonb_populate_recordset(NULL::public.concierge_products, p_rows) n
                        WHERE n.provenance->>'external_id' = l.provenance->>'external_id');
    GET DIAGNOSTICS v_closed = ROW_COUNT;
  END IF;

  -- The one reading of July left its own rows on a store's shelf. Each gives way to its product's row of today; a whole reading closes the rest,
  -- and what was read from a web shop that this one has replaced.
  IF v_store THEN
    WITH earlier AS (
      SELECT l.id, n.id AS current_id
        FROM public.concierge_products l
        LEFT JOIN public.concierge_products n
          ON n.org_id = l.org_id AND n.source = 'partner_feed' AND n.status = 'live' AND NOT n.is_superseded
         AND n.provenance->>'connection_id' = c.id::text
         AND n.provenance->>'external_id' = CASE c.channel WHEN 'woocommerce' THEN l.provenance->>'woo_product_id' ELSE l.provenance->>'shopify_product_id' END
       WHERE l.org_id = c.org_id AND l.source <> 'partner_feed'
         AND (l.method IN ('woocommerce_store_api', 'shopify_products_json') OR l.provenance ?| ARRAY['shopify_product_id', 'woo_product_id'])
         AND l.status = 'live' AND NOT l.is_superseded
    )
    UPDATE public.concierge_products l
       SET is_superseded = true, superseded_by = e.current_id,
           provenance = l.provenance || jsonb_build_object('closed_by_run', p_run, 'closed_because', CASE WHEN e.current_id IS NULL
             THEN 'withdrawn: the whole store was read without this listing' ELSE 'the same product was read again from the shop''s own store' END)
      FROM earlier e WHERE l.id = e.id AND (e.current_id IS NOT NULL OR v_whole);
    GET DIAGNOSTICS v_earlier = ROW_COUNT;
  END IF;

  v_reading := p_reading || jsonb_build_object('read', v_rows, 'closed', v_closed, 'closed_earlier', v_earlier);
  IF NOT v_whole THEN
    RETURN public.concierge_partner_miss(p_run, coalesce(p_reading->>'stopped', 'not the whole shop') || '; read ' || v_rows || ' of '
      || coalesce(p_reading->>'published', 'an unknown number of') || ' published pieces, closed none', v_reading, v_rows, v_landed, v_superseded + v_earlier);
  END IF;
  UPDATE public.concierge_partner_sync_runs
     SET finished_at = now(), ok = true, error = NULL, reading = v_reading,
         items_seen = v_rows, items_landed = v_landed, items_superseded = v_superseded + v_closed + v_earlier
   WHERE id = p_run;
  UPDATE public.concierge_partner_connections
     SET status = 'connected', last_error = NULL, read_whole_at = v_first, last_sync_at = now(), last_sync_count = v_landed,
         next_sync_at = now() + c.sync_interval_minutes * interval '1 minute', updated_at = now()
   WHERE id = c.id AND status <> 'revoked';
  v_other := public.concierge_partner_close_other_currency(p_run);
  RETURN jsonb_build_object('ok', true, 'read', v_rows, 'landed', v_landed, 'superseded', v_superseded, 'closed', v_closed,
                            'closed_earlier', v_earlier, 'closed_other_currency', v_other, 'currency', v_currency, 'read_whole_at', v_first);
END
$fn$;

INSERT INTO public.concierge_partner_connections (org_id, channel, endpoint, mandate, status, sync_interval_minutes, next_sync_at, consent)
SELECT o.id, 'shopify', v.endpoint, 'display', 'connected', 4320, now() + v.wait::interval,
       '{"granted_via": "public_store_api", "note": "the product feed this shop publishes for anyone; the shop did not sign up; no sell mandate until signed"}'
  FROM (VALUES
    ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 'www.jamesperse.com', '30 minutes'),
    ('5a35c630-7583-40a7-ac04-b87cf5e03905', 'www.eric-bompard.com', '31 minutes'),
    ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 'mondayswimwear.com', '32 minutes'),
    ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 'www.fleurdumal.com', '33 minutes'),
    ('945fd070-eca6-48f1-878e-84029e1fe8d3', 'www.assouline.com', '34 minutes'),
    ('5e7949a7-b439-47a1-bf51-aa57a103b785', 'www.aguabendita.com.co', '35 minutes'),
    ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 'pierrecardin.com', '36 minutes'),
    ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 'www.agnona.com', '37 minutes'),
    ('72580e44-116b-47f8-8702-c10add4633f9', 'www.fischswim.com', '38 minutes'),
    ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 'www.creedboutique.com', '39 minutes')
  ) v(org, endpoint, wait)
  JOIN public.organizations o ON o.id = v.org::uuid
ON CONFLICT (org_id, channel) DO NOTHING;

COMMIT;
