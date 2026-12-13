-- island.booking_event: a day's stays are re-derived when that day's calendar run is re-read (2026-12-10: the 05:15 run
-- lost most hosts to a network outage and was re-run). The re-run's diff replaces the earlier one for that day, so the
-- writer now retires (superseded_at) a live row of a landed day that the new payload no longer contains. Rows are never
-- deleted; readers see live rows only. Live key: unique (unit_key, observed_on, night_start, night_end, change) among
-- rows with superseded_at IS NULL.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

ALTER TABLE island.booking_event ADD COLUMN superseded_at timestamptz;
COMMENT ON COLUMN island.booking_event.superseded_at IS 'When a later landing of the same snapshot day no longer contained this stay (the day was re-read); null while live.';
ALTER TABLE island.booking_event DROP CONSTRAINT booking_event_key;
CREATE UNIQUE INDEX booking_event_live_key ON island.booking_event (unit_key, observed_on, night_start, night_end, change)
  WHERE superseded_at IS NULL;

CREATE OR REPLACE FUNCTION public.island_land_booking_events(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n_ins int; n_val int; n_ret int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_booking_events: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_booking_events', true);
  CREATE TEMP TABLE _be ON COMMIT DROP AS
  SELECT x.*, v.id AS villa_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, unit_kind text, area text, bedrooms int, night_start date, night_end date,
                                  nights int, change text, seen_by text[], observed_on date, value_usd numeric,
                                  value_method text, value_rate_source text, unpriced_nights int, document_id uuid,
                                  value_document_id uuid)
  LEFT JOIN island.villa v ON v.villa_key = x.unit_key;

  -- A payload carries whole snapshot days: a live stay of one of its days that it no longer contains is retired.
  UPDATE island.booking_event e SET superseded_at = now()
  WHERE e.superseded_at IS NULL
    AND e.observed_on IN (SELECT DISTINCT b.observed_on FROM _be b)
    AND NOT EXISTS (SELECT 1 FROM _be b
                    WHERE b.unit_key = e.unit_key AND b.observed_on = e.observed_on AND b.night_start = e.night_start
                      AND b.night_end = e.night_end AND b.change = e.change);
  GET DIAGNOSTICS n_ret = ROW_COUNT;

  INSERT INTO island.booking_event (unit_key, villa_id, unit_kind, area, bedrooms, night_start, night_end, nights, change,
                                    seen_by, observed_on, value_usd, value_method, value_rate_source, unpriced_nights,
                                    document_id, value_document_id)
  SELECT unit_key, villa_id, unit_kind, area, bedrooms, night_start, night_end, nights, change, seen_by, observed_on,
         value_usd, value_method, value_rate_source, unpriced_nights, document_id, value_document_id
  FROM _be
  ON CONFLICT (unit_key, observed_on, night_start, night_end, change) WHERE superseded_at IS NULL DO NOTHING;
  GET DIAGNOSTICS n_ins = ROW_COUNT;

  -- A value computed later for a live event: fill it once, never rewrite a stated value.
  UPDATE island.booking_event e
  SET value_usd = b.value_usd, value_method = b.value_method, value_rate_source = b.value_rate_source,
      unpriced_nights = b.unpriced_nights, value_document_id = b.value_document_id
  FROM _be b
  WHERE e.superseded_at IS NULL AND e.unit_key = b.unit_key AND e.observed_on = b.observed_on
    AND e.night_start = b.night_start AND e.night_end = b.night_end AND e.change = b.change
    AND e.value_usd IS NULL AND b.value_usd IS NOT NULL;
  GET DIAGNOSTICS n_val = ROW_COUNT;
  RETURN jsonb_build_object('events_inserted', n_ins, 'values_filled', n_val, 'events_retired', n_ret,
                            'seen', jsonb_array_length(p));
END
$$;
COMMENT ON FUNCTION public.island_land_booking_events(jsonb) IS 'Sanctioned writer for island.booking_event. p = [{unit_key, unit_kind, area, bedrooms, night_start, night_end, nights, change, seen_by[], observed_on, value_usd, value_method, value_rate_source, unpriced_nights, document_id, value_document_id}], carrying whole snapshot days. A live stay of a day in the payload that the payload no longer contains is retired (superseded_at). Idempotent on the live key; a value arriving later fills an empty value once. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_booking_events(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_land_booking_events(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_booking_events(jsonb) TO service_role;

CREATE OR REPLACE VIEW public.v_island_booking_feed AS
SELECT e.id AS event_id, e.unit_key AS unit_id, e.villa_id, e.unit_kind, e.area, e.bedrooms,
       e.night_start, e.night_end, e.nights, e.change,
       e.value_usd, e.value_is_estimate, e.value_rate_source AS rate_source, e.value_method,
       e.seen_by AS first_seen_by, e.observed_on,
       (e.observed_on::timestamp AT TIME ZONE 'America/St_Barthelemy') AS observed_at
