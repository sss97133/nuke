-- A car's newest recorded sale reaches the car, whichever house sold it and whichever listing the car was built from.
--
-- WHY (read 2026-12-24). Of 1,419 public cars holding a sold auction_events row (0.4% page sample, 5 houses), 41 showed
-- the price of an older sale and 14 showed no price. trg_project_bat_result_to_vehicle covers BaT only, and only when the
-- vehicle's listing_url is that lot. Of 29 such cars corrected by hand that day, 23 had the sale on another listing and
-- 7 of those had received it through a merge, which changes vehicle_id and no result column.
--
-- SHAPE: no new writer. correct_vehicle_sale_provenance_batch stays the only writer of the vehicle's sale fields.
--   vehicle_sale_carry_plan(uuid[])   one row per car: verdict, and for verdict 'write' the cited correction. Reads only.
--   vehicle_sale_carry_queue          append-only, no unique key, so a result write never waits on the drain.
--   trg_queue_vehicle_sale_carry      on auction_events: insert, or a change of result, amount, date, duplicate or car.
--   vehicle_sale_carry_tick()         job: drains the queue, and walks every car with a sold lot, which clears the backlog
--                                     and finds again anything a trigger missed.
--   vehicle_sale_carry_held           cars the plan would not write, with the reason. vehicle_sale_carry_daily counts.
--
-- RULES: the newest sold lot (duplicates left out) decides, by its closing day. A car dated later than that lot is left
-- alone. The same sale is a closing day within 3 days. An undated car marked sold at another price is held, as are two
-- prices for one sale, a newest sale without a price, a price equal to the model year, and any currency but USD.
-- A sale whose page address names another year is held too: 139 of 618 sampled Barrett-Jackson sold rows carry the day
-- they were loaded as their closing day (2026-12-24).
-- A car that is for sale, or has a later lot, gets the price and the day and keeps its status.
-- Undo: supabase/rollbacks/20261225020000_carry_latest_sale_to_vehicle_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

