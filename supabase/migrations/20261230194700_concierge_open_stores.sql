-- Eight island shops with an open WooCommerce store are read every three days, and each of their pieces stands on the shelf once.
--
-- WHY. The pieces of twelve such shops were read once, on 2026-07-20. A price shows for seven days after it was read, so these 2,062 have
-- had none since July, and the photographs of four shops no longer load. That reading also took the listings of a translated store for
-- pieces: Kalinas shows 482 for 241 and Moon 151 for 76, once in French and once in English. Carla shows twelve pieces a second time,
-- without a price, from a reading of 3 July.
--
-- WHAT.
--   concierge_partner_connections  eight rows, channel 'woocommerce'. The shops did not sign up: mandate 'display', and consent says so. One
--                                  test on 2026-12-30: Carla's robots.txt allows the store API, which gave 609 pieces, all in euros. The
--                                  reader (supabase/functions/concierge-partner/store.ts) asks every shop's robots.txt first, each time.
--   concierge_partner_land         a store's pieces keep the method 'woocommerce_store_api' and T2, so concierge_product_bindable refuses
--                                  them. A price keeps its unit. What July left of the same shop gives way to the same product's new row,
--                                  and is closed once a whole reading no longer has it.
--   concierge_partner_miss         a shop that says no (401, 403, 451, robots.txt) is left alone: 'revoked', with its answer and the time. Any
--                                  other miss of a store is tried again after a day, not three hours.
--   concierge_partner_claim_due, concierge_partner_feeds_check  both channels. The check names the shops left alone. A shop just added is
--                                  late once twice its interval has passed, not from its first minute.
--   mag_shop_products              Carib Waterplay rents by the day. Such a price comes as rate {price, per}, and price stays null.
--   concierge_products             328 listings give way to the same piece's other row, below. None is deleted.
-- Left out: Siapoc (building supplies, no prices), Teledom, Com'y Media and Natural Delights, 54 pieces in all.
-- The function bodies are those of 20261230161200, 20261230162400, 20261230093700 and 20261230142300 but for the lines this names.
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
  -- An open store: its shop did not sign up, so its pieces are T2, which concierge_product_bindable refuses.
  v_store := c.channel = 'woocommerce';
  IF v_store THEN v_method := 'woocommerce_store_api'; END IF;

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
  -- A store can show its prices in the money of whoever asks. Another currency than its pieces have here lands nothing until somebody has looked.
  IF v_store AND v_priced THEN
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

  -- The one reading of 2026-07-20 left its own rows on a store's shelf. Each gives way to its product's row of today; a whole reading closes the rest.
  IF v_store THEN
    WITH earlier AS (
      SELECT l.id, n.id AS current_id
        FROM public.concierge_products l
        LEFT JOIN public.concierge_products n
          ON n.source = 'partner_feed' AND n.status = 'live' AND NOT n.is_superseded
         AND n.provenance->>'connection_id' = c.id::text AND n.provenance->>'external_id' = l.provenance->>'woo_product_id'
       WHERE l.org_id = c.org_id AND l.method = v_method AND l.source <> 'partner_feed' AND l.status = 'live' AND NOT l.is_superseded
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
                             (SELECT interval '24 hours' FROM public.concierge_partner_connections x WHERE x.id = v_connection AND x.channel = 'woocommerce')) END;
  UPDATE public.concierge_partner_connections
     SET status = CASE WHEN v_left_alone THEN 'revoked' ELSE 'error' END, last_error = v_said, last_sync_at = now(), last_sync_count = p_landed, next_sync_at = v_next, updated_at = now()
   WHERE id = v_connection AND status <> 'revoked';
  RETURN jsonb_build_object('ok', false, 'error', v_said, 'read', p_seen, 'landed', p_landed, 'superseded', p_superseded, 'next_sync_at', v_next);
END
$fn$;

CREATE OR REPLACE FUNCTION public.concierge_partner_claim_due() RETURNS TABLE(id uuid)
LANGUAGE sql SET search_path TO '' AS $fn$
  -- Put off while it is being read, so a run that dies is tried again in two hours (an open store: a day) and holds up no other shop.
  UPDATE public.concierge_partner_connections c SET next_sync_at = now() + CASE c.channel WHEN 'woocommerce' THEN interval '1 day' ELSE interval '2 hours' END
   WHERE c.id = (SELECT d.id FROM public.concierge_partner_connections d
                  WHERE d.channel IN ('shopify', 'woocommerce') AND d.status IN ('connected', 'error') AND coalesce(d.endpoint, '') <> ''
                    AND (d.next_sync_at IS NULL OR d.next_sync_at <= now())
                  ORDER BY d.next_sync_at NULLS FIRST, d.id LIMIT 1 FOR UPDATE SKIP LOCKED)
  RETURNING c.id
$fn$;

