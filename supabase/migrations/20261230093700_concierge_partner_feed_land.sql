-- A partner shop's feed lands in one step, in the currency the shop's own page names, and closes only what a whole reading misses.
--
-- WHY. Read on production and from the shops on 2026-12-30:
--   * 200 MC2 pieces are live twice. The sync superseded one row per call, and the run of 2026-09-24 ended partway through.
--   * The sync wrote EUR for every shop. Calypso and Poupette publish dollars. Jacques Zolty sells in euros, but Shopify converts a
--     feed to the money of the country that asks, and ours asked without naming one.
--   * From 2026-09-27 all five shops answered 429 to the first request, 13 to 16 times each, then the caller check answered 401
--     from 2026-10-14, and nothing reported either. The 429 is not about pace: it carries "accept-signature: ... web-bot-auth".
--     Shopify lets an automated reader at the feed only with a signature the shop's owner creates in its admin.
--
-- WHAT.
--   concierge_partner_connections.read_whole_at  when the shop's whole catalogue was last read and landed.
--   concierge_partner_sync_runs.reading          how the shop answered that run: its count, country, currency, the page that proved it.
--   concierge_products_one_live_feed_row         unique: one live reading per connection and piece.
--   concierge_products_feed_currency_read        a live feed price must be in the currency its own reading named.
--   concierge_partner_land()                     lands one run in one transaction: supersedes what changed, adds what is new, and closes what
--                                                the shop no longer publishes only when the count it read reaches the count the shop publishes.
--                                                A currency the shop's own page does not confirm lands nothing.
--   concierge_partner_miss()                     closes a run that did not read the whole shop: says why and when, and when to ask again
--                                                (what Retry-After asked, or 3, 6, 12, then 24 hours).
--   concierge_partner_claim_due()                one shop a tick, the longest overdue first.
--   concierge_partner_feeds_check()              the job's own check: fails while a feed we may read has not been read whole for two of
--                                                its intervals, and lists the shops whose owner has to sign us in first.
--   concierge_shelf_piece                        a piece is as current as its shop's last whole reading. Which rows it holds does not change.
--   cron concierge-partner-sync                  one shop at :23 and :53 (was every due shop at once at :23).
-- Rows written: 200 concierge_products rows superseded by their newer reading. Nothing is deleted, no price is changed in place.
--
-- UNDO. SELECT cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'concierge-partner-sync'), active := false);
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
SELECT set_config('app.writer', 'migration 20261230093700_concierge_partner_feed_land', true);

DO $$ BEGIN
  IF md5(pg_get_viewdef('public.concierge_shelf_piece'::regclass, true)) <> '21f0b927fa2d510eaa6462c84b6a90c7' THEN
    RAISE EXCEPTION 'concierge_shelf_piece changed since 2026-12-30: rebuild its replacement below on the live definition';
  END IF;
END $$;

ALTER TABLE public.concierge_partner_connections ADD COLUMN IF NOT EXISTS read_whole_at timestamptz;
COMMENT ON COLUMN public.concierge_partner_connections.read_whole_at IS
  'When the shop''s whole catalogue was last read and landed (concierge_partner_land). Every live row of this connection stood on the shop''s feed, as stored, at that time. Null: not since the feed is landed this way. last_sync_at is the last attempt, whatever came of it.';
ALTER TABLE public.concierge_partner_sync_runs ADD COLUMN IF NOT EXISTS reading jsonb;
COMMENT ON COLUMN public.concierge_partner_sync_runs.reading IS
  'How the shop answered: published (its own count), country and currency (its own), witness (the piece whose page named the price and currency), pages, ended, read, closed, and stopped or refused when the run did not finish. refused.wants = signature: the shop lets in only crawlers its owner has signed.';

