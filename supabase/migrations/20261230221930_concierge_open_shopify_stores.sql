-- Ten island shops that publish an open Shopify feed are read every three days, by the rules of the open WooCommerce stores.
--
-- WHY. Their 7,096 pieces were read once, on 20 and 21 July. A price shows for seven days after it was read, so none of them has shown one since.
-- The 64 of Tawa B'Art come from a web shop it has replaced since then.
--
-- WHAT.
--   concierge_partner_connections  open_store: the shop did not sign up, and what it publishes for anyone is read. True for every WooCommerce
--                                  store, and where consent says so. Ten rows are added, channel 'shopify', mandate 'display'. The reader
--                                  (supabase/functions/concierge-partner/feed.ts) asks each shop's robots.txt first, every time.
--   concierge_partner_land         their pieces are T2, so concierge_product_bindable refuses them, and keep July's method,
--                                  'shopify_products_json'. July's rows give way to the same product's new row. A whole reading closes the rest,
--                                  and what was read from a web shop that the new one has replaced.
--   concierge_partner_miss         a no (401, 403, 451, robots.txt, a request to sign) is the end of it, as for the WooCommerce stores. What was
--                                  read from a web shop the new one has replaced is withdrawn with it. When two shops give the same no before any
--                                  was read, the others are not asked, and each says why. Any other miss is tried again after a day.
--   concierge_partner_claim_due    a run that dies is tried again after a day, for every open store.
-- The function bodies are those of 20261230194700 but for the lines this names.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

ALTER TABLE public.concierge_partner_connections ADD COLUMN open_store boolean
  GENERATED ALWAYS AS (channel = 'woocommerce' OR coalesce(consent->>'granted_via', '') = 'public_store_api') STORED;
COMMENT ON COLUMN public.concierge_partner_connections.open_store IS
  'The shop did not sign up: what its web shop publishes for anyone is read, as its robots.txt allows. Its pieces are T2 and never sold here, it is asked once a day at most, and its first no is the end of it.';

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
          ON n.org_id = l.org_id AND n.method = l.method AND n.source = 'partner_feed' AND n.status = 'live' AND NOT n.is_superseded
         AND n.provenance->>'connection_id' = c.id::text
         AND n.provenance->>'external_id' = coalesce(l.provenance->>'shopify_product_id', l.provenance->>'woo_product_id')
       WHERE l.org_id = c.org_id AND l.method IN ('woocommerce_store_api', 'shopify_products_json') AND l.source <> 'partner_feed'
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