FROM island.booking_event e
WHERE e.superseded_at IS NULL;
COMMENT ON VIEW public.v_island_booking_feed IS 'Live stays that turned booked or released between two daily calendar snapshots (a re-read day replaces its earlier stays), with their value estimate. first_seen_by = the calendars that showed the flip. No names.';

CREATE OR REPLACE VIEW public.v_island_header AS
WITH latest_booking_day AS (SELECT max(observed_on) AS d FROM island.booking_event WHERE superseded_at IS NULL),
stays AS (
  SELECT count(*) FILTER (WHERE change = 'booked') AS booked, count(*) FILTER (WHERE change = 'released') AS released,
         sum(value_usd) FILTER (WHERE change = 'booked') AS booked_value,
         count(*) FILTER (WHERE change = 'booked' AND value_usd IS NULL) AS booked_unvalued,
         max(landed_at) AS landed
  FROM island.booking_event, latest_booking_day WHERE observed_on = latest_booking_day.d AND superseded_at IS NULL
),
people AS (
  SELECT DISTINCT ON (subject_date) * FROM island.fact
  WHERE key = 'people_on_island' AND subject_key = 'total_extended_headline'
  ORDER BY subject_date, computed_at DESC
),
nye AS (
  SELECT DISTINCT ON (f.subject_date) f.* FROM island.fact f
  WHERE f.key = 'villa_bedroom_fill_week' AND f.subject_date = DATE '2026-12-26'
  ORDER BY f.subject_date, f.computed_at DESC
),
tonight AS (
  SELECT avg(c.fill) AS fill, count(*) AS venues, max(c.observed_at) AS as_of
  FROM (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c JOIN island.unit u ON u.id = c.unit_id
  WHERE u.kind = 'table_shift' AND c.fill IS NOT NULL
    AND lower(c.span) = (now() AT TIME ZONE 'America/St_Barthelemy')::date
),
cars AS (
  SELECT count(*) FILTER (WHERE c.state = 'free') AS offered, count(*) AS groups, max(c.observed_at) AS as_of
  FROM (SELECT DISTINCT ON (o.unit_id, o.span) o.*
        FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
        ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c JOIN island.unit u ON u.id = c.unit_id
  WHERE u.kind = 'car' AND (now() AT TIME ZONE 'America/St_Barthelemy')::date <= lower(c.span)
    AND lower(c.span) < (now() AT TIME ZONE 'America/St_Barthelemy')::date + 7
)
SELECT 'stays_booked_since_snapshot'::text AS key, s.booked::numeric AS value, NULL::numeric AS low, NULL::numeric AS high,
       'stays'::text AS unit, s.landed AS as_of, false AS is_estimate,
       'island.booking_event rows with change booked on the newest snapshot day (' || d.d || '); ' || s.released || ' released the same day'::text AS method,
       'agency and Airbnb calendars, daily snapshots'::text AS source
FROM stays s, latest_booking_day d WHERE d.d IS NOT NULL
UNION ALL
SELECT 'stays_booked_value', s.booked_value, NULL, NULL, 'usd', s.landed, true,
       'sum of value_usd over those stays (' || s.booked_unvalued || ' without a value); booked nights x median published agency rate; Airbnb quote x season fallback; EUR->USD 1.0880',
       'booking_value.py over agency rate tables'
FROM stays s, latest_booking_day d WHERE d.d IS NOT NULL
UNION ALL
SELECT 'people_on_island', p.value, p.low, p.high, p.unit, p.computed_at, p.is_estimate,
       p.method || ' (night of ' || p.subject_date || ')', p.sources
FROM people p
UNION ALL
SELECT 'nye_villa_fill', n.value, n.low, n.high, n.unit, n.computed_at, n.is_estimate,
       n.method || ' (week starting ' || n.subject_date || ')', n.sources
FROM nye n
UNION ALL
SELECT 'tonight_restaurant_fill', round(t.fill, 3), NULL, NULL, 'share of published slots', t.as_of, false,
       'mean covers_fill over ' || t.venues || ' venues with bookable inventory tonight (primary service)', 'SevenRooms availability'
FROM tonight t WHERE t.venues > 0
UNION ALL
SELECT 'rental_car_groups_offered_this_week', c.offered, NULL, NULL, 'car groups', c.as_of, false,
       c.offered || ' of ' || c.groups || ' renter car groups offered for a pickup in the next 7 days', 'renter booking engines'
FROM cars c WHERE c.groups > 0;
COMMENT ON VIEW public.v_island_header IS 'Island header facts, one row per key, each with as_of, method and source: live stays booked on the newest snapshot day and their estimated value, people on island (night of 2026-12-31), NYE villa fill (newest villa_bedroom_fill_week fact), tonight''s restaurant fill, rental car groups still offered this week.';

COMMIT;

NOTIFY pgrst, 'reload schema';