CREATE OR REPLACE FUNCTION public.concierge_partner_feeds_check()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE v_reading jsonb;
BEGIN
  -- A shop just added is late once twice its interval has passed without a whole reading. One that told us no is named, and not late.
  SELECT jsonb_build_object('status', CASE WHEN bool_or(late) THEN 'failed' ELSE 'passed' END,
           'feeds', count(*) FILTER (WHERE NOT left_alone), 'read_whole', count(*) FILTER (WHERE read_whole_at IS NOT NULL AND NOT late AND NOT left_alone),
           'left_alone', coalesce(jsonb_agg(jsonb_build_object('shop', endpoint, 'last_error', last_error) ORDER BY endpoint) FILTER (WHERE left_alone), '[]'),
           'late', coalesce(jsonb_agg(jsonb_build_object('shop', endpoint, 'read_whole_at', read_whole_at, 'last_error', last_error) ORDER BY endpoint)
                            FILTER (WHERE late), '[]'))
    INTO v_reading
    FROM (SELECT c.endpoint, c.read_whole_at, c.last_error, c.status = 'revoked' AS left_alone,
                 c.status <> 'revoked' AND coalesce(c.read_whole_at, c.created_at) < now() - 2 * c.sync_interval_minutes * interval '1 minute' AS late
            FROM public.concierge_partner_connections c
           WHERE c.channel IN ('shopify', 'woocommerce') AND c.status IN ('connected', 'error', 'revoked') AND coalesce(c.endpoint, '') <> '') feed;
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('concierge-partner-sync', v_reading, now(), 0, now(), NULL, interval '30 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;

  -- One episode per shop, from the first run that failed until the shop is read whole. One that is no longer asked is closed.
  PERFORM public.job_health_failure_step('concierge-partner-sync', coalesce(f.check_key, h.check_key), f.check_key IS NOT NULL, now(), f.reading)
     FROM (SELECT 'item:' || btrim(regexp_replace(lower(c.endpoint), '[^a-z0-9]+', '-', 'g'), '-') AS check_key,
                  jsonb_build_object('status', 'failed', 'reason', CASE c.status WHEN 'error' THEN 'last_run_failed' ELSE 'not_read_whole' END,
                                     'checked_at', now(), 'shop', c.endpoint, 'last_error', c.last_error, 'read_whole_at', c.read_whole_at,
                                     'next_sync_at', c.next_sync_at) AS reading
             FROM public.concierge_partner_connections c
            WHERE c.channel IN ('shopify', 'woocommerce') AND coalesce(c.endpoint, '') <> '' AND (c.status = 'error' OR c.status = 'connected'
                  AND coalesce(c.read_whole_at, c.created_at) < now() - 2 * c.sync_interval_minutes * interval '1 minute')) f
     FULL JOIN (SELECT o.check_key FROM public.job_health_failures o
                 WHERE o.jobname = 'concierge-partner-sync' AND o.check_key LIKE 'item:%' AND o.cleared_at IS NULL) h ON h.check_key = f.check_key;
  RETURN v_reading;
END
$fn$;

CREATE OR REPLACE FUNCTION public.mag_shop_products(p_org uuid, p_type text DEFAULT NULL::text, p_brand text DEFAULT NULL::text, p_with_media boolean DEFAULT false, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price'::text, p_id uuid DEFAULT NULL::uuid, p_name_starts text DEFAULT NULL::text)
RETURNS json LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  -- The piece a link names, or the row that has taken its place since: a price or stock that changes gives a piece a new row.
  WITH RECURSIVE link AS (
    SELECT p.id, p.superseded_by, 0 AS step FROM concierge_products p WHERE p.id = p_id AND p.org_id = p_org
    UNION ALL
    SELECT p.id, p.superseded_by, l.step + 1 FROM link l JOIN concierge_products p ON p.id = l.superseded_by AND p.org_id = p_org WHERE l.step < 2000
  ), shelf AS (
    SELECT cp.id, cp.name, cp.description, cp.currency, cp.media, cp.observed_at, cp.provenance->>'url' AS url,
           CASE WHEN fresh.ok THEN cp.price END AS price, fresh.ok AS is_fresh, cp.structured_data AS facts,
           (cp.media IS NOT NULL AND cp.media <> '{}'::jsonb AND cp.media <> '[]'::jsonb) AS has_media
      FROM concierge_shelf_piece cp
     CROSS JOIN LATERAL (SELECT coalesce(cp.observed_at >= now() - interval '7 days', false) AS ok) fresh
     WHERE cp.org_id = p_org
       AND (p_type IS NULL OR cp.section = p_type)
       AND (p_brand IS NULL OR mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
       AND (p_id IS NULL OR cp.id = (SELECT l.id FROM link l ORDER BY l.step DESC LIMIT 1))
       AND (p_name_starts IS NULL OR starts_with(lower(cp.name), lower(p_name_starts)))
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', mag_shelf_text(description),
               'price', CASE WHEN per = 'each' THEN price END, 'rate', CASE WHEN per <> 'each' AND price IS NOT NULL THEN json_build_object('price', price, 'per', per) END,
               'currency', currency, 'media', media, 'structured_data',
               (SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
                  FROM jsonb_each(CASE WHEN jsonb_typeof(facts) = 'object' THEN facts ELSE '{}'::jsonb END) f
                 WHERE f.key IN ('product_type', 'section', 'brand', 'vendor', 'colors', 'variant_count')
                    OR (is_fresh AND f.key IN ('price_min', 'price_max', 'compare_at_price', 'available', 'availability'))),
               'provenance', json_build_object('url', url), 'observed_at', observed_at))
        FROM (SELECT * FROM filtered
               ORDER BY CASE WHEN p_order = 'name' THEN name END ASC,
                        CASE WHEN p_order <> 'name' THEN price END ASC NULLS LAST, name ASC, id ASC
               LIMIT least(greatest(coalesce(p_limit, 60), 0), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) page
         -- What the price buys: one piece, or a day of it.
         CROSS JOIN LATERAL (SELECT coalesce((SELECT u.price_unit FROM concierge_products u WHERE u.id = page.id), 'each') AS per) unit),
      '[]'::json));