-- The pieces live twice: the older reading gives way to the newer.
WITH l AS (
  SELECT id, first_value(id) OVER (PARTITION BY provenance->>'connection_id', provenance->>'external_id'
                                   ORDER BY observed_at DESC, created_at DESC, id) AS newest
    FROM public.concierge_products
   WHERE source = 'partner_feed' AND status = 'live' AND NOT is_superseded
     AND provenance->>'connection_id' IS NOT NULL AND provenance->>'external_id' IS NOT NULL
)
UPDATE public.concierge_products p SET is_superseded = true, superseded_by = l.newest
  FROM l WHERE l.id = p.id AND l.newest <> l.id;

CREATE UNIQUE INDEX IF NOT EXISTS concierge_products_one_live_feed_row
  ON public.concierge_products ((provenance->>'connection_id'), (provenance->>'external_id'))
  WHERE source = 'partner_feed' AND status = 'live' AND NOT is_superseded;

-- NOT VALID: the rows landed before today carry no such reading. They pass once they are superseded or closed.
ALTER TABLE public.concierge_products DROP CONSTRAINT IF EXISTS concierge_products_feed_currency_read;
ALTER TABLE public.concierge_products ADD CONSTRAINT concierge_products_feed_currency_read
  CHECK (source <> 'partner_feed' OR status <> 'live' OR is_superseded OR price IS NULL
         OR coalesce(currency = provenance->>'currency_read', false)) NOT VALID;