CREATE OR REPLACE FUNCTION public.concierge_partner_miss(p_run uuid, p_error text, p_reading jsonb DEFAULT '{}'::jsonb, p_seen integer DEFAULT 0, p_landed integer DEFAULT 0, p_superseded integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  v_connection uuid;
  c public.concierge_partner_connections;
  v_misses integer; v_unsigned integer;
  v_left_alone boolean := coalesce(p_reading #>> '{refused,wants}' = 'left_alone', false);
  v_whole timestamptz;
  v_next timestamptz;
  v_said text := coalesce(nullif(btrim(p_error), ''), 'the shop was not read') || to_char(now() AT TIME ZONE 'UTC', ' [YYYY-MM-DD HH24:MI "UTC"]');
BEGIN
  UPDATE public.concierge_partner_sync_runs
     SET finished_at = now(), ok = false, error = v_said, reading = p_reading,
         items_seen = p_seen, items_landed = p_landed, items_superseded = p_superseded
   WHERE id = p_run AND finished_at IS NULL
  RETURNING connection_id INTO v_connection;
  IF v_connection IS NULL THEN RAISE EXCEPTION 'concierge_partner_miss: run % is not open', p_run; END IF;
  SELECT x.* INTO c FROM public.concierge_partner_connections x WHERE x.id = v_connection;

  -- This miss and the ones just before it, back to the last whole reading. A run that never finished counts.
  SELECT coalesce(max(w.started_at), '-infinity') INTO v_whole FROM public.concierge_partner_sync_runs w WHERE w.connection_id = v_connection AND w.ok;
  SELECT count(*) FILTER (WHERE r.ok IS NOT TRUE AND r.started_at > now() - interval '3 days'),
         count(*) FILTER (WHERE r.reading #>> '{refused,wants}' = 'signature')
    INTO v_misses, v_unsigned
    FROM public.concierge_partner_sync_runs r WHERE r.connection_id = v_connection AND r.started_at > v_whole;
  -- An open store's shop never asked to be read: once a day at most, and not again once it has said no.
  v_next := CASE WHEN NOT v_left_alone THEN now() + greatest(least(interval '3 hours' * power(2, least(greatest(v_misses, 1), 10) - 1), interval '24 hours'),
                             make_interval(secs => coalesce((p_reading #>> '{refused,retry_after_s}')::double precision, 0)),
                             CASE WHEN v_unsigned >= 3 AND p_reading #>> '{refused,wants}' = 'signature' THEN interval '7 days' END,
                             CASE WHEN c.open_store THEN interval '24 hours' END) END;
  UPDATE public.concierge_partner_connections
     SET status = CASE WHEN v_left_alone THEN 'revoked' ELSE 'error' END, last_error = v_said, last_sync_at = now(), last_sync_count = p_landed, next_sync_at = v_next, updated_at = now()
   WHERE id = v_connection AND status <> 'revoked';

  IF v_left_alone AND c.open_store AND c.channel = 'shopify' THEN
    -- What July's reading took from a web shop that this one has replaced has nothing behind it any more.
    PERFORM set_config('app.writer', 'concierge_partner_miss', true);
    UPDATE public.concierge_products l
       SET is_superseded = true, provenance = l.provenance || jsonb_build_object('closed_by_run', p_run,
             'closed_because', 'withdrawn: the shop has replaced the store this was read from, and the new one asks to be left alone')
     WHERE l.org_id = c.org_id AND l.method = 'woocommerce_store_api' AND l.source <> 'partner_feed' AND l.status = 'live' AND NOT l.is_superseded;
    -- Two shops that give the same no before any was read: the platform is answering, not the shop. The others are not asked.
    UPDATE public.concierge_partner_connections x
       SET status = 'revoked', next_sync_at = NULL, updated_at = now(), last_error = 'not asked: two other shops gave the same answer, ' || v_said
     WHERE x.open_store AND x.channel = 'shopify' AND x.status <> 'revoked'
       AND NOT EXISTS (SELECT 1 FROM public.concierge_partner_connections y WHERE y.open_store AND y.channel = 'shopify' AND y.read_whole_at IS NOT NULL)
       AND (SELECT count(DISTINCT r.connection_id) >= 2 FROM public.concierge_partner_sync_runs r JOIN public.concierge_partner_connections y ON y.id = r.connection_id
             WHERE y.open_store AND y.channel = 'shopify' AND r.reading #>> '{refused,wants}' = 'left_alone'
               AND r.reading #>> '{refused,status}' = p_reading #>> '{refused,status}');
  END IF;
  RETURN jsonb_build_object('ok', false, 'error', v_said, 'read', p_seen, 'landed', p_landed, 'superseded', p_superseded, 'next_sync_at', v_next);
END
$fn$;

CREATE OR REPLACE FUNCTION public.concierge_partner_claim_due() RETURNS TABLE(id uuid)
LANGUAGE sql SET search_path TO '' AS $fn$
  -- Put off while it is being read, so a run that dies is tried again in two hours (an open store: a day) and holds up no other shop.
  UPDATE public.concierge_partner_connections c SET next_sync_at = now() + CASE WHEN c.open_store THEN interval '1 day' ELSE interval '2 hours' END
   WHERE c.id = (SELECT d.id FROM public.concierge_partner_connections d
                  WHERE d.channel IN ('shopify', 'woocommerce') AND d.status IN ('connected', 'error') AND coalesce(d.endpoint, '') <> ''
                    AND (d.next_sync_at IS NULL OR d.next_sync_at <= now())
                  ORDER BY d.next_sync_at NULLS FIRST, d.id LIMIT 1 FOR UPDATE SKIP LOCKED)
  RETURNING c.id
$fn$;

-- One shop a tick, in this order, from half an hour after this file: by then the function that reads them is deployed too. The addresses are the
-- ones the shops give as their own (rel=canonical, read 2026-12-30), so no request is redirected. Terra's site, terramandarine.com, leads to
-- shopmandarine.com.
INSERT INTO public.concierge_partner_connections (org_id, channel, endpoint, mandate, status, sync_interval_minutes, next_sync_at, consent)
SELECT o.id, 'shopify', v.endpoint, 'display', 'connected', 4320, now() + v.wait::interval,
       '{"granted_via": "public_store_api", "note": "the product feed this shop publishes for anyone; the shop did not sign up; no sell mandate until signed"}'
  FROM (VALUES
    ('9aff9295-029b-4192-9ebb-eb692a052782', 'tawabart.com', '30 minutes'),
    ('44ba1d4b-eed6-47f5-a46e-6991a6d22639', 'www.pasha-stbarth.com', '31 minutes'),
    ('c658b2e4-4d43-4ac6-bcde-e0e59ae89d19', 'shopmandarine.com', '32 minutes'),
    ('3229a3e9-76a7-4750-bafc-fe7054d146c8', 'vanitarosa.com', '33 minutes'),
    ('9fcf0ff1-d0db-4dfa-b9bf-a390db5be01d', 'masterski-pilou.com', '34 minutes'),
    ('385e4f63-a729-40cd-b7f2-8823186d64ce', 'boutique.edenbeing.com', '35 minutes'),
    ('c49c0d02-0b79-4673-a841-521e145a76a6', 'paindesucre.com', '36 minutes'),
    ('5ca34408-c5ab-42bd-b541-cbbd1a16b509', 'artistsofstbarth.org', '37 minutes'),
    ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 'www.orlebarbrown.com', '38 minutes'),
    ('1435a8b6-6cb7-4519-bb75-975016d5c89d', 'cultgaia.com', '39 minutes')
  ) v(org, endpoint, wait)
  JOIN public.organizations o ON o.id = v.org::uuid
ON CONFLICT (org_id, channel) DO NOTHING;

COMMIT;
