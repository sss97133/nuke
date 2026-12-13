-- Vehicle parse repairs (20261213053900; replaces 20261213035300, which never applied: its CREATE TABLE took the
-- foreign key's lock on vehicles inline and timed out after 5 s, deploy run 49061040502): rules that find a badly parsed public-facing vehicle row, a queue of the cited
-- corrections they propose, and a tick that applies each through the sanctioned writers.
--
-- WHY. 2026-12-12 audit (vehicle_parse_defect_daily): legacy extractor versions left rows no current extractor rewrites:
-- Mecum Road Art lots typed as vehicles (2,154 public; 1,477 of the 1,690 sub-$500 Mecum "sales" on the family map),
-- a classiccars.com dealer's stock numbers in vin (3-letter prefix + digits on 1981+ cars), jamesedition.com rows whose
-- stored page was the marketplace landing page and whose amount (exactly $37,000,000 on 8 rows) is not the listing's.
-- A bulk UPDATE on vehicles times out (55 indexes and its triggers) and no extractor will revisit these rows.
--
-- ROWS.
--  1. vehicle_parse_repair_candidates(lo, hi): the rules. One SELECT per repair over the vehicles in (lo, hi], each row
--     a (vehicle, repair, writer, corrections, source, reason). A new repair is a new branch here plus a
--     rules_version bump; a rule never writes.
--  2. vehicle_parse_repair_queue: one row per (vehicle, repair), pending until the tick hands it to its writer:
--     correct_vehicle_sale_provenance_batch (listing_kind, sale_price, asking_price, year, make, model) or
--     correct_vehicle_vin. The writer's answer is kept (applied / noop / stale / held / refused with the error).
--     A (vehicle, repair) is proposed once: a refused or stale row is not retried by the sweep.
--  3. vehicle_parse_repair_sweep(n): walks vehicles in primary-key order, n rows a call, and queues the candidates.
--     A new rules_version restarts the walk and runs it every minute until one full pass is done; after that the walk
--     advances on minutes divisible by 10, so a row that arrives wrong later is found within a day.
--  4. vehicle_parse_repair_tick(n): applies up to n pending rows, one writer call each inside its own exception block,
--     stops at 8 s (its row locks on vehicles end with the call, so DDL on vehicles is never held off for long). Yields to closing auctions (auction_close_yield).
--  5. crons vehicle-parse-repair-sweep and vehicle-parse-repair (every minute).
-- Revert: unschedule both crons; drop the three functions and the two tables. Applied corrections are reverted from
-- superseded_rows / the writers' audit, not from here.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.vehicle_parse_repair_queue (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  -- guardrail-allow(center-key-fk): vehicle_parse_repair_queue.vehicle_id: keyed to vehicles(id) by the ALTER TABLE at the end of this file, with short lock waits
  vehicle_id  uuid        NOT NULL,
  repair      text        NOT NULL,
  writer      text        NOT NULL CHECK (writer IN ('correct_vehicle_sale_provenance_batch', 'correct_vehicle_vin')),
  corrections jsonb       NOT NULL,
  source      jsonb       NOT NULL CHECK (source ? 'type' AND source ? 'ref'),
  reason      text        NOT NULL CHECK (length(btrim(reason)) >= 10),
  status      text        NOT NULL DEFAULT 'pending'
              CHECK (status IN ('pending', 'applied', 'noop', 'stale', 'held', 'missing', 'refused')),
  result      jsonb,
  queued_at   timestamptz NOT NULL DEFAULT now(),
  done_at     timestamptz,
  UNIQUE (vehicle_id, repair)
);
CREATE INDEX IF NOT EXISTS vehicle_parse_repair_queue_pending ON public.vehicle_parse_repair_queue (id) WHERE status = 'pending';
COMMENT ON TABLE public.vehicle_parse_repair_queue IS
  'Cited corrections proposed for badly parsed vehicle rows by vehicle_parse_repair_candidates (grain: vehicle x repair). Queued by vehicle_parse_repair_sweep, applied by vehicle_parse_repair_tick through correct_vehicle_sale_provenance_batch or correct_vehicle_vin; status and result hold the writer''s answer.';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.repair IS 'Rule key in vehicle_parse_repair_candidates that proposed the row.';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.writer IS 'Sanctioned writer the tick calls for this row.';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.corrections IS 'field -> {value, expected}: the batch writer''s corrections object; for correct_vehicle_vin the single key vin.';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.source IS 'Citation handed to the writer (type, ref and what was read there).';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.reason IS 'Plain-words reason handed to the writer.';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.status IS 'pending, then the writer''s answer: applied, noop (already so), stale (live value moved), held (VIN held by another row), missing, refused (writer raised; error in result).';