-- guardrail-allow(center-key-fk): vehicle_sale_carry_queue.vehicle_id: rows live for minutes and copy auction_events.vehicle_id, which has the key; a second check on every sold lot buys nothing
CREATE TABLE IF NOT EXISTS public.vehicle_sale_carry_queue (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id uuid NOT NULL,
  reason text NOT NULL,
  queued_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.vehicle_sale_carry_held (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  event_id uuid,
  verdict text NOT NULL,
  detail jsonb,
  seen_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.vehicle_sale_carry_daily (
  day date NOT NULL,
  verdict text NOT NULL,
  n integer NOT NULL DEFAULT 0,
  PRIMARY KEY (day, verdict));
CREATE TABLE IF NOT EXISTS public.vehicle_sale_carry_cursor (
  only_row boolean PRIMARY KEY DEFAULT true CHECK (only_row),
  after_vehicle uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
  laps integer NOT NULL DEFAULT 0,
  lap_done_at timestamptz);
INSERT INTO public.vehicle_sale_carry_cursor DEFAULT VALUES ON CONFLICT DO NOTHING;

ALTER TABLE public.vehicle_sale_carry_queue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_sale_carry_held ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_sale_carry_daily ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_sale_carry_cursor ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_sale_carry_queue, public.vehicle_sale_carry_held,
  public.vehicle_sale_carry_daily, public.vehicle_sale_carry_cursor FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_carry_queue, public.vehicle_sale_carry_held,
  public.vehicle_sale_carry_daily, public.vehicle_sale_carry_cursor TO service_role;
COMMENT ON TABLE public.vehicle_sale_carry_queue IS 'Cars whose recorded sales changed, waiting for vehicle_sale_carry_tick(). Append-only for writers; the job removes what it has read.';
COMMENT ON TABLE public.vehicle_sale_carry_held IS 'Cars whose newest recorded sale was not copied onto the car, with the reason (vehicle_sale_carry_plan verdict).';
COMMENT ON TABLE public.vehicle_sale_carry_daily IS 'Cars handled by vehicle_sale_carry_tick() per UTC day and verdict. written = the car''s sale fields were corrected.';
COMMENT ON TABLE public.vehicle_sale_carry_cursor IS 'Where vehicle_sale_carry_tick() is in its walk over every car with a sold lot, and how many laps it has done.';

CREATE OR REPLACE FUNCTION public.vehicle_sale_carry_plan(p_vehicles uuid[])
 RETURNS TABLE (vehicle_id uuid, event_id uuid, verdict text, correction jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH pick AS (
    SELECT v.id, v.year, v.sale_price, v.sale_date::date AS sale_date, v.sale_status, v.auction_outcome, v.is_for_sale,
           v.sale_price_currency, v.user_id, v.owner_id, v.vin, v.listing_url, v.provenance_metadata,
           e.id AS eid, e.source, e.source_url, e.winning_bid, e.hammer_price, e.gross_price, e.currency_code,
           e.lot_category, e.price_basis_conflict, (e.auction_end_date AT TIME ZONE 'UTC')::date AS sold_on,
           (e.created_at AT TIME ZONE 'UTC')::date AS loaded_on, e.raw_data AS lot
    FROM unnest(p_vehicles) x(vid)
    JOIN vehicles v ON v.id = x.vid AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                   AND v.status IS DISTINCT FROM 'merged'
    CROSS JOIN LATERAL (
      SELECT a.* FROM auction_events a
      WHERE a.vehicle_id = v.id AND a.outcome = 'sold' AND a.duplicate_of IS NULL
        AND a.auction_end_date IS NOT NULL AND a.auction_end_date <= now()
      ORDER BY a.auction_end_date DESC, a.id LIMIT 1) e
  ), judged AS (
    SELECT p.*,
      (p.sale_price IS NOT NULL AND (abs(p.sale_price - p.winning_bid) <= 1
        OR abs(p.sale_price - p.hammer_price) <= 1 OR abs(p.sale_price - p.gross_price) <= 1)) IS TRUE AS same_price,
      (p.sale_date IS NOT NULL AND abs(p.sale_date - p.sold_on) <= 3) AS same_day,
      coalesce(p.is_for_sale, false) OR EXISTS (
        SELECT 1 FROM auction_events l WHERE l.vehicle_id = p.id AND l.duplicate_of IS NULL AND l.outcome IS DISTINCT FROM 'sold'
          AND coalesce(l.auction_end_date, l.auction_start_date, l.created_at) > (p.sold_on + 1)::timestamp AT TIME ZONE 'UTC') AS on_market_since,
      EXISTS (
        SELECT 1 FROM auction_events o WHERE o.vehicle_id = p.id AND o.id <> p.eid AND o.outcome = 'sold' AND o.duplicate_of IS NULL
          AND abs((o.auction_end_date AT TIME ZONE 'UTC')::date - p.sold_on) <= 3
          AND abs(o.winning_bid - p.winning_bid) > 1) AS two_prices
    FROM pick p
  ), ruled AS (
    SELECT j.*, CASE
      WHEN abs(j.winning_bid - j.year) <= 1 THEN 'held_price_is_model_year'
      WHEN substring(j.source_url FROM '-((?:19|20)[0-9]{2})/') <> extract(year FROM j.sold_on)::text THEN 'held_sale_day_disagrees_with_page'
      WHEN j.sale_date > j.sold_on + 3 THEN 'car_has_newer_sale'
      WHEN j.same_day AND j.same_price AND (j.sale_status = 'sold' OR j.on_market_since) THEN 'current'
      WHEN j.user_id IS NOT NULL OR j.owner_id IS NOT NULL THEN 'held_owned_car'
      WHEN j.lot_category IS NOT NULL AND j.lot_category NOT IN ('car', 'motorcycle') THEN 'held_not_a_car_lot'
      WHEN coalesce(j.winning_bid, 0) <= 0 THEN 'held_newest_sale_has_no_price'
      WHEN coalesce(j.currency_code, 'USD') <> 'USD' OR coalesce(j.sale_price_currency, 'USD') <> 'USD'
        OR (j.currency_code IS NULL AND j.source NOT IN ('bat', 'mecum', 'barrett-jackson', 'cars_and_bids', 'pcarmarket'))
        THEN 'held_currency'
      WHEN j.price_basis_conflict IS TRUE OR j.two_prices THEN 'held_two_prices_one_sale'
      WHEN j.same_day AND NOT j.same_price AND j.sale_price IS NOT NULL THEN 'held_two_prices_one_sale'
      WHEN j.sale_date IS NULL AND j.sale_price IS NOT NULL AND NOT j.same_price
        AND (j.sale_status = 'sold' OR j.auction_outcome = 'sold') THEN 'held_undated_sale_other_price'
      -- house-ok: reads every house; this one importer stored the day it loaded a lot as the day it sold, so that date is held
      WHEN j.source = 'barrett-jackson' AND j.sold_on = j.loaded_on THEN 'held_sale_day_is_load_day'
      -- somebody already moved this car off this price, or said this lot did not sell, with a source: that stands
      -- (a 1970 Chevelle recorded sold at Mecum that Mecum's own index lists as bid goes on)
      WHEN EXISTS (
        SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(j.provenance_metadata -> 'sale_provenance_corrections') = 'array'
                                                THEN j.provenance_metadata -> 'sale_provenance_corrections' ELSE '[]'::jsonb END) c
        WHERE c ->> 'asserted_by' IS DISTINCT FROM 'vehicle_sale_carry_tick' AND (
          (c ->> 'field' = 'sale_price' AND NOT j.same_price
            AND CASE WHEN c ->> 'original' ~ '^[0-9]+([.][0-9]+)?$' THEN abs((c ->> 'original')::numeric - j.winning_bid) <= 1 END)
          OR (c ->> 'field' IN ('sale_status', 'auction_outcome') AND c ->> 'original' = 'sold' AND c ->> 'corrected' IS DISTINCT FROM 'sold'
            AND j.sale_status IS DISTINCT FROM 'sold'
            AND regexp_replace(lower(coalesce(j.listing_url, '')), '^https?://(www[.])?|/+$', '', 'g') = regexp_replace(lower(coalesce(j.source_url, '')), '^https?://(www[.])?|/+$', '', 'g')))) THEN 'held_sale_was_corrected_away'
      -- a lot on another page than the car's own must not name another car
      WHEN regexp_replace(lower(coalesce(j.listing_url, '')), '^https?://(www[.])?|/+$', '', 'g')
           <> regexp_replace(lower(coalesce(j.source_url, '')), '^https?://(www[.])?|/+$', '', 'g') THEN CASE
        WHEN abs(substring(j.source_url FROM '/(?:marketplace-)?((?:19|20)[0-9]{2})-[^/]*/?$')::integer - j.year) > 0 THEN 'held_lot_names_another_year'
        WHEN regexp_replace(upper(coalesce(j.lot #>> '{listing_details,vin}', j.lot ->> 'vin', '')), '[^A-Z0-9]', '', 'g')
             NOT IN ('', regexp_replace(upper(coalesce(j.vin, '')), '[^A-Z0-9]', '', 'g')) THEN 'held_lot_names_another_vin'
        ELSE 'write' END
      ELSE 'write' END AS verdict
    FROM judged j
  )
  SELECT r.id, r.eid, r.verdict,
    CASE WHEN r.verdict = 'write' THEN jsonb_build_object(
      'vehicle_id', r.id,
      'source', jsonb_build_object('type', 'auction_event', 'ref', 'auction_events/' || r.eid, 'url', r.source_url,
                                   'title', r.source || ' sale closed ' || r.sold_on, 'run_id', 'vehicle_sale_carry'),
      'corrections',
        CASE WHEN r.same_price THEN '{}'::jsonb ELSE jsonb_build_object('sale_price',
          jsonb_build_object('value', round(r.winning_bid)::bigint::text, 'expected', r.sale_price::text)) END
        || CASE WHEN r.same_day THEN '{}'::jsonb ELSE jsonb_build_object('sale_date',
          jsonb_build_object('value', r.sold_on::text, 'expected', r.sale_date::text)) END
        || CASE WHEN r.on_market_since OR r.sale_status = 'sold' THEN '{}'::jsonb ELSE jsonb_build_object('sale_status',
          jsonb_build_object('value', 'sold', 'expected', r.sale_status)) END
        || CASE WHEN r.on_market_since OR r.auction_outcome = 'sold' THEN '{}'::jsonb ELSE jsonb_build_object('auction_outcome',
          jsonb_build_object('value', 'sold', 'expected', r.auction_outcome)) END) END
  FROM ruled r;
$function$;
COMMENT ON FUNCTION public.vehicle_sale_carry_plan(uuid[]) IS
  'For each car, compares its sale fields with its newest sold auction_events row. verdict write carries one cited correction for correct_vehicle_sale_provenance_batch; held_* names why it is not written; current and car_has_newer_sale need nothing. Reads only.';

CREATE OR REPLACE FUNCTION public.queue_vehicle_sale_carry()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  INSERT INTO vehicle_sale_carry_queue (vehicle_id, reason)
  VALUES (NEW.vehicle_id, CASE WHEN TG_OP = 'UPDATE' AND OLD.vehicle_id IS DISTINCT FROM NEW.vehicle_id THEN 'moved' ELSE 'result' END);
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_sale_carry_tick(p_cars integer DEFAULT 100, p_walk integer DEFAULT 1000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_cars   uuid[];
  v_walked uuid[];
  v_after  uuid;
  v_counts jsonb := '{}'::jsonb;
  v_result jsonb;
  v_say    text;
  r        record;
BEGIN
  IF p_cars NOT BETWEEN 1 AND 500 OR p_walk NOT BETWEEN 0 AND 5000 THEN
    RAISE EXCEPTION 'vehicle_sale_carry_tick: p_cars 1..500, p_walk 0..5000';
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtextextended('vehicle_sale_carry_tick', 0)) THEN
    RETURN jsonb_build_object('status', 'already_running');
  END IF;

  -- the walk only adds cars once the queue is nearly empty, so it cannot outrun the drain
  IF p_walk > 0 AND (SELECT count(*) FROM (SELECT 1 FROM vehicle_sale_carry_queue LIMIT p_cars) q) < p_cars THEN
    SELECT after_vehicle INTO v_after FROM vehicle_sale_carry_cursor;
    SELECT array_agg(s.vehicle_id ORDER BY s.vehicle_id) INTO v_walked FROM (
      SELECT DISTINCT a.vehicle_id FROM (
        SELECT e.vehicle_id FROM auction_events e
        WHERE e.vehicle_id > v_after AND e.duplicate_of IS NULL AND e.outcome = 'sold' AND e.gross_price > 0
          AND (e.lot_category IS NULL OR e.lot_category = ANY (ARRAY['car', 'motorcycle']))
        ORDER BY e.vehicle_id LIMIT p_walk) a) s;
    IF v_walked IS NULL THEN
      UPDATE vehicle_sale_carry_cursor SET after_vehicle = '00000000-0000-0000-0000-000000000000', laps = laps + 1, lap_done_at = now();
    ELSE
      INSERT INTO vehicle_sale_carry_queue (vehicle_id, reason)
      SELECT p.vehicle_id, 'walk' FROM vehicle_sale_carry_plan(v_walked) p
      LEFT JOIN vehicle_sale_carry_held h ON h.vehicle_id = p.vehicle_id AND h.event_id = p.event_id AND h.verdict = p.verdict
      WHERE p.verdict NOT IN ('current', 'car_has_newer_sale') AND h.vehicle_id IS NULL;
      UPDATE vehicle_sale_carry_cursor SET after_vehicle = v_walked[array_length(v_walked, 1)];
    END IF;
  END IF;

  WITH taken AS (
    DELETE FROM vehicle_sale_carry_queue WHERE id IN (
      SELECT id FROM vehicle_sale_carry_queue ORDER BY id LIMIT p_cars FOR UPDATE SKIP LOCKED)
    RETURNING vehicle_id)
  SELECT array_agg(DISTINCT vehicle_id) INTO v_cars FROM taken;

  FOR r IN SELECT * FROM vehicle_sale_carry_plan(coalesce(v_cars, '{}')) LOOP
    v_say := r.verdict;
    IF r.verdict = 'write' THEN
      BEGIN
        v_result := correct_vehicle_sale_provenance_batch(jsonb_build_array(r.correction), 'vehicle_sale_carry_tick',
          'the newest sale on record for this car was not on the car');
        v_say := CASE WHEN jsonb_array_length(coalesce(v_result -> 'stale', '[]'::jsonb)) > 0 THEN 'held_changed_meanwhile'
                      WHEN coalesce((v_result ->> 'fields_corrected')::integer, 0) > 0 THEN 'written' ELSE 'held_writer_noop' END;
      EXCEPTION WHEN query_canceled THEN RAISE;
                WHEN lock_not_available OR deadlock_detected OR serialization_failure THEN
                  INSERT INTO vehicle_sale_carry_queue (vehicle_id, reason) VALUES (r.vehicle_id, 'row_was_locked');
                  v_say := 'later_row_locked';
                WHEN OTHERS THEN v_say := 'held_writer_refused'; v_result := jsonb_build_object('error', SQLERRM, 'state', SQLSTATE);
      END;
    END IF;
    IF v_say LIKE 'held%' THEN
      INSERT INTO vehicle_sale_carry_held AS h (vehicle_id, event_id, verdict, detail)
      VALUES (r.vehicle_id, r.event_id, v_say, CASE WHEN r.verdict = 'write' THEN v_result END)
      ON CONFLICT (vehicle_id) DO UPDATE SET event_id = excluded.event_id, verdict = excluded.verdict, detail = excluded.detail, seen_at = now();
    ELSE
      DELETE FROM vehicle_sale_carry_held h WHERE h.vehicle_id = r.vehicle_id;
    END IF;
    v_counts := v_counts || jsonb_build_object(v_say, coalesce((v_counts ->> v_say)::integer, 0) + 1);
  END LOOP;

  INSERT INTO vehicle_sale_carry_daily AS d (day, verdict, n)
  SELECT (now() AT TIME ZONE 'UTC')::date, key, value::integer FROM jsonb_each_text(v_counts)
  ON CONFLICT (day, verdict) DO UPDATE SET n = d.n + excluded.n;
  RETURN jsonb_build_object('status', 'ok', 'cars', coalesce(array_length(v_cars, 1), 0),
                            'walked', coalesce(array_length(v_walked, 1), 0), 'verdicts', v_counts);
END;
$function$;
COMMENT ON FUNCTION public.vehicle_sale_carry_tick(integer, integer) IS
  'Job (cron vehicle-sale-carry): copies the newest recorded sale onto cars in vehicle_sale_carry_queue through correct_vehicle_sale_provenance_batch, and walks p_walk sold lots further to find cars that lag. Held cars go to vehicle_sale_carry_held; counts to vehicle_sale_carry_daily.';

REVOKE ALL ON FUNCTION public.vehicle_sale_carry_plan(uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.queue_vehicle_sale_carry() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vehicle_sale_carry_tick(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_carry_plan(uuid[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_carry_tick(integer, integer) TO service_role;

DO $cron$
BEGIN
  -- stands still while lots close, like the other sweeps
  IF to_regclass('public.platform_config') IS NOT NULL THEN
    UPDATE public.platform_config
       SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["vehicle-sale-carry"]'::jsonb)
     WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
       AND NOT (config_value -> 'jobs') ? 'vehicle-sale-carry';
  END IF;
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('vehicle-sale-carry', '3-59/5 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '3s'; SELECT public.vehicle_sale_carry_tick(60, 1000) WHERE NOT public.auction_close_yield('vehicle-sale-carry');$cmd$);
  END IF;
  IF to_regproc('public.job_registry_register') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'vehicle-sale-carry') THEN
      PERFORM public.job_registry_register('vehicle-sale-carry', 'skylar',
        'Copies each car''s newest recorded sale (any house, any listing, or received in a merge) onto the car, and holds the ambiguous ones with a reason.',
        45000, 12, 0.10, interval '1 hour', 0.05,
        'vehicle-sale-carry: the plan reads 500 cars in 1.1 to 2.6 s and the walk 1,000 lots in 15 ms (2026-12-24); at most 60 cars written a run; budget to be reset from its first day.',
        'migration 20261225020000_carry_latest_sale_to_vehicle', false, 3,
        'supabase/migrations/20261225020000_carry_latest_sale_to_vehicle.sql');
    END IF;
  END IF;
END
$cron$;
COMMIT;

-- The triggers go on last, in their own transaction, holding no lock but auction_events'. In one transaction with the
-- tables above (whose foreign key locks vehicles) this deadlocked with a writer that takes auction_events first
-- (2026-12-25 00:18Z), and a single 3 s wait then timed out. Each try waits 2 s at most, so writers are never held long.
BEGIN;
SET LOCAL statement_timeout = '90s';
SET LOCAL lock_timeout = '2s';
DO $triggers$
BEGIN
  FOR i IN 1..20 LOOP
    BEGIN
      LOCK TABLE public.auction_events IN SHARE ROW EXCLUSIVE MODE;
      CREATE OR REPLACE TRIGGER trg_queue_vehicle_sale_carry_insert
        AFTER INSERT ON public.auction_events
        FOR EACH ROW WHEN (NEW.outcome = 'sold' AND NEW.vehicle_id IS NOT NULL)
        EXECUTE FUNCTION public.queue_vehicle_sale_carry();
      CREATE OR REPLACE TRIGGER trg_queue_vehicle_sale_carry_update
        AFTER UPDATE ON public.auction_events
        FOR EACH ROW WHEN (NEW.outcome = 'sold' AND NEW.vehicle_id IS NOT NULL AND (
          OLD.outcome IS DISTINCT FROM NEW.outcome OR OLD.vehicle_id IS DISTINCT FROM NEW.vehicle_id
          OR OLD.winning_bid IS DISTINCT FROM NEW.winning_bid OR OLD.auction_end_date IS DISTINCT FROM NEW.auction_end_date
          OR OLD.duplicate_of IS DISTINCT FROM NEW.duplicate_of))
        EXECUTE FUNCTION public.queue_vehicle_sale_carry();
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END
$triggers$;
COMMIT;
