-- correct_auction_event_result: a Bring a Trailer lot stored as not sold that sold on the day is corrected in place, cited.
--
-- Why: 13,450 lots that sold are stored bid_to or no_sale (2026-12-30): 11,746 written from episodes that only said "ended",
--   1,704 read from a page saved before the close. No sanctioned writer changes a stored outcome from a citation.
-- What: outcome, winning_bid and high_bid of one closed lot, when BaT's catalog row and the "sold" line on the lot's own page
--   both state the amount in dollars. Old and new values are kept in auction_event_result_corrections, by batch label;
--   undo_auction_event_result(batch) puts them back, and leaves any lot or car that changed since.
-- The car: vehicle_sale_carry_tick() decides, as it does for every sold lot (a later sale stands, an older one is replaced,
--   a car already right is not written, an ambiguous one is held). So trg_project_bat_result_to_vehicle stands down for this
--   writer only: it would write the price without its day, and a high_bid on cars that are already right, and that moves
--   vehicles.updated_at. Every other writer projects as before.
-- vehicle_sale_carry_plan: a car this undo put back is not read as "corrected away" if the lot is landed again.
-- Refused, by rule: a page that prints another VIN than the car's, another row of the lot already sold, a car merged or deleted, a car showing another price within three
--   days, not dollars, records that disagree, and the other checks below. No row changes in this file.
-- Contract: supabase/sql/test_correct_auction_event_result.sql
-- Undo of this file: supabase/rollbacks/20261231003900_correct_auction_event_result_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.auction_event_result_corrections (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  batch text NOT NULL,
  auction_event_id uuid NOT NULL,
  old_row jsonb NOT NULL,
  new_row jsonb NOT NULL,
  source jsonb NOT NULL,
  reason text NOT NULL,
  asserted_by text NOT NULL,
  corrected_at timestamptz NOT NULL DEFAULT now(),
  undone_at timestamptz,
  undone_by text);
CREATE UNIQUE INDEX IF NOT EXISTS auction_event_result_corrections_standing
  ON public.auction_event_result_corrections (auction_event_id) WHERE undone_at IS NULL;
CREATE INDEX IF NOT EXISTS auction_event_result_corrections_batch ON public.auction_event_result_corrections (batch, id);
ALTER TABLE public.auction_event_result_corrections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.auction_event_result_corrections FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.auction_event_result_corrections TO service_role;
COMMENT ON TABLE public.auction_event_result_corrections IS
  'One row per lot result corrected by correct_auction_event_result(): the result and price columns before and after, the cited records, who and when. undone_at is set by undo_auction_event_result(). Written only by those two functions; read it by batch.';

-- the columns the writer and the price stamp behind it change, and the car the lot belongs to
CREATE OR REPLACE FUNCTION public.auction_event_result_columns(e public.auction_events)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT jsonb_object_agg(key, value) FROM jsonb_each(to_jsonb(e)) WHERE key = ANY (ARRAY[
    'vehicle_id', 'source_url', 'auction_end_date', 'outcome', 'high_bid', 'winning_bid', 'price_kind', 'price_kind_source',
    'price_basis', 'price_basis_run_id', 'hammer_price', 'hammer_price_source', 'hammer_price_confidence',
    'buyer_premium_amount', 'buyer_premium_rate', 'buyer_premium_source', 'buyer_premium_confidence',
    'gross_price', 'gross_price_source', 'gross_price_confidence', 'seller_fee_amount', 'seller_fee_source', 'seller_fee_confidence',
    'net_to_owner', 'net_to_owner_source', 'net_to_owner_confidence'])
$function$;