COMMENT ON COLUMN public.vehicle_parse_repair_queue.result IS 'The writer''s returned JSON, or {error} when it raised.';
ALTER TABLE public.vehicle_parse_repair_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_parse_repair_queue FROM anon, authenticated;

CREATE TABLE IF NOT EXISTS public.vehicle_parse_repair_cursor (
  singleton        boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  rules_version    text        NOT NULL,
  last_id          uuid        NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
  passes_done      integer     NOT NULL DEFAULT 0,
  pass_started_at  timestamptz NOT NULL DEFAULT now(),
  last_pass_done_at timestamptz,
  updated_at       timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_parse_repair_cursor IS
  'Where vehicle_parse_repair_sweep stands in its primary-key walk of vehicles (one row). passes_done counts full passes under the current rules_version; a new version restarts the walk.';
ALTER TABLE public.vehicle_parse_repair_cursor ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_parse_repair_cursor FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_rules_version() RETURNS text LANGUAGE sql IMMUTABLE AS $fn$ SELECT '20261213053900'::text $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_candidates(p_lo uuid, p_hi uuid)
RETURNS TABLE (vehicle_id uuid, repair text, writer text, corrections jsonb, source jsonb, reason text)
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  -- Mecum Road Art: the house's own category for signs, pumps, pedal cars, engines and displays
  SELECT v.id, 'mecum_road_art_not_a_vehicle', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind)),
         jsonb_build_object('type', 'house_category', 'ref', coalesce('vehicle_events/' || e.id, v.discovery_url, v.listing_url, 'vehicles/' || v.id),
                            'url', coalesce(e.source_url, v.discovery_url, v.listing_url), 'category', 'Road Art',
                            'read_from', CASE WHEN e.id IS NOT NULL THEN 'vehicle_events.metadata.body_style' ELSE 'vehicles.body_style' END),
         'Mecum catalogues this lot under Road Art (memorabilia, signs, engines, displays), not as a vehicle'
    FROM public.vehicles v
    LEFT JOIN LATERAL (SELECT ev.id, ev.source_url FROM public.vehicle_events ev
                        WHERE ev.vehicle_id = v.id AND ev.source_platform = 'mecum' AND ev.metadata ->> 'body_style' = 'Road Art'
                        ORDER BY ev.id LIMIT 1) e ON true
   WHERE v.id > p_lo AND v.id <= p_hi AND v.auction_source = 'mecum' AND v.listing_kind = 'vehicle'
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND (v.body_style = 'Road Art' OR e.id IS NOT NULL)
     AND (v.vin IS NULL OR length(btrim(v.vin)) <> 17)
  UNION ALL
  -- a dealer's stock number in the vin field of a 1981+ car (3 letters, optional dash, 3-5 digits, sometimes zero-padded)
  SELECT v.id, 'dealer_stock_number_in_vin', 'correct_vehicle_vin',
         jsonb_build_object('vin', jsonb_build_object('value', NULL, 'expected', v.vin)),
         jsonb_build_object('type', 'listing', 'ref', coalesce(v.listing_url, v.discovery_url, 'vehicles/' || v.id),
                            'finding', 'the stored value is the dealer''s stock number (three letters and three to five digits), not a chassis number: a ' || v.year || ' vehicle carries a 17-character VIN'),
         'classiccars.com dealer stock number was read into vin; the VIN is unknown'
    FROM public.vehicles v
   WHERE v.id > p_lo AND v.id <= p_hi AND v.auction_source = 'classiccars' AND v.year >= 1981
     AND v.vin ~ '^(0{5,})?[A-Z]{3}-?[0-9]{3,5}$'
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
  UNION ALL
  -- jamesedition.com: the stored page is the marketplace landing page or its not-found page, so the amount is not this listing's
  SELECT v.id, 'jamesedition_landing_page_amount', 'correct_vehicle_sale_provenance_batch',
         CASE WHEN v.sale_price IS NOT NULL THEN jsonb_build_object('sale_price', jsonb_build_object('value', NULL, 'expected', v.sale_price)) ELSE '{}'::jsonb END
         || CASE WHEN v.asking_price IS NOT NULL THEN jsonb_build_object('asking_price', jsonb_build_object('value', NULL, 'expected', v.asking_price)) ELSE '{}'::jsonb END,
         jsonb_build_object('type', 'stored_page_title', 'ref', coalesce(v.discovery_url, v.listing_url), 'title', v.title,
                            'finding', 'the page stored for this listing is the marketplace landing or not-found page; no amount on it belongs to this listing'),
         'jamesedition.com amount was read from the landing page, not the listing; the price is unknown'
    FROM public.vehicles v
   WHERE v.id > p_lo AND v.id <= p_hi
     AND coalesce(v.discovery_url, v.listing_url) ~ '^https?://(www\.)?jamesedition\.com/'
     AND v.title ~ '^(The World''s\s+Luxury Marketplace|Hmm, we can.t find that page\.?)$'
     AND (v.sale_price IS NOT NULL OR v.asking_price IS NOT NULL)
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
$fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_candidates(uuid, uuid) IS
  'The parse repair rules: for the vehicles with id in (lo, hi], each cited correction a rule proposes (repair key, writer, corrections, source, reason). Read by vehicle_parse_repair_sweep; writes nothing.';

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_sweep(p_n integer DEFAULT 20000)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE c public.vehicle_parse_repair_cursor%ROWTYPE; v_hi uuid; v_queued integer; v_done boolean := false;
BEGIN
  INSERT INTO public.vehicle_parse_repair_cursor (rules_version) VALUES (public.vehicle_parse_repair_rules_version())
  ON CONFLICT (singleton) DO NOTHING;
  SELECT * INTO c FROM public.vehicle_parse_repair_cursor FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('skipped', 'another sweep holds the cursor'); END IF;
  IF c.rules_version <> public.vehicle_parse_repair_rules_version() THEN
    c.rules_version := public.vehicle_parse_repair_rules_version();
    c.last_id := '00000000-0000-0000-0000-000000000000'; c.passes_done := 0; c.pass_started_at := now();
  ELSIF c.passes_done > 0 AND extract(minute FROM now())::int % 10 <> 0 THEN
    RETURN jsonb_build_object('skipped', 'steady state: advances on minutes divisible by 10');
  END IF;
  SELECT v.id INTO v_hi FROM public.vehicles v WHERE v.id > c.last_id ORDER BY v.id OFFSET greatest(p_n, 1) - 1 LIMIT 1;
  IF v_hi IS NULL THEN v_hi := 'ffffffff-ffff-ffff-ffff-ffffffffffff'; v_done := true; END IF;
  INSERT INTO public.vehicle_parse_repair_queue (vehicle_id, repair, writer, corrections, source, reason)
  SELECT k.vehicle_id, k.repair, k.writer, k.corrections, k.source, k.reason
    FROM public.vehicle_parse_repair_candidates(c.last_id, v_hi) k
   WHERE k.corrections <> '{}'::jsonb
  ON CONFLICT (vehicle_id, repair) DO NOTHING;
  GET DIAGNOSTICS v_queued = ROW_COUNT;
  UPDATE public.vehicle_parse_repair_cursor SET
    rules_version = c.rules_version,
    last_id = CASE WHEN v_done THEN '00000000-0000-0000-0000-000000000000'::uuid ELSE v_hi END,
    passes_done = c.passes_done + CASE WHEN v_done THEN 1 ELSE 0 END,
    pass_started_at = CASE WHEN v_done THEN now() ELSE c.pass_started_at END,
    last_pass_done_at = CASE WHEN v_done THEN now() ELSE last_pass_done_at END,
    updated_at = now();
  RETURN jsonb_build_object('queued', v_queued, 'from', c.last_id, 'to', v_hi, 'pass_done', v_done);
