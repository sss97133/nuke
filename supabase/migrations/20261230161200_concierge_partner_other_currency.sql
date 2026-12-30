-- concierge_partner_close_other_currency: once a shop is read whole in its own currency, its rows in another one are closed.
--
-- Until 2026-12-30 every partner price was saved as euros (20261230093700 says why). 20261230094100 corrected the live rows. It left 799
-- that an earlier sync had already closed (status 'retired') and nothing had replaced: 786 of Poupette, read 2 July to 7 August, and 13 of
-- Calypso, read 2 July. No guest sees them, but anyone reading concierge_products for rows not superseded finds a dollar shop with euros.
-- They were dollars: of 546 Poupette rows whose piece the shop publishes today, every one is today's dollar price, or the same before a
-- cut of 30% or 50% (ratio 1.00, 1.43 or 2.00: 51, 212 and 283 rows; read only, 2026-12-30 10:59 UTC).
--
-- A row whose piece is on the shelf gives way to the piece's current row. The others are closed as withdrawn by the whole reading that did
-- not contain them. Both keep their text, price and date, and say why in provenance (closed_by_run, closed_because).
-- concierge_partner_land calls it after every whole reading. Its body is that of 20261230093700 with that one call added.
-- Rows changed here: 799 in concierge_products (548 replaced, 251 withdrawn, as counted on 2026-12-30). None is added or deleted.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

CREATE OR REPLACE FUNCTION public.concierge_partner_close_other_currency(p_run uuid) RETURNS integer
LANGUAGE sql SET search_path TO '' AS $fn$
  WITH whole AS (
    SELECT r.connection_id::text AS shop, r.reading->>'currency' AS currency
      FROM public.concierge_partner_sync_runs r WHERE r.id = p_run AND r.ok AND r.reading->>'currency' ~ '^[A-Z]{3}$'
  ), other AS (
    -- A piece a person has put in review or quarantine stays there.
    SELECT l.id, w.currency,
           (SELECT n.id FROM public.concierge_products n
             WHERE n.source = 'partner_feed' AND n.status = 'live' AND NOT n.is_superseded AND n.currency = w.currency
               AND n.provenance->>'connection_id' = w.shop AND n.provenance->>'external_id' = l.provenance->>'external_id') AS current_id
      FROM whole w
      JOIN public.concierge_products l ON l.source = 'partner_feed' AND l.status IN ('live', 'retired') AND NOT l.is_superseded
       AND l.provenance->>'connection_id' = w.shop AND l.currency <> w.currency
  ), closed AS (
    UPDATE public.concierge_products l
       SET is_superseded = true, superseded_by = o.current_id,
           provenance = l.provenance || jsonb_build_object('closed_by_run', p_run, 'closed_because', CASE WHEN o.current_id IS NULL
             THEN 'withdrawn: the whole shop was read in ' || o.currency || ', its own currency, without this piece'
             ELSE 'the same piece was read again in the shop''s own currency, ' || o.currency END)
      FROM other o WHERE l.id = o.id
    RETURNING 1
  )
  SELECT count(*)::integer FROM closed
