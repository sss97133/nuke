-- Reported spend statements and resale spans: the two inputs "hold" is measured from.
--
-- Skylar, 2026-12-17: "when a car holds a portion of its investment it means its worth investing into and cars then
-- enter that spectrum of measure. some hold better than others, lets measure it"; "the hold though is supposed to be
-- sql postgres schema level structure".
--
-- Measured 2026-12-18 ~01:40Z:
--   * 36,923 of 387,123 sold vehicles in mv_source_episodes have two or more sold episodes; nothing folds them into
--     (bought, sold again) pairs.
--   * A seller's stated spend ("subsequent service totaling over $20k") lands nowhere: observation_properties has no
--     spend key, vehicle_spend_bases covers receipt papers only, and vehicles.description is cut at 481 characters, so
--     the sentence is often not in the database at all. 22 such statements were read by hand from the two listing
--     pages of each car (chassis numbers matched on all 22).
--   * The counterfactual is not settled, so no hold reader ships here: on the 5 cars where family_price_index has
--     both months, hold by the index against hold by a raw model-year median reads 77 vs 25, 55 vs 24, -25 vs -28,
--     -50 vs -2 cents per dollar. 15 of 22 cars sit in a family with no fitted index. The reader is the next
--     migration, with a range, once that is resolved.
--
--   reported_spend_statements   new (grain: one statement of money spent on a car, made on one sale listing). Keyed
--                               to the sale event it was made on (sell_event_id FK vehicle_events) and, when the
--                               seller names their purchase, the event they bought at (since_event_id). low/high
--                               in USD, the verbatim quote, scope, kind, witness class (what stands behind the
--                               figure), the page it was read from and when. It is testimony: append-only, a
--                               landed row changes only by supersession, never deleted. It is deliberately not a
--                               vehicle_observations row: a work_record on a vehicle marks the car in progress and
--                               prints on the public build log, and these are claims about a past ownership.
--   record_reported_spend_statement(sell_event, quote, low, high, qualifiers, reader) -> jsonb   the one writer
--                               (service role). Refuses with reasons; a replay returns the landed row.
--   vehicle_resale_spans(vehicle) new reader (service role): consecutive sold episodes of one car as (buy, sell)
--                               pairs, with the rules a pair must pass and the reason when it does not: same
--                               listing URL, under 60 days apart, an event marked duplicate or source_suspect.
--
-- Touches no existing table's rows. Takes a brief lock on vehicle_events and vehicles for the foreign keys.
-- REVERT: DROP FUNCTION public.vehicle_resale_spans(uuid), public.record_reported_spend_statement(uuid, text,
--   numeric, numeric, jsonb, jsonb), public.guard_reported_spend_statement(); DROP TABLE public.reported_spend_statements;