END $fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_sweep(integer) IS
  'Advances the primary-key walk of vehicles by n rows and queues what vehicle_parse_repair_candidates proposes for them (once per vehicle x repair). Cron vehicle-parse-repair-sweep.';

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_tick(p_n integer DEFAULT 100)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE q record; v_res jsonb; v_status text; v_t0 timestamptz := clock_timestamp(); v_counts jsonb := '{}'::jsonb;
BEGIN
  FOR q IN SELECT * FROM public.vehicle_parse_repair_queue WHERE status = 'pending' ORDER BY id LIMIT greatest(p_n, 1) FOR UPDATE SKIP LOCKED
  LOOP
    EXIT WHEN clock_timestamp() - v_t0 > interval '8 seconds';  -- short: the writers' row locks on vehicles end with this call
    BEGIN
      IF q.writer = 'correct_vehicle_vin' THEN
        v_res := public.correct_vehicle_vin(q.vehicle_id, q.corrections -> 'vin' ->> 'expected', q.corrections -> 'vin' ->> 'value',
                   q.source || jsonb_build_object('asserted_by', 'vehicle_parse_repair:' || q.repair), q.reason);
        v_status := CASE v_res ->> 'status' WHEN 'corrected' THEN 'applied' WHEN 'stale' THEN 'stale' WHEN 'held_by' THEN 'held'
                                           WHEN 'not_found' THEN 'missing' ELSE 'refused' END;
      ELSE
        v_res := public.correct_vehicle_sale_provenance_batch(
                   jsonb_build_array(jsonb_build_object('vehicle_id', q.vehicle_id, 'corrections', q.corrections, 'reason', q.reason,
                     'source', q.source || jsonb_build_object('run_id', 'vehicle_parse_repair:' || q.repair))),
                   'vehicle_parse_repair:' || q.repair, q.reason);
        v_status := CASE WHEN (v_res ->> 'vehicles_corrected')::int > 0 THEN 'applied'
                         WHEN jsonb_array_length(v_res -> 'missing') > 0 THEN 'missing'
                         WHEN jsonb_array_length(v_res -> 'stale') > 0 THEN 'stale'
                         ELSE 'noop' END;
      END IF;
    EXCEPTION
      WHEN lock_not_available THEN CONTINUE;  -- the row is busy: it stays pending for the next tick
      WHEN OTHERS THEN v_status := 'refused'; v_res := jsonb_build_object('error', SQLERRM, 'sqlstate', SQLSTATE);
    END;
    UPDATE public.vehicle_parse_repair_queue SET status = v_status, result = v_res, done_at = now() WHERE id = q.id;
    v_counts := v_counts || jsonb_build_object(v_status, coalesce((v_counts ->> v_status)::int, 0) + 1);
  END LOOP;
  RETURN v_counts;