$function$;

-- One piece, one row. A French listing gives way to the English one with the same article number or the same first photograph (302 pairs), or
-- to the one matched to it by eye on 2026-12-30: 14 pearls of Kalinas whose photograph was uploaded twice, each with a price of its own.
SELECT set_config('app.writer', 'migration 20261230194700_concierge_open_stores', true);
WITH listing AS (
  SELECT p.id, p.org_id, p.provenance->>'url' ~ '^https?://[^/]+/en/' AS english, p.provenance->>'woo_product_id' AS product,
         coalesce(nullif(p.provenance->>'sku', ''), p.media #>> '{0,url}') AS sign
    FROM public.concierge_products p
   WHERE p.org_id IN ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 'd15f4074-0edb-4f71-b1ee-3088119387d8')
     AND p.method = 'woocommerce_store_api' AND p.source <> 'partner_feed' AND p.status = 'live' AND NOT p.is_superseded
)
UPDATE public.concierge_products l
   SET is_superseded = true, superseded_by = e.id,
       provenance = l.provenance || jsonb_build_object('closed_because', 'the same piece, listed a second time in the shop''s other language')
  FROM listing f
  JOIN listing e ON e.org_id = f.org_id AND e.english AND (e.sign = f.sign OR (f.product, e.product) IN (
       ('52632', '54136'), ('52638', '54086'), ('52639', '54088'), ('52773', '54240'), ('52847', '54299'), ('53110', '54437'), ('53113', '54540'),
       ('53119', '54445'), ('53392', '54423'), ('53602', '54546'), ('53644', '54578'), ('53699', '54619'), ('53704', '54640'), ('56850', '57213')))
 WHERE l.id = f.id AND NOT f.english;

-- Carla's twelve of 3 July carry no price and only the shop's front page. Each has the name of a product read on 20 July, dashes and one
-- doubled word aside.
UPDATE public.concierge_products l
   SET is_superseded = true, superseded_by = n.id,
       provenance = l.provenance || jsonb_build_object('closed_because', 'the same piece, by its name, was read from the shop''s own store on 2026-07-20')
  FROM public.concierge_products n
 WHERE l.org_id = '535fd1da-5dae-4375-9aaa-4486e08f632c' AND l.method = 'agent_scrape' AND l.status = 'live' AND NOT l.is_superseded
   AND n.org_id = l.org_id AND n.method = 'woocommerce_store_api' AND n.status = 'live' AND NOT n.is_superseded
   AND lower(regexp_replace(n.name, '[^[:alnum:]]', '', 'g')) = replace(lower(regexp_replace(l.name, '[^[:alnum:]]', '', 'g')), 'lenseslenses', 'lenses');

-- One shop a tick, in this order, an hour after this file: by then the function that reads them is deployed too. A shop is read once a day at
-- most, and Carla was asked twice by hand on 2026-12-30, so it waits for the next day.
INSERT INTO public.concierge_partner_connections (org_id, channel, endpoint, mandate, status, sync_interval_minutes, next_sync_at, consent)
SELECT o.id, 'woocommerce', v.endpoint, 'display', 'connected', 4320, now() + v.wait::interval,
       '{"granted_via": "public_store_api", "note": "the store API this shop publishes for anyone; the shop did not sign up; no sell mandate until signed"}'
  FROM (VALUES
    ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 'www.kalinasperles.com', '60 minutes'),
    ('d15f4074-0edb-4f71-b1ee-3088119387d8', 'www.moonstbarth.com', '61 minutes'),
    ('68ad11fe-281e-42cd-b5e3-79f7c19390ec', 'maisonpelican.com', '62 minutes'),
    ('36694bd9-4381-439f-a877-f35afab82a07', 'www.julyonthemoon.com', '63 minutes'),
    ('9aff9295-029b-4192-9ebb-eb692a052782', 'www.tawabart.com', '64 minutes'),
    ('e033ee9d-a6fb-47e8-9496-74fcdad144c8', 'www.ngcreationstbarth.com', '65 minutes'),
    ('d8064ea5-0825-4e3b-b037-8ddb3daad224', 'caribwaterplay.com', '66 minutes'),
    ('535fd1da-5dae-4375-9aaa-4486e08f632c', 'carla-saintbarth.com', '24 hours')
  ) v(org, endpoint, wait)
  JOIN public.organizations o ON o.id = v.org::uuid
ON CONFLICT (org_id, channel) DO NOTHING;

COMMIT;