CREATE OR REPLACE FUNCTION public.correct_auction_event_result(p_rows jsonb, p_batch text, p_asserted_by text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  c_writer      CONSTANT text := 'correct_auction_event_result';
  c_slug        CONSTANT text := 'bringatrailer\.com/listing/([^/?#]+)';
  v_timeout_ms  bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_prev_writer text := current_setting('app.writer', true);
  v_prev_seed   text := current_setting('app.seed_transfers', true);
  r             jsonb;
  s             jsonb;
  c             jsonb;
  v_id          uuid;
  v_price       numeric;
  v_slug        text;
  v_vin         text;
  v_car_vin     text;
  v_why         text;
  e             auction_events%ROWTYPE;
  n             auction_events%ROWTYPE;
  v             vehicles%ROWTYPE;
  v_corrected   jsonb := '[]'::jsonb;
  v_noop        jsonb := '[]'::jsonb;
  v_missing     jsonb := '[]'::jsonb;
  v_stale       jsonb := '[]'::jsonb;
  v_refused     jsonb := '[]'::jsonb;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) > 200 THEN
    RAISE EXCEPTION '%: p_rows must be a JSON array of at most 200 rows', c_writer;
  END IF;
  IF coalesce(btrim(p_batch), '') = '' OR coalesce(btrim(p_asserted_by), '') = '' THEN
    RAISE EXCEPTION '%: a batch label and asserted_by are required', c_writer;
  END IF;
  -- a row without its citation, its expected values or its reason stops the whole call
  FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    s := r -> 'source';
    c := r -> 'corrections';
    IF coalesce(s ->> 'type', '') = '' OR coalesce(s ->> 'ref', '') = '' OR coalesce(s ->> 'url', '') = ''
       OR (s #>> '{catalog,amount}') IS NULL OR (s #>> '{catalog,currency}') IS NULL OR (s #>> '{catalog,sold_text}') IS NULL
       OR (s #>> '{catalog,close_at}') IS NULL OR (s #>> '{page,amount}') IS NULL OR (s #>> '{page,comment_id}') IS NULL
       OR NOT (s -> 'page' ? 'vin') THEN
      RAISE EXCEPTION '%: event % needs a source with type, ref, url, catalog {amount, currency, sold_text, close_at} and page {amount, comment_id, vin (null if the page prints none)}', c_writer, r ->> 'event_id';
    END IF;
    IF length(btrim(coalesce(r ->> 'reason', ''))) < 10 THEN
      RAISE EXCEPTION '%: event % needs a reason of 10+ characters', c_writer, r ->> 'event_id';
    END IF;
    IF jsonb_typeof(c) IS DISTINCT FROM 'object' OR NOT (r ? 'expected_vehicle_id')
       OR (SELECT array_agg(key ORDER BY key) FROM jsonb_each(c) WHERE jsonb_typeof(value) = 'object' AND value ? 'value' AND value ? 'expected')
          IS DISTINCT FROM ARRAY['high_bid', 'outcome', 'winning_bid']
       OR (SELECT count(*) FROM jsonb_object_keys(c)) <> 3
       OR c #>> '{outcome,value}' IS DISTINCT FROM 'sold'
       OR (c #>> '{winning_bid,value}') IS NULL OR (c #>> '{winning_bid,value}') IS DISTINCT FROM (c #>> '{high_bid,value}') THEN
      RAISE EXCEPTION '%: event % needs expected_vehicle_id and corrections {outcome: sold, winning_bid, high_bid} each {value, expected}, one price', c_writer, r ->> 'event_id';
    END IF;
  END LOOP;

  PERFORM set_config('app.writer', c_writer, true);
  PERFORM set_config('app.seed_transfers', 'off', true);
  FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    v_id    := (r ->> 'event_id')::uuid;
    s       := r -> 'source';
    c       := r -> 'corrections';
    v_price := (c #>> '{winning_bid,value}')::numeric;
    BEGIN
      SELECT * INTO e FROM auction_events WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN v_missing := v_missing || to_jsonb(v_id); CONTINUE; END IF;
      IF e.outcome = 'sold' AND e.winning_bid = v_price THEN v_noop := v_noop || to_jsonb(v_id); CONTINUE; END IF;
      IF e.vehicle_id IS DISTINCT FROM (r ->> 'expected_vehicle_id')::uuid
         OR e.outcome IS DISTINCT FROM c #>> '{outcome,expected}'
         OR e.winning_bid IS DISTINCT FROM (c #>> '{winning_bid,expected}')::numeric
         OR e.high_bid IS DISTINCT FROM (c #>> '{high_bid,expected}')::numeric THEN
        v_stale := v_stale || jsonb_build_object('event_id', v_id, 'live', jsonb_build_object(
          'vehicle_id', e.vehicle_id, 'outcome', e.outcome, 'winning_bid', e.winning_bid, 'high_bid', e.high_bid));
        CONTINUE;
      END IF;
      SELECT * INTO v FROM vehicles WHERE id = e.vehicle_id;
      v_slug := lower(substring(e.source_url FROM c_slug));
      v_vin := regexp_replace(upper(coalesce(s #>> '{page,vin}', '')), '[^A-Z0-9]', '', 'g');
      v_car_vin := regexp_replace(upper(coalesce(v.vin, '')), '[^A-Z0-9]', '', 'g');
      v_why := CASE
        WHEN e.source IS DISTINCT FROM 'bat' OR v_slug IS NULL THEN 'not_a_bat_lot'
        WHEN e.outcome NOT IN ('bid_to', 'no_sale') THEN 'outcome_is_not_this_repair'  -- reserve_not_met has its own reader
        WHEN e.auction_end_date IS NULL OR e.auction_end_date > now() THEN 'not_closed'
        WHEN e.duplicate_of IS NOT NULL THEN 'duplicate_row'
        WHEN e.price_kind_source LIKE 'post_auction_restate_v1:%' THEN 'owner_said_not_sold'
        WHEN v_price < 1 OR v_price <> round(v_price) THEN 'not_a_price'
        WHEN upper(s #>> '{catalog,currency}') <> 'USD' OR coalesce(e.currency_code, 'USD') <> 'USD'
          OR s #>> '{catalog,sold_text}' !~* '^\s*sold for USD' THEN 'not_dollars'
        WHEN (s #>> '{catalog,amount}')::numeric <> v_price OR (s #>> '{page,amount}')::numeric <> v_price THEN 'records_disagree'
        WHEN lower(substring(s ->> 'url' FROM c_slug)) IS DISTINCT FROM v_slug THEN 'source_is_another_lot'
        WHEN abs(extract(epoch FROM (s #>> '{catalog,close_at}')::timestamptz - e.auction_end_date)) > 2 * 86400 THEN 'closes_disagree'
        WHEN v.id IS NULL OR v.deleted_at IS NOT NULL OR v.merged_into_vehicle_id IS NOT NULL
          OR coalesce(v.status, '') IN ('merged', 'deleted', 'duplicate') THEN 'vehicle_gone'
        -- the number printed on the lot page against the car's own; a shortened or masked one may sit inside the other
        WHEN v_vin <> '' AND v_car_vin <> '' AND strpos(v_vin, v_car_vin) = 0 AND strpos(v_car_vin, v_vin) = 0 THEN 'page_names_another_vin'
        WHEN EXISTS (SELECT 1 FROM auction_events o
                     WHERE lower(substring(o.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)')) = v_slug
                       AND o.id <> e.id AND o.outcome = 'sold') THEN 'another_row_already_sold'
        WHEN v.sale_price IS NOT NULL AND abs(v.sale_price - v_price) > 1
          AND abs(v.sale_date::date - e.auction_end_date::date) <= 3 THEN 'car_shows_another_price_that_day'
      END;
      IF v_why IS NOT NULL THEN
        v_refused := v_refused || jsonb_build_object('event_id', v_id, 'why', v_why);
        CONTINUE;
      END IF;

      UPDATE auction_events SET
        outcome = 'sold', winning_bid = v_price, high_bid = v_price,
        price_kind = CASE WHEN price_kind = 'high_bid_unsold' THEN 'sale' ELSE price_kind END,
        price_kind_source = CASE WHEN price_kind = 'high_bid_unsold' THEN c_writer || ':' || p_batch ELSE price_kind_source END,
        raw_data = jsonb_set(coalesce(raw_data, '{}'::jsonb), '{result_corrections}',
          coalesce(raw_data -> 'result_corrections', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'original', c #> '{outcome,expected}', 'corrected', 'sold', 'price', v_price, 'source', s, 'reason', btrim(r ->> 'reason'),
            'batch', p_batch, 'asserted_by', p_asserted_by, 'asserted_at', now(), 'writer', c_writer)))
      WHERE id = v_id;
      -- read back: preserve_bat_live_projection keeps the old values of a row the live stream wrote, without an error
      SELECT * INTO n FROM auction_events WHERE id = v_id;
      IF n.outcome IS DISTINCT FROM 'sold' OR n.winning_bid IS DISTINCT FROM v_price OR n.high_bid IS DISTINCT FROM v_price THEN
        RAISE EXCEPTION 'row_kept_its_live_values';
      END IF;
      INSERT INTO auction_event_result_corrections (batch, auction_event_id, old_row, new_row, source, reason, asserted_by)
      VALUES (p_batch, v_id, auction_event_result_columns(e), auction_event_result_columns(n), s, btrim(r ->> 'reason'), p_asserted_by);
      v_corrected := v_corrected || to_jsonb(v_id);
    EXCEPTION WHEN query_canceled THEN RAISE;
              WHEN OTHERS THEN
      v_refused := v_refused || jsonb_build_object('event_id', v_id, 'why', SQLERRM);
    END;
  END LOOP;
  PERFORM set_config('app.writer', coalesce(v_prev_writer, ''), true);
  PERFORM set_config('app.seed_transfers', coalesce(v_prev_seed, ''), true);

  RETURN jsonb_build_object('ok', true, 'batch', p_batch, 'requested', jsonb_array_length(p_rows),
    'corrected', jsonb_array_length(v_corrected), 'noop', jsonb_array_length(v_noop),
    'missing', v_missing, 'stale', v_stale, 'refused', v_refused, 'asserted_by', p_asserted_by);
END;
$function$;

CREATE OR REPLACE FUNCTION public.undo_auction_event_result(p_batch text, p_asserted_by text, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  c_writer      CONSTANT text := 'undo_auction_event_result';
  v_timeout_ms  bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_prev_writer text := current_setting('app.writer', true);
  k             record;
  e             auction_events%ROWTYPE;
  o             auction_events%ROWTYPE;
  v_corr        jsonb;
  v_result      jsonb;
  v_restored    integer := 0;
  v_cars        integer := 0;
  v_left        jsonb := '[]'::jsonb;
  v_cars_left   jsonb := '[]'::jsonb;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);
  IF coalesce(btrim(p_asserted_by), '') = '' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 200 THEN
    RAISE EXCEPTION '%: asserted_by is required and p_limit is 1..200', c_writer;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auction_event_result_corrections WHERE batch = p_batch AND undone_at IS NULL) THEN
    RAISE EXCEPTION '%: no standing correction in batch %', c_writer, p_batch;
  END IF;

  PERFORM set_config('app.writer', c_writer, true);
  -- lots that can go back first, so lots left alone never use up the limit
  FOR k IN
    SELECT x.* FROM auction_event_result_corrections x
    LEFT JOIN auction_events a ON a.id = x.auction_event_id
    WHERE x.batch = p_batch AND x.undone_at IS NULL
    ORDER BY (auction_event_result_columns(a) = x.new_row) IS TRUE DESC, x.id LIMIT p_limit
  LOOP
    BEGIN
      SELECT * INTO e FROM auction_events WHERE id = k.auction_event_id FOR UPDATE;
      IF NOT FOUND OR auction_event_result_columns(e) IS DISTINCT FROM k.new_row THEN
        v_left := v_left || jsonb_build_object('event_id', k.auction_event_id, 'why', CASE WHEN e.id IS NULL THEN 'lot_gone' ELSE 'lot_changed_since' END);
        CONTINUE;
      END IF;
      o := jsonb_populate_record(e, k.old_row);
      UPDATE auction_events SET
        outcome = o.outcome, high_bid = o.high_bid, winning_bid = o.winning_bid, price_kind = o.price_kind, price_kind_source = o.price_kind_source,
        price_basis = o.price_basis, price_basis_run_id = o.price_basis_run_id, hammer_price = o.hammer_price,
        hammer_price_source = o.hammer_price_source, hammer_price_confidence = o.hammer_price_confidence,
        buyer_premium_amount = o.buyer_premium_amount, buyer_premium_rate = o.buyer_premium_rate,
        buyer_premium_source = o.buyer_premium_source, buyer_premium_confidence = o.buyer_premium_confidence,
        gross_price = o.gross_price, gross_price_source = o.gross_price_source, gross_price_confidence = o.gross_price_confidence,
        seller_fee_amount = o.seller_fee_amount, seller_fee_source = o.seller_fee_source, seller_fee_confidence = o.seller_fee_confidence,
        net_to_owner = o.net_to_owner, net_to_owner_source = o.net_to_owner_source, net_to_owner_confidence = o.net_to_owner_confidence,
        raw_data = jsonb_set(coalesce(raw_data, '{}'::jsonb), '{result_corrections}',
          coalesce(raw_data -> 'result_corrections', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'original', 'sold', 'corrected', o.outcome, 'undo_of_batch', p_batch, 'asserted_by', p_asserted_by, 'asserted_at', now(), 'writer', c_writer)))
      WHERE id = e.id;
      SELECT * INTO e FROM auction_events WHERE id = k.auction_event_id;
      IF auction_event_result_columns(e) IS DISTINCT FROM k.old_row THEN RAISE EXCEPTION 'row_kept_its_live_values'; END IF;

      -- the car: only what vehicle_sale_carry_tick() wrote from this lot since, and only while every one of those values still stands
      SELECT jsonb_object_agg(f.field, jsonb_build_object('value', f.original, 'expected', f.corrected)) INTO v_corr
      FROM (SELECT c.value ->> 'field' AS field, (array_agg(c.value -> 'original' ORDER BY c.ordinality))[1] #>> '{}' AS original,
                   (array_agg(c.value -> 'corrected' ORDER BY c.ordinality DESC))[1] #>> '{}' AS corrected
            FROM vehicles v, jsonb_array_elements(CASE WHEN jsonb_typeof(v.provenance_metadata -> 'sale_provenance_corrections') = 'array'
                   THEN v.provenance_metadata -> 'sale_provenance_corrections' ELSE '[]'::jsonb END) WITH ORDINALITY c
            WHERE v.id = e.vehicle_id AND c.value #>> '{source,ref}' = 'auction_events/' || e.id
              AND c.value ->> 'asserted_by' = 'vehicle_sale_carry_tick' AND (c.value ->> 'asserted_at')::timestamptz >= k.corrected_at
            GROUP BY 1) f;
      IF v_corr IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM vehicles v, jsonb_each(v_corr) c WHERE v.id = e.vehicle_id
                   AND to_jsonb(v) ->> c.key IS DISTINCT FROM c.value ->> 'expected') THEN
          v_cars_left := v_cars_left || jsonb_build_object('event_id', e.id, 'vehicle_id', e.vehicle_id, 'why', 'car_changed_since');
        ELSE
          v_result := correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', e.vehicle_id,
            'source', jsonb_build_object('type', 'auction_event_result_undo', 'ref', 'auction_events/' || e.id, 'url', e.source_url,
                                         'title', 'undo of batch ' || p_batch, 'run_id', c_writer),
            'corrections', v_corr)), p_asserted_by, 'the lot result behind this sale was put back');
          IF (v_result ->> 'fields_corrected')::integer <> (SELECT count(*) FROM jsonb_object_keys(v_corr)) THEN
            RAISE EXCEPTION 'car_not_restored: %', v_result;
          END IF;
          v_cars := v_cars + 1;
        END IF;
      END IF;
      UPDATE auction_event_result_corrections SET undone_at = now(), undone_by = p_asserted_by WHERE id = k.id;
      v_restored := v_restored + 1;
    EXCEPTION WHEN query_canceled THEN RAISE;
              WHEN OTHERS THEN
      v_left := v_left || jsonb_build_object('event_id', k.auction_event_id, 'why', SQLERRM);
    END;
  END LOOP;
  PERFORM set_config('app.writer', coalesce(v_prev_writer, ''), true);

  RETURN jsonb_build_object('ok', true, 'batch', p_batch, 'lots_restored', v_restored, 'cars_restored', v_cars,
    'lots_left', v_left, 'cars_left', v_cars_left,
    'still_standing', (SELECT count(*) FROM auction_event_result_corrections WHERE batch = p_batch AND undone_at IS NULL));
END;
$function$;

REVOKE ALL ON FUNCTION public.auction_event_result_columns(public.auction_events) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.correct_auction_event_result(jsonb, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.undo_auction_event_result(text, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auction_event_result_columns(public.auction_events) TO service_role;
GRANT EXECUTE ON FUNCTION public.correct_auction_event_result(jsonb, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.undo_auction_event_result(text, text, integer) TO service_role;
COMMENT ON FUNCTION public.auction_event_result_columns(public.auction_events) IS
  'The result and price columns of a lot that correct_auction_event_result() and the price stamp behind it change, with its car, url and close: what undo_auction_event_result() compares and restores.';
COMMENT ON FUNCTION public.correct_auction_event_result(jsonb, text, text) IS
  'Sanctioned correction of a closed BaT lot stored bid_to or no_sale that sold on the day: outcome sold, winning_bid and high_bid at the cited price. Each row cites the catalog row and the sold line on the lot page (both must state the price, in dollars), the expected live values and a reason; at most 200 rows a call. Returns corrected, noop, missing, stale and refused (with why). Old values are kept in auction_event_result_corrections by batch. The car is left to vehicle_sale_carry_tick(). Service role only.';
COMMENT ON FUNCTION public.undo_auction_event_result(text, text, integer) IS
  'Puts back the lots of one correct_auction_event_result() batch, and the car fields vehicle_sale_carry_tick() wrote from them. A lot or a car that changed since is left as it is and listed. At most p_limit lots a call; call again until lots_restored is 0. Service role only.';

-- two live functions, edited in place: each term must be there once, or this stops
DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.trg_project_bat_result_to_vehicle()'::regprocedure,
     E'BEGIN\n  BEGIN\n    PERFORM project_bat_result_to_vehicle(',
     E'BEGIN\n  -- correct_auction_event_result repairs old lots: vehicle_sale_carry_tick() decides what the car shows, price and day together\n  IF current_setting(''app.writer'', true) = ''correct_auction_event_result'' THEN RETURN NULL; END IF;\n  BEGIN\n    PERFORM project_bat_result_to_vehicle('),
    ('public.vehicle_sale_carry_plan(uuid[])'::regprocedure,
     E'        WHERE c ->> ''asserted_by'' IS DISTINCT FROM ''vehicle_sale_carry_tick''\n',
     E'        WHERE c ->> ''asserted_by'' IS DISTINCT FROM ''vehicle_sale_carry_tick''\n          -- undo_auction_event_result() putting its own batch back says nothing about the sale\n          AND c #>> ''{source,type}'' IS DISTINCT FROM ''auction_event_result_undo''\n')
  ) AS x(fn, was, is_now)
  LOOP
    v_def := pg_get_functiondef(r.fn);
    CONTINUE WHEN strpos(v_def, r.is_now) > 0;
    IF length(v_def) - length(replace(v_def, r.was, '')) <> length(r.was) THEN
      RAISE EXCEPTION '% is not the body this file was built on', r.fn;
    END IF;
    EXECUTE replace(v_def, r.was, r.is_now);
  END LOOP;
END $mig$;

COMMIT;