END $fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_tick(integer) IS
  'Applies up to n pending vehicle_parse_repair_queue rows, each through its sanctioned writer in its own exception block, and records the writer''s answer. Cron vehicle-parse-repair.';

REVOKE ALL ON FUNCTION public.vehicle_parse_repair_sweep(integer), public.vehicle_parse_repair_tick(integer),
                       public.vehicle_parse_repair_candidates(uuid, uuid) FROM PUBLIC, anon, authenticated;

UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["vehicle-parse-repair"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'vehicle-parse-repair';

DO $cron$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('vehicle-parse-repair-sweep', 'vehicle-parse-repair');
  PERFORM cron.schedule('vehicle-parse-repair-sweep', '* * * * *',
    $job$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.vehicle_parse_repair_sweep(20000);$job$);
  PERFORM cron.schedule('vehicle-parse-repair', '* * * * *',
    $job$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '2s'; SELECT public.vehicle_parse_repair_tick(100) WHERE NOT public.auction_close_yield('vehicle-parse-repair');$job$);
END $cron$;

COMMIT;

-- the queue's key to vehicles, added with short lock waits: the constraint needs a brief lock on vehicles that any
-- open write on it holds off, and a long wait here would queue every other writer behind this statement
DO $fk$
DECLARE i integer;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'vehicle_parse_repair_queue_vehicle_id_fkey') THEN RETURN; END IF;
  FOR i IN 1..40 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.vehicle_parse_repair_queue
        ADD CONSTRAINT vehicle_parse_repair_queue_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) NOT VALID;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 40 THEN RAISE EXCEPTION 'vehicle_parse_repair_queue: vehicles stayed locked for 40 attempts; the foreign key is not added'; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $fk$;
ALTER TABLE public.vehicle_parse_repair_queue VALIDATE CONSTRAINT vehicle_parse_repair_queue_vehicle_id_fkey;
