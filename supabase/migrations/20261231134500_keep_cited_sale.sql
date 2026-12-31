-- vehicles keeps a sale amount that carries a citation when a writer brings none, and logs what it refused.
--
-- WHY (replayed 2026-12-31 over all 12,577 sale price changes from 24 to 31 December): 12,038 went through
-- correct_vehicle_sale_provenance_batch(). 22 replaced a cited amount outside it, all from one importer that re-read an old lot:
-- 21 put an older sale over the cited one, 1 brought a later sale with its own day. vehicle_sale_carry_tick() put the newer sale back
-- and the next pass took it off again. On 15 to 18 October two other importers did the same to 334 cars.
--
-- RULE. A cited sale_price (the newest price or currency entry of provenance_metadata.sale_provenance_corrections states the amount on
-- the car, in its own currency) is replaced only by
--   (a) a write through correct_vehicle_sale_provenance_batch(), or
--   (b) a sale more than three days later that brings amount and day in the same write (houses date one sale by the session, the hammer
--       or the UTC day).
-- Anything else keeps the amount, currency, day and status of the car, and the rest of the write lands. No importer gets an error.
--   * A signed-in person who saves another sale on the car's form does get one: it names the source, and nothing is saved.
--   * A write that replaces provenance_metadata keeps the corrections in it.
--   * An empty day may still be filled while the amount stays, and unmerge_vehicle() may take back the day its merge filled.
--   * sale_status alone is not held: a car that sold and is offered again is for sale.
--   * vehicles has no column for the price basis (hammer, or with premium). The basis belongs to the lot's own event.
--
-- WHAT.
--   standing_sale_citation()           the citation behind the amount on the car, or null.
--   trg_01_keep_cited_sale             first of the sale triggers on vehicles, so the currency, canonical and score triggers after it
--                                      compute from the sale that stays. Runs only when a write changes one of the three sale
--                                      columns of a car that holds an amount, or the list of corrections of any car.
--   cited_sale_refusals                one row per car, writer and offered sale, with a count.
--   project_bat_result_to_vehicle()    writes through (a), so the trigger lets it pass. It stepped aside for a citation of another page only;
--                                      now also for one of the lot's own page. It never puts an older lot over a later sale, and an amount
--                                      brings its day with it. Body otherwise as 20261018043000.
--   done_checks                        one row: job done-checks reads the refusals once a day.
-- UNDO. supabase/rollbacks/20261231134500_keep_cited_sale_down.sql
-- Contract: supabase/sql/test_keep_cited_sale.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.cited_sale_refusals (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id       uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  writer           text NOT NULL,
  kept_price       integer NOT NULL,
  kept_day         date,
  kept_by          text,
  offered_price    integer,
  offered_day      date,
  offered_currency text,
  offered_status   text,
  application_name text,
  signed_in        boolean NOT NULL,
  first_at         timestamptz NOT NULL DEFAULT now(),
  last_at          timestamptz NOT NULL DEFAULT now(),
  times            integer NOT NULL DEFAULT 1,
  UNIQUE NULLS NOT DISTINCT (vehicle_id, writer, offered_price, offered_day)
);
CREATE INDEX IF NOT EXISTS cited_sale_refusals_last_at_idx ON public.cited_sale_refusals (last_at);
ALTER TABLE public.cited_sale_refusals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cited_sale_refusals FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.cited_sale_refusals TO service_role;
COMMENT ON TABLE public.cited_sale_refusals IS
  'Sales that trg_01_keep_cited_sale did not put on vehicles because the amount there carries a citation and the write brought none. One row per car, writer and offered sale; times counts the tries. Read once a day by done-checks (cited-sales-not-overwritten).';
COMMENT ON COLUMN public.cited_sale_refusals.writer IS 'app.writer, else the SQL function that made the write, else the extractor_version on the row in that write. The last may be left from an earlier write.';
COMMENT ON COLUMN public.cited_sale_refusals.kept_by IS 'asserted_by of the citation that stands.';
COMMENT ON COLUMN public.cited_sale_refusals.signed_in IS 'True when a signed-in person called the function that made the write. A person who saves a form directly gets an error and no row here.';