$fn$;
REVOKE ALL ON FUNCTION public.concierge_partner_close_other_currency(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_partner_close_other_currency(uuid) TO service_role;
COMMENT ON FUNCTION public.concierge_partner_close_other_currency(uuid) IS
  'For a run that read a partner shop whole: closes that shop''s rows still open in another currency than the one read. Each gives way to its piece''s current row, or, when the shop no longer publishes the piece, is closed as withdrawn. Returns how many. Called by concierge_partner_land.';

CREATE OR REPLACE FUNCTION public.concierge_partner_land(p_run uuid, p_rows jsonb, p_reading jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  c public.concierge_partner_connections;
  v_currency text := p_reading->>'currency';
  v_method text := CASE WHEN p_reading->>'method' = 'shopify_admin_api' THEN 'shopify_admin_api' ELSE 'shopify_public_feed' END;
  v_rows integer; v_pieces integer; v_first timestamptz; v_priced boolean; v_vouched boolean;
  v_landed integer; v_superseded integer; v_closed integer := 0; v_other integer;
  v_whole boolean;
  v_reading jsonb;
BEGIN
  SELECT x.* INTO c FROM public.concierge_partner_sync_runs r JOIN public.concierge_partner_connections x ON x.id = r.connection_id
   WHERE r.id = p_run AND r.finished_at IS NULL FOR UPDATE OF x;
  IF NOT FOUND THEN RAISE EXCEPTION 'concierge_partner_land: run % is not open', p_run; END IF;
  PERFORM set_config('app.writer', 'concierge_partner_land', true);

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

  WITH incoming AS MATERIALIZED (
    -- What is new, or says something else than its live row. A piece a person has put in review or quarantine stays there.
    SELECT gen_random_uuid() AS new_id, l.id AS old_id, coalesce(l.access_tier, c.access_tier_default) AS tier,
           n.name, n.description, n.kind, n.price, n.observed_at, n.provenance, n.media, n.structured_data
      FROM jsonb_populate_recordset(NULL::public.concierge_products, p_rows) n
      LEFT JOIN public.concierge_products l
        ON l.source = 'partner_feed' AND l.status = 'live' AND NOT l.is_superseded
       AND l.provenance->>'connection_id' = c.id::text AND l.provenance->>'external_id' = n.provenance->>'external_id'
     WHERE (l.id IS NULL
            OR (l.name, l.description, l.kind, l.price, l.currency, l.provenance->>'currency_read', l.media, l.structured_data, l.provenance->>'url', l.method)
               IS DISTINCT FROM (n.name, n.description, n.kind, n.price, v_currency, v_currency, n.media, n.structured_data, n.provenance->>'url', v_method))
       AND NOT EXISTS (SELECT 1 FROM public.concierge_products h
                        WHERE h.source = 'partner_feed' AND h.status IN ('review', 'quarantined') AND NOT h.is_superseded
                          AND h.provenance->>'connection_id' = c.id::text AND h.provenance->>'external_id' = n.provenance->>'external_id')
  ), gave_way AS (
    UPDATE public.concierge_products l SET is_superseded = true, superseded_by = i.new_id FROM incoming i WHERE l.id = i.old_id RETURNING l.id
  ), landed AS (
    -- Joined to gave_way, so a piece's old row is closed before its new one is written.
    INSERT INTO public.concierge_products (id, org_id, name, description, kind, price, currency, price_unit, source, method, observed_at, trust,
                                           confidence_score, provenance, media, structured_data, access_tier, status)
    SELECT i.new_id, c.org_id, i.name, i.description, i.kind, i.price, v_currency, 'each', 'partner_feed', v_method, i.observed_at, 'T1',
           CASE v_method WHEN 'shopify_admin_api' THEN 0.99 ELSE 0.95 END,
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

  v_reading := p_reading || jsonb_build_object('read', v_rows, 'closed', v_closed);
  IF NOT v_whole THEN
    RETURN public.concierge_partner_miss(p_run, coalesce(p_reading->>'stopped', 'not the whole shop') || '; read ' || v_rows || ' of '
      || coalesce(p_reading->>'published', 'an unknown number of') || ' published pieces, closed none', v_reading, v_rows, v_landed, v_superseded);
  END IF;
  UPDATE public.concierge_partner_sync_runs
     SET finished_at = now(), ok = true, error = NULL, reading = v_reading,
         items_seen = v_rows, items_landed = v_landed, items_superseded = v_superseded + v_closed
   WHERE id = p_run;
  UPDATE public.concierge_partner_connections
     SET status = 'connected', last_error = NULL, read_whole_at = v_first, last_sync_at = now(), last_sync_count = v_landed,
         next_sync_at = now() + c.sync_interval_minutes * interval '1 minute', updated_at = now()
   WHERE id = c.id AND status <> 'revoked';
  v_other := public.concierge_partner_close_other_currency(p_run);
  RETURN jsonb_build_object('ok', true, 'read', v_rows, 'landed', v_landed, 'superseded', v_superseded, 'closed', v_closed,
                            'closed_other_currency', v_other, 'currency', v_currency, 'read_whole_at', v_first);
END
$fn$;

-- The rows that stand open now, closed by the last whole reading of their shop.
SELECT set_config('app.writer', 'migration 20261230161200_concierge_partner_other_currency', true);
SELECT public.concierge_partner_close_other_currency(w.id)
  FROM public.concierge_partner_connections c
 CROSS JOIN LATERAL (SELECT r.id FROM public.concierge_partner_sync_runs r
                      WHERE r.connection_id = c.id AND r.ok AND r.reading ? 'currency' ORDER BY r.started_at DESC LIMIT 1) w
 WHERE c.channel = 'shopify';

COMMIT;