CREATE OR REPLACE FUNCTION public.concierge_partner_miss(
  p_run uuid, p_error text, p_reading jsonb DEFAULT '{}', p_seen integer DEFAULT 0, p_landed integer DEFAULT 0, p_superseded integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  v_connection uuid;
  v_misses integer;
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
  SELECT count(*) INTO v_misses FROM public.concierge_partner_sync_runs r
   WHERE r.connection_id = v_connection AND r.ok IS NOT TRUE AND r.started_at > now() - interval '3 days'
     AND r.started_at > coalesce((SELECT max(w.started_at) FROM public.concierge_partner_sync_runs w
                                   WHERE w.connection_id = v_connection AND w.ok), '-infinity'::timestamptz);
  v_next := now() + greatest(least(interval '3 hours' * power(2, least(greatest(v_misses, 1), 10) - 1), interval '24 hours'),
                             make_interval(secs => coalesce((p_reading #>> '{refused,retry_after_s}')::double precision, 0)));
  UPDATE public.concierge_partner_connections
     SET status = 'error', last_error = v_said, last_sync_at = now(), last_sync_count = p_landed, next_sync_at = v_next, updated_at = now()
   WHERE id = v_connection AND status <> 'revoked';
  RETURN jsonb_build_object('ok', false, 'error', v_said, 'read', p_seen, 'landed', p_landed, 'superseded', p_superseded, 'next_sync_at', v_next);
END
$fn$;
COMMENT ON FUNCTION public.concierge_partner_miss(uuid, text, jsonb, integer, integer, integer) IS
  'Closes a partner sync run that did not read the whole shop, writes what happened and when on the run and its connection, and sets the next try: the wait the shop asked for, or 3, 6, 12, then 24 hours, whichever is longer. Touches no product.';

CREATE OR REPLACE FUNCTION public.concierge_partner_land(p_run uuid, p_rows jsonb, p_reading jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  c public.concierge_partner_connections;
  v_currency text := p_reading->>'currency';
  v_method text := CASE WHEN p_reading->>'method' = 'shopify_admin_api' THEN 'shopify_admin_api' ELSE 'shopify_public_feed' END;
  v_rows integer; v_pieces integer; v_first timestamptz; v_priced boolean; v_vouched boolean;
  v_landed integer; v_superseded integer; v_closed integer := 0;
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
  RETURN jsonb_build_object('ok', true, 'read', v_rows, 'landed', v_landed, 'superseded', v_superseded, 'closed', v_closed,
                            'currency', v_currency, 'read_whole_at', v_first);
END
$fn$;
COMMENT ON FUNCTION public.concierge_partner_land(uuid, jsonb, jsonb) IS
  'Lands one reading of a partner shop''s feed in one transaction. p_rows: concierge_products fields per piece (name, description, kind, price, media, structured_data, observed_at, provenance.external_id and url). p_reading: published, ended, country, currency, witness {external_id, price, price_currency}. Changed pieces are superseded by their new row, new ones added, and missing ones closed only when the whole shop was read. Lands nothing when the witness does not confirm the currency.';

CREATE OR REPLACE FUNCTION public.concierge_partner_claim_due() RETURNS TABLE (id uuid)
LANGUAGE sql SET search_path TO '' AS $fn$
  -- Put off while it is being read, so a run that dies is tried again in two hours and holds up no other shop.
  UPDATE public.concierge_partner_connections c SET next_sync_at = now() + interval '2 hours'
   WHERE c.id = (SELECT d.id FROM public.concierge_partner_connections d
                  WHERE d.channel = 'shopify' AND d.status IN ('connected', 'error') AND coalesce(d.endpoint, '') <> ''
                    AND (d.next_sync_at IS NULL OR d.next_sync_at <= now())
                  ORDER BY d.next_sync_at NULLS FIRST, d.id LIMIT 1 FOR UPDATE SKIP LOCKED)
  RETURNING c.id
$fn$;
COMMENT ON FUNCTION public.concierge_partner_claim_due() IS
  'The one partner shop to read now, the longest overdue, or no row. Called by cron concierge-partner-sync, which sends it to the edge function concierge-partner.';

CREATE OR REPLACE FUNCTION public.concierge_partner_feeds_check() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE v_reading jsonb;
BEGIN
  WITH feed AS (
    SELECT c.endpoint, c.read_whole_at, c.last_error,
           coalesce(c.read_whole_at < now() - 2 * c.sync_interval_minutes * interval '1 minute', true) AS late,
           -- Its owner has not signed us in yet: nothing a job or an agent can repair. A signature the shop stops taking is a failure.
           c.credential_secret_id IS NULL AND coalesce(last.wants = 'signature', false) AS unsigned
      FROM public.concierge_partner_connections c
      LEFT JOIN LATERAL (SELECT r.reading #>> '{refused,wants}' AS wants FROM public.concierge_partner_sync_runs r
                          WHERE r.connection_id = c.id AND r.finished_at IS NOT NULL ORDER BY r.started_at DESC LIMIT 1) last ON true
     WHERE c.channel = 'shopify' AND c.status IN ('connected', 'error') AND coalesce(c.endpoint, '') <> ''
  )
  SELECT jsonb_build_object('status', CASE WHEN count(*) FILTER (WHERE late AND NOT unsigned) > 0 THEN 'failed' ELSE 'passed' END,
           'feeds', count(*), 'read_whole', count(*) FILTER (WHERE NOT late),
           'late', coalesce(jsonb_agg(jsonb_build_object('shop', endpoint, 'read_whole_at', read_whole_at, 'last_error', last_error) ORDER BY endpoint)
                            FILTER (WHERE late AND NOT unsigned), '[]'),
           'waiting_for_the_owner_to_sign', coalesce(jsonb_agg(endpoint ORDER BY endpoint) FILTER (WHERE late AND unsigned), '[]'))
    INTO v_reading FROM feed;
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('concierge-partner-sync', v_reading, now(), 0, now(), NULL, interval '30 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.concierge_partner_feeds_check() IS
  'The output check of concierge-partner-sync, stored in job_assay_readings: failed while a partner shop''s feed has not been read whole for two of its intervals. A shop that lets in only crawlers its owner has signed, and has given us no signature, is listed apart (waiting_for_the_owner_to_sign) and does not fail the job.';

REVOKE ALL ON FUNCTION public.concierge_partner_land(uuid, jsonb, jsonb), public.concierge_partner_miss(uuid, text, jsonb, integer, integer, integer),
  public.concierge_partner_claim_due(), public.concierge_partner_feeds_check() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_partner_land(uuid, jsonb, jsonb), public.concierge_partner_miss(uuid, text, jsonb, integer, integer, integer)
  TO service_role;

-- A piece the shop still publishes unchanged keeps its row and its date, so its price would leave the shelf after a week however often
-- the shop is read. The view gives the later of the two dates. Columns, rows and the printed-guide rule are those of 20261230063000.
CREATE OR REPLACE VIEW public.concierge_shelf_piece WITH (security_invoker = true) AS
SELECT cp.id, cp.org_id, cp.name, cp.description, cp.kind, cp.price, cp.currency, cp.method,
       greatest(cp.observed_at, feed.read_whole_at) AS observed_at, cp.provenance,
       cp.media, cp.structured_data, cp.created_at, cp.ctid AS written,
       coalesce(nullif(cp.structured_data->>'product_type', ''), nullif(cp.structured_data->>'section', '')) AS section
  FROM public.concierge_products cp
  LEFT JOIN public.concierge_partner_connections feed ON cp.source = 'partner_feed' AND feed.id::text = cp.provenance->>'connection_id'
 WHERE cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
   AND NOT (cp.method IS NOT DISTINCT FROM 'publication_ocr' AND (
     SELECT count(*) FILTER (WHERE o.own) * 2 >= count(*) FILTER (WHERE o.printed)
         OR coalesce(bool_or(o.own AND o.called = left(lower(regexp_replace(cp.name, '[^[:alnum:]]', '', 'g')), 16)), false)
       FROM (SELECT x.method IS NOT DISTINCT FROM 'publication_ocr' AS printed,
                    x.method IS DISTINCT FROM 'publication_ocr' AND x.observed_at > cp.observed_at AS own,
                    left(lower(regexp_replace(x.name, '[^[:alnum:]]', '', 'g')), 16) AS called
               FROM public.concierge_products x
              WHERE x.org_id = cp.org_id AND x.status = 'live' AND NOT coalesce(x.is_superseded, false) AND x.access_tier = 'public'
                AND coalesce(x.kind IN ('dish', 'drink'), false) = coalesce(cp.kind IN ('dish', 'drink'), false)) o));
REVOKE ALL ON public.concierge_shelf_piece FROM PUBLIC, anon, authenticated;
-- It runs as its owner: v_island_shelf, read signed out, reaches concierge_products through it.
ALTER VIEW public.concierge_shelf_piece RESET (security_invoker);
GRANT SELECT ON public.concierge_shelf_piece TO service_role;
COMMENT ON COLUMN public.concierge_shelf_piece.observed_at IS
  'When the piece was last seen as stored: its own reading, or the last whole reading of its shop''s feed (concierge_partner_connections.read_whole_at) when that is later.';

DO $job$
DECLARE v_job bigint;
BEGIN
  SELECT jobid INTO STRICT v_job FROM cron.job WHERE jobname = 'concierge-partner-sync';
  PERFORM cron.alter_job(job_id := v_job, schedule := '23,53 * * * *', command := $cmd$SELECT public.concierge_partner_feeds_check();
SELECT net.http_post(
    url := get_service_url() || '/functions/v1/concierge-partner',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || get_service_role_key_for_cron()),
    body := jsonb_build_object('action','sync','connection_id', due.id),
    timeout_milliseconds := 150000)
  FROM public.concierge_partner_claim_due() due;$cmd$);
END
$job$;
SELECT public.job_registry_set_budget('concierge-partner-sync', 5000, 3, 0.34, interval '6 hours', 0.01,
  'Two runs an hour, each queueing at most one web call. The old command, which queued up to five, took 120 to 292 ms (job_run_hourly, 2026-12-30 01:00Z to 05:00Z).',
  'migration 20261230093700_concierge_partner_feed_land');

NOTIFY pgrst, 'reload schema';
COMMIT;