CREATE OR REPLACE FUNCTION public.standing_sale_citation(p_meta jsonb, p_price numeric)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public
AS $f$
  WITH h AS (
    SELECT t.c, t.n, t.c ->> 'field' AS f, t.c ->> 'asserted_at' AS at
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_meta -> 'sale_provenance_corrections') = 'array'
                                     THEN p_meta -> 'sale_provenance_corrections' ELSE '[]'::jsonb END) WITH ORDINALITY t(c, n)
  ), newest AS (
    SELECT * FROM h WHERE f IN ('sale_price', 'sale_price_currency') ORDER BY n DESC LIMIT 1
  ), amounts AS (
    -- the amount this correction states
    SELECT 1 AS rank, h.n, h.c, h.c ->> 'corrected' AS amount FROM h, newest WHERE h.f = 'sale_price' AND h.at IS NOT DISTINCT FROM newest.at
    UNION ALL
    -- a correction of the currency alone states no amount; the dollars and the rate the writer stored with it give it back.
    -- One that takes the currency away (an undo) cites nothing.
    SELECT 2, h.n, newest.c, ((h.c #>> '{dollars_after,sale_price_usd}')::numeric / nullif((h.c #>> '{dollars_after,sale_price_fx_rate}')::numeric, 0))::text
      FROM h, newest WHERE h.at = newest.at AND newest.c ->> 'corrected' IS NOT NULL AND h.c #>> '{dollars_after,sale_price_usd}' IS NOT NULL AND h.c #>> '{dollars_after,sale_price_fx_rate}' IS NOT NULL
    UNION ALL
    SELECT 3, h.n, h.c, h.c ->> 'corrected' FROM h WHERE h.f = 'sale_price'
    UNION ALL
    SELECT 4, newest.n, newest.c, p_price::text FROM newest WHERE newest.c ->> 'corrected' IS NOT NULL
  )
  SELECT s.c FROM (SELECT * FROM amounts ORDER BY rank, n DESC LIMIT 1) s
   WHERE CASE WHEN s.amount ~ '^[0-9]+([.][0-9]+)?$' THEN abs(s.amount::numeric - p_price) < greatest(1, p_price / 1000000) END
$f$;
REVOKE ALL ON FUNCTION public.standing_sale_citation(jsonb, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.standing_sale_citation(jsonb, numeric) TO service_role;
COMMENT ON FUNCTION public.standing_sale_citation(jsonb, numeric) IS
  'The citation behind the sale amount a car holds: the newest correction of sale_price or sale_price_currency, when the amount it states is that amount. sale_price holds the amount in its own currency, so a foreign amount is compared as printed; a correction of the currency alone gives its amount back from the dollars and rate stored with it. Null when nobody cited it or it was replaced since.';

CREATE OR REPLACE FUNCTION public.vehicles_keep_cited_sale()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $f$
DECLARE
  v_cite jsonb := public.standing_sale_citation(OLD.provenance_metadata, OLD.sale_price);
  v_ctx  text;
  v_by   text;
  v_url  text;
BEGIN
  IF public.sale_correction_context_ok(NEW.id) THEN RETURN NEW; END IF;
  -- the corrections are testimony: a write that replaces the metadata keeps them, or the next price write would pass
  IF jsonb_typeof(OLD.provenance_metadata -> 'sale_provenance_corrections') = 'array'
     AND (CASE WHEN jsonb_typeof(NEW.provenance_metadata -> 'sale_provenance_corrections') = 'array'
              THEN jsonb_array_length(NEW.provenance_metadata -> 'sale_provenance_corrections') ELSE 0 END)
         < jsonb_array_length(OLD.provenance_metadata -> 'sale_provenance_corrections') THEN
    NEW.provenance_metadata := CASE WHEN jsonb_typeof(NEW.provenance_metadata) = 'object' THEN NEW.provenance_metadata ELSE '{}'::jsonb END
      || jsonb_build_object('sale_provenance_corrections', OLD.provenance_metadata -> 'sale_provenance_corrections');
  END IF;
  IF v_cite IS NULL OR (NEW.sale_price, NEW.sale_date, NEW.sale_price_currency)
     IS NOT DISTINCT FROM (OLD.sale_price, OLD.sale_date, OLD.sale_price_currency) THEN RETURN NEW; END IF;
  IF NEW.sale_price > 0 AND NEW.sale_price <> OLD.sale_price AND NEW.sale_date > OLD.sale_date + 3
     AND (NEW.sale_status = 'sold' OR NEW.auction_outcome = 'sold') THEN RETURN NEW; END IF;
  IF OLD.sale_date IS NULL AND NEW.sale_price = OLD.sale_price
     AND NEW.sale_price_currency IS NOT DISTINCT FROM OLD.sale_price_currency THEN RETURN NEW; END IF;

  GET DIAGNOSTICS v_ctx = PG_CONTEXT;
  SELECT m[1] INTO v_by FROM regexp_matches(v_ctx, 'function (?:public[.])?([a-z_0-9]+)[(]', 'g') WITH ORDINALITY x(m, n)
   WHERE m[1] <> 'vehicles_keep_cited_sale' ORDER BY n LIMIT 1;
  -- the undo of a merge takes back the day that merge filled in; the amount stays
  IF v_by = 'unmerge_vehicle' AND NEW.sale_date IS NULL AND NEW.sale_price = OLD.sale_price
     AND NEW.sale_price_currency IS NOT DISTINCT FROM OLD.sale_price_currency THEN RETURN NEW; END IF;
  -- a person who saves a form is told; an importer or a function goes on without the sale
  IF auth.uid() IS NOT NULL AND v_by IS NULL THEN
    v_url := (SELECT u FROM unnest(ARRAY[v_cite #>> '{source,url}', v_cite #>> '{source,ref}']) u WHERE u ~ '^https?://' LIMIT 1);
    RAISE EXCEPTION 'Not saved: the sale on this car (% %) has a source%. A new sale needs its own source.',
      coalesce(OLD.sale_price_currency, 'USD'), to_char(OLD.sale_price, 'FM999,999,999,999') || coalesce(' on ' || OLD.sale_date, ''), coalesce(': ' || v_url, '');
  END IF;

  BEGIN
    INSERT INTO public.cited_sale_refusals AS r (vehicle_id, writer, kept_price, kept_day, kept_by, offered_price, offered_day,
                                                 offered_currency, offered_status, application_name, signed_in)
    VALUES (NEW.id,
            coalesce(nullif(current_setting('app.writer', true), ''),
                     v_by, NEW.extractor_version, 'unknown'),
            OLD.sale_price, OLD.sale_date, v_cite ->> 'asserted_by', NEW.sale_price, NEW.sale_date, NEW.sale_price_currency, NEW.sale_status,
            nullif(current_setting('application_name', true), ''), auth.uid() IS NOT NULL)
    ON CONFLICT (vehicle_id, writer, offered_price, offered_day) DO UPDATE
      SET times = r.times + 1, last_at = now(), kept_price = EXCLUDED.kept_price, kept_day = EXCLUDED.kept_day, kept_by = EXCLUDED.kept_by;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'vehicles_keep_cited_sale: refusal on % not logged: %', NEW.id, SQLERRM;
  END;

  NEW.sale_price := OLD.sale_price;
  NEW.sale_price_currency := OLD.sale_price_currency;
  NEW.sale_price_usd := OLD.sale_price_usd;
  NEW.sale_price_fx_rate := OLD.sale_price_fx_rate;
  NEW.sale_price_fx_date := OLD.sale_price_fx_date;
  NEW.sale_price_fx_source := OLD.sale_price_fx_source;
  NEW.sale_price_fx_provider := OLD.sale_price_fx_provider;
  NEW.sale_date := OLD.sale_date;
  NEW.sale_status := OLD.sale_status;
  NEW.auction_outcome := OLD.auction_outcome;
  RETURN NEW;
END
$f$;
REVOKE ALL ON FUNCTION public.vehicles_keep_cited_sale() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.vehicles_keep_cited_sale() IS
  'Trigger on vehicles: a cited sale amount is replaced only through correct_vehicle_sale_provenance_batch or by a later sale with its own day. Everything else keeps the sale on the car, is counted in cited_sale_refusals, and the rest of the write lands. A signed-in person who saves another sale directly gets an error that names the source. The list of corrections never gets shorter.';

CREATE OR REPLACE TRIGGER trg_01_keep_cited_sale
  BEFORE UPDATE OF sale_price, sale_date, sale_price_currency, provenance_metadata ON public.vehicles
  FOR EACH ROW
  WHEN ((OLD.sale_price IS NOT NULL
         AND (NEW.sale_price, NEW.sale_date, NEW.sale_price_currency) IS DISTINCT FROM (OLD.sale_price, OLD.sale_date, OLD.sale_price_currency))
        OR (NEW.provenance_metadata -> 'sale_provenance_corrections') IS DISTINCT FROM (OLD.provenance_metadata -> 'sale_provenance_corrections'))
  EXECUTE FUNCTION public.vehicles_keep_cited_sale();

CREATE OR REPLACE FUNCTION public.project_bat_result_to_vehicle(p_event_id uuid, p_apply boolean DEFAULT true, p_asserted_by text DEFAULT 'project_bat_result_to_vehicle'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  e        auction_events%ROWTYPE;
  v        vehicles%ROWTYPE;
  v_final  numeric;
  v_price  numeric;
  v_corr   jsonb := '{}'::jsonb;
  v_row    jsonb;
  v_result jsonb;
  v_day    date;
  v_cite   jsonb;
BEGIN
  SELECT * INTO e FROM auction_events WHERE id = p_event_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'missing'); END IF;
  IF e.source IS DISTINCT FROM 'bat' OR e.outcome IS NULL OR e.outcome NOT IN ('sold', 'reserve_not_met') THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'status', 'not_a_result');
  END IF;
  v_final := greatest(coalesce(e.winning_bid, 0), coalesce(e.high_bid, 0));
  IF v_final <= 0 THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'no_amount'); END IF;

  SELECT * INTO v FROM vehicles
  WHERE id = e.vehicle_id AND deleted_at IS NULL AND rtrim(listing_url, '/') = rtrim(e.source_url, '/');
  IF NOT FOUND THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'other_listing'); END IF;
  -- listing_url can stay on an older lot while the sale columns follow a relist (a 2004 C320: listing_url the
  -- 2026-09-11 lot sold at 5,300, sale_price the 2026-10-14 relist's 4,750): only the vehicle's latest lot projects
  IF EXISTS (SELECT 1 FROM auction_events l WHERE l.vehicle_id = e.vehicle_id AND l.id <> e.id
               AND l.auction_end_date > e.auction_end_date) THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'later_lot');
  END IF;
  -- a cited sale correction for another listing, asserted after this lot closed, is the newer testimony: a 1965 Corvette
  -- (ff0fa142) sold on BaT 2026-09-24, then Mecum lot 312993 (bid goes on) was written over it on 2026-10-15
  -- (mecum-index-2026-10-15); the two venues conflict on one row, and this function does not decide between them
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v.provenance_metadata -> 'sale_provenance_corrections', '[]'::jsonb)) c
             WHERE c ->> 'field' IN ('sale_price', 'sale_status', 'auction_outcome', 'high_bid')
               AND (c ->> 'asserted_at') ~ '^\d{4}-\d{2}-\d{2}'
               AND (c ->> 'asserted_at')::timestamptz > coalesce(e.auction_end_date, '-infinity'::timestamptz)
               AND rtrim(coalesce(c -> 'source' ->> 'url', c -> 'source' ->> 'ref', ''), '/') <> rtrim(e.source_url, '/')) THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'later_other_source');
  END IF;

  IF e.outcome = 'sold' THEN
    -- a sale is one amount and its own day: this lot replaces the car's sale only as the same or a later one
    v_day := (e.auction_end_date AT TIME ZONE 'UTC')::date;
    IF v.sale_price IS NOT NULL AND v.sale_date > v_day + 3 THEN
      RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'car_has_newer_sale');
    END IF;
    -- a cited amount stands, also one cited to this lot's own page (somebody read the page and corrected the row); only a
    -- later sale, or a new reading of the result row that gave the amount, replaces it
    v_cite := public.standing_sale_citation(v.provenance_metadata, v.sale_price);
    IF v_cite IS NOT NULL AND v_cite #>> '{source,ref}' IS DISTINCT FROM 'auction_events/' || e.id
       AND coalesce(nullif(e.winning_bid, 0), v_final) <> v.sale_price AND (v_day > v.sale_date + 3) IS NOT TRUE THEN
      RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'cited_price_stands');
    END IF;
  END IF;

  IF greatest(coalesce(v.high_bid, 0), coalesce(v.sale_price, 0)) > v_final THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'vehicle_above_final',
                              'final', v_final, 'high_bid', v.high_bid, 'sale_price', v.sale_price);
  END IF;

  IF coalesce(v.high_bid, 0) < v_final THEN
    v_corr := v_corr || jsonb_build_object('high_bid', jsonb_build_object('value', round(v_final)::bigint::text, 'expected', v.high_bid::text));
  END IF;
  IF e.outcome = 'sold' THEN
    v_price := coalesce(nullif(e.winning_bid, 0), v_final);
    IF v.sale_price IS NULL OR v.sale_price < v_price THEN
      v_corr := v_corr || jsonb_build_object('sale_price', jsonb_build_object('value', round(v_price)::bigint::text, 'expected', v.sale_price::text));
      -- the amount brings its day; within three days it is the same sale and the day on the car stays
      IF v_day IS NOT NULL AND (v.sale_date IS NULL OR v_day > v.sale_date + 3) THEN
        v_corr := v_corr || jsonb_build_object('sale_date', jsonb_build_object('value', v_day, 'expected', v.sale_date));
      END IF;
    END IF;
    IF v_corr ? 'sale_price' OR v.sale_status IS DISTINCT FROM 'sold' THEN
      IF v.sale_status IS DISTINCT FROM 'sold' THEN
        v_corr := v_corr || jsonb_build_object('sale_status', jsonb_build_object('value', 'sold', 'expected', v.sale_status));
      END IF;
      IF v.auction_outcome IS DISTINCT FROM 'sold' THEN
        v_corr := v_corr || jsonb_build_object('auction_outcome', jsonb_build_object('value', 'sold', 'expected', v.auction_outcome));
      END IF;
    END IF;
  ELSIF v.auction_outcome IS NULL AND v_corr <> '{}'::jsonb THEN
    v_corr := v_corr || jsonb_build_object('auction_outcome', jsonb_build_object('value', 'reserve_not_met', 'expected', NULL));
  END IF;
  IF v_corr = '{}'::jsonb THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'current');
  END IF;

  v_row := jsonb_build_object(
    'vehicle_id', v.id,
    'source', jsonb_build_object(
      'type', 'auction_event', 'ref', 'auction_events/' || e.id, 'url', e.source_url, 'outcome', e.outcome,
      'final', v_final, 'winning_bidder', e.winning_bidder,
      'basis', coalesce(e.raw_data #>> '{live_stream,clock_basis}', 'listing_page_read'),
      'method', 'the lot''s result row (BaT''s own record, native or page)'),
    'corrections', v_corr);
  IF NOT p_apply THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'planned', 'row', v_row);
  END IF;
  v_result := correct_vehicle_sale_provenance_batch(jsonb_build_array(v_row), p_asserted_by,
    'BaT result on record in auction_events, not yet on the vehicle row');
  RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id,
    'status', CASE WHEN coalesce((v_result ->> 'fields_corrected')::integer, 0) > 0 THEN 'corrected'
                   WHEN jsonb_array_length(coalesce(v_result -> 'stale', '[]'::jsonb)) > 0 THEN 'stale' ELSE 'noop' END,
    'row', v_row, 'writer', v_result);
END;
$function$;

COMMENT ON FUNCTION public.project_bat_result_to_vehicle(uuid, boolean, text) IS
  'Projects one BaT auction_events result (sold / reserve_not_met, amount > 0) onto the vehicles row that is that listing and whose latest lot it is, through correct_vehicle_sale_provenance_batch (cited auction_events/<id>, expected-value guarded, original kept). Never lowers. A cited amount stands against an equally old lot, also on the lot''s own page (cited_price_stands); a later sale on the car stands (car_has_newer_sale); an amount brings its day.';

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('cited-sales-not-overwritten', 'No importer still tries to put an uncited or older sale over a cited one.', '20261231134500_keep_cited_sale', 3,
   'SELECT count(DISTINCT vehicle_id) FILTER (WHERE last_at > now() - interval ''24 hours'') AS left_n, count(DISTINCT vehicle_id) AS of_n FROM public.cited_sale_refusals WHERE NOT signed_in')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, stall_days = EXCLUDED.stall_days;
COMMIT;