BEGIN;
SET LOCAL lock_timeout = '4s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.reported_spend_statements (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sell_event_id  uuid NOT NULL REFERENCES public.vehicle_events(id),
  since_event_id uuid REFERENCES public.vehicle_events(id),
  vehicle_id     uuid NOT NULL REFERENCES public.vehicles(id),
  quote          text NOT NULL CHECK (char_length(quote) BETWEEN 12 AND 800),
  quote_hash     text NOT NULL,
  low_usd        numeric(12,2) NOT NULL CHECK (low_usd > 0),
  high_usd       numeric(12,2) CHECK (high_usd IS NULL OR high_usd >= low_usd),
  spend_scope    text NOT NULL CHECK (spend_scope IN ('since_purchase','whole_ownership','task')),
  statement_kind text NOT NULL CHECK (statement_kind IN ('estimate','at_least','total')),
  witness_class  text NOT NULL CHECK (witness_class IN ('seller_statement','invoices_shown','invoices_itemised')),
  system_key     text REFERENCES public.receipt_line_systems(system_key),
  source_url     text NOT NULL CHECK (source_url ~ '^https?://'),
  read_at        timestamptz NOT NULL,
  reader         jsonb NOT NULL DEFAULT '{}'::jsonb,
  superseded_by  uuid REFERENCES public.reported_spend_statements(id),
  superseded_at  timestamptz,
  landed_at      timestamptz NOT NULL DEFAULT now(),
  CHECK (since_event_id IS DISTINCT FROM sell_event_id),
  CHECK ((superseded_by IS NULL) = (superseded_at IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS reported_spend_statements_replay
  ON public.reported_spend_statements (sell_event_id, quote_hash, low_usd, coalesce(high_usd, -1));
CREATE INDEX IF NOT EXISTS reported_spend_statements_vehicle ON public.reported_spend_statements (vehicle_id);

COMMENT ON TABLE public.reported_spend_statements IS
  'One statement of money spent on a car, made on one sale listing (grain: sale event x quote x figures). Testimony: written only by record_reported_spend_statement, append-only, changed only by supersession. witness_class says what stands behind the figure. Read by the hold measure with vehicle_resale_spans.';

ALTER TABLE public.reported_spend_statements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.reported_spend_statements FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.reported_spend_statements TO service_role;

CREATE OR REPLACE FUNCTION public.guard_reported_spend_statement()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, public AS $fn$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'reported_spend_statements: a landed statement is never deleted; supersede it' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF coalesce(current_setting('nuke.reported_spend_writer', true), '') IS DISTINCT FROM NEW.id::text THEN
      RAISE EXCEPTION 'reported_spend_statements: rows land only through record_reported_spend_statement' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  IF (to_jsonb(NEW) - 'superseded_by' - 'superseded_at') IS DISTINCT FROM (to_jsonb(OLD) - 'superseded_by' - 'superseded_at')
     OR OLD.superseded_by IS NOT NULL THEN
    RAISE EXCEPTION 'reported_spend_statements: only an unset supersession may be set' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $fn$;

DROP TRIGGER IF EXISTS trg_guard_reported_spend_statement ON public.reported_spend_statements;
CREATE TRIGGER trg_guard_reported_spend_statement BEFORE INSERT OR UPDATE OR DELETE ON public.reported_spend_statements
  FOR EACH ROW EXECUTE FUNCTION public.guard_reported_spend_statement();

CREATE OR REPLACE FUNCTION public.record_reported_spend_statement(
  p_sell_event_id uuid, p_quote text, p_low numeric, p_high numeric, p_qualifiers jsonb, p_reader jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE
  q        jsonb := coalesce(p_qualifiers, '{}'::jsonb);
  ev       public.vehicle_events%ROWTYPE;
  since_ev public.vehicle_events%ROWTYPE;
  v_quote  text := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g'));
  v_hash   text;
  reasons  text[] := '{}';
  existing uuid;
  new_id   uuid := gen_random_uuid();
  v_since  uuid := NULLIF(q ->> 'since_event_id', '')::uuid;
  v_sup    uuid := NULLIF(q ->> 'supersedes', '')::uuid;
BEGIN
  SELECT * INTO ev FROM public.vehicle_events e WHERE e.id = p_sell_event_id;
  IF NOT FOUND THEN reasons := array_append(reasons, 'sell_event_unknown');
  ELSE
    IF ev.vehicle_id IS NULL THEN reasons := array_append(reasons, 'sell_event_has_no_vehicle'); END IF;
    IF coalesce(ev.source_url, '') !~ '^https?://' THEN reasons := array_append(reasons, 'sell_event_has_no_listing_url'); END IF;
    IF ev.duplicate_of_event_id IS NOT NULL THEN reasons := array_append(reasons, 'sell_event_is_a_duplicate'); END IF;
  END IF;
  IF char_length(v_quote) NOT BETWEEN 12 AND 800 THEN reasons := array_append(reasons, 'quote_length'); END IF;
  IF v_quote !~ '[$€£]\s?\d|\d\s?(k|K|thousand|dollars)' THEN reasons := array_append(reasons, 'quote_names_no_amount'); END IF;
  IF p_low IS NULL OR p_low <= 0 THEN reasons := array_append(reasons, 'low_not_positive'); END IF;
  IF p_high IS NOT NULL AND p_high < p_low THEN reasons := array_append(reasons, 'high_below_low'); END IF;
  IF coalesce(q ->> 'spend_scope', '') NOT IN ('since_purchase','whole_ownership','task') THEN reasons := array_append(reasons, 'spend_scope'); END IF;
  IF coalesce(q ->> 'statement_kind', '') NOT IN ('estimate','at_least','total') THEN reasons := array_append(reasons, 'statement_kind'); END IF;
  IF coalesce(q ->> 'witness_class', '') NOT IN ('seller_statement','invoices_shown','invoices_itemised') THEN reasons := array_append(reasons, 'witness_class'); END IF;
  IF q ->> 'system_key' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.receipt_line_systems s WHERE s.system_key = q ->> 'system_key') THEN
    reasons := array_append(reasons, 'system_key_unknown');
  END IF;
  IF NULLIF(q ->> 'read_at', '') IS NULL THEN reasons := array_append(reasons, 'read_at_missing'); END IF;
  IF v_since IS NOT NULL THEN
    SELECT * INTO since_ev FROM public.vehicle_events e WHERE e.id = v_since;
    IF NOT FOUND THEN reasons := array_append(reasons, 'since_event_unknown');
    ELSIF since_ev.vehicle_id IS DISTINCT FROM ev.vehicle_id THEN reasons := array_append(reasons, 'since_event_is_another_vehicle');
    ELSIF coalesce(since_ev.sold_at, since_ev.ended_at) >= coalesce(ev.sold_at, ev.ended_at) THEN reasons := array_append(reasons, 'since_event_not_earlier');
    END IF;
  END IF;
  IF cardinality(reasons) > 0 THEN
    RETURN jsonb_build_object('disposition', 'refused', 'reasons', to_jsonb(reasons), 'writes', 0);
  END IF;

  v_hash := md5(lower(v_quote));
  PERFORM pg_advisory_xact_lock(hashtextextended('reported_spend_v1:' || p_sell_event_id || ':' || v_hash || ':'
                                                 || trim_scale(p_low) || ':' || coalesce(trim_scale(p_high)::text, ''), 0));
  SELECT r.id INTO existing FROM public.reported_spend_statements r
   WHERE r.sell_event_id = p_sell_event_id AND r.quote_hash = v_hash AND r.low_usd = p_low
     AND coalesce(r.high_usd, -1) = coalesce(p_high, -1);
  IF existing IS NOT NULL THEN
    RETURN jsonb_build_object('disposition', 'landed', 'statement_id', existing, 'duplicate', true, 'writes', 0);
  END IF;

  PERFORM set_config('nuke.reported_spend_writer', new_id::text, true);
  INSERT INTO public.reported_spend_statements (id, sell_event_id, since_event_id, vehicle_id, quote, quote_hash, low_usd,
    high_usd, spend_scope, statement_kind, witness_class, system_key, source_url, read_at, reader)
  VALUES (new_id, p_sell_event_id, v_since, ev.vehicle_id, v_quote, v_hash, p_low, p_high, q ->> 'spend_scope',
    q ->> 'statement_kind', q ->> 'witness_class', q ->> 'system_key', ev.source_url, (q ->> 'read_at')::timestamptz,
    coalesce(p_reader, '{}'::jsonb));
  PERFORM set_config('nuke.reported_spend_writer', '', true);

  IF v_sup IS NOT NULL THEN
    UPDATE public.reported_spend_statements SET superseded_by = new_id, superseded_at = now()
     WHERE id = v_sup AND sell_event_id = p_sell_event_id AND superseded_by IS NULL;
  END IF;
  RETURN jsonb_build_object('disposition', 'landed', 'statement_id', new_id, 'duplicate', false, 'writes', 1);
END $fn$;
COMMENT ON FUNCTION public.record_reported_spend_statement(uuid, text, numeric, numeric, jsonb, jsonb) IS
  'The one writer of reported_spend_statements. qualifiers: spend_scope, statement_kind, witness_class, read_at (when the listing page was read), optional since_event_id, system_key, supersedes. Refuses with reasons and writes nothing; a replay returns the landed row.';
REVOKE ALL ON FUNCTION public.record_reported_spend_statement(uuid, text, numeric, numeric, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_reported_spend_statement(uuid, text, numeric, numeric, jsonb, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.vehicle_resale_spans(p_vehicle_id uuid)
RETURNS TABLE (vehicle_id uuid, buy_event_id uuid, sell_event_id uuid, buy_usd numeric, sell_usd numeric,
               bought_on date, sold_on date, days_held integer, usable boolean, unusable_reason text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH ev AS (
    SELECT DISTINCT ON (e.happened_at::date, e.sold_price)
           e.event_id, e.vehicle_id, e.sold_price, e.happened_at::date AS d, ve.source_url,
           (ve.duplicate_of_event_id IS NOT NULL) AS dup, (coalesce(cardinality(ve.source_suspect), 0) > 0) AS suspect
      FROM public.mv_source_episodes e JOIN public.vehicle_events ve ON ve.id = e.event_id
     WHERE e.vehicle_id = p_vehicle_id AND e.status = 'sold' AND e.sold_price > 0 AND e.happened_at IS NOT NULL
     ORDER BY e.happened_at::date, e.sold_price, e.event_id
  ), s AS (
    SELECT ev.*, lag(event_id) OVER w AS p_event, lag(sold_price) OVER w AS p_price, lag(d) OVER w AS p_d,
           lag(source_url) OVER w AS p_url, lag(dup) OVER w AS p_dup, lag(suspect) OVER w AS p_suspect
      FROM ev WINDOW w AS (ORDER BY d, event_id)
  )
  SELECT s.vehicle_id, s.p_event, s.event_id, s.p_price, s.sold_price, s.p_d, s.d, (s.d - s.p_d),
         r.reason IS NULL, r.reason
    FROM s CROSS JOIN LATERAL (SELECT CASE
           WHEN s.dup OR s.p_dup THEN 'duplicate_event'
           WHEN s.suspect OR s.p_suspect THEN 'source_suspect'
           WHEN regexp_replace(lower(coalesce(s.source_url, '')), '/+$', '') = regexp_replace(lower(coalesce(s.p_url, '')), '/+$', '') THEN 'same_listing'
           WHEN s.d - s.p_d < 60 THEN 'under_60_days'
         END AS reason) r
   WHERE s.p_event IS NOT NULL
   ORDER BY s.d;
$fn$;
COMMENT ON FUNCTION public.vehicle_resale_spans(uuid) IS
  'Consecutive sold episodes of one vehicle as (bought, sold again) pairs from mv_source_episodes, one row per pair, with usable and the reason when not (duplicate_event, source_suspect, same_listing, under_60_days).';
REVOKE ALL ON FUNCTION public.vehicle_resale_spans(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_resale_spans(uuid) TO service_role;

COMMIT;
