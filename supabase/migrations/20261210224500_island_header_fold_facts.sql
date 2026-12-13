-- v_island_header read island.v_island_beds_week live through island_nye_villa_bedrooms(): 1.6 s of execution per
-- call and 6.7-9.0 s cold for anon (measured 2026-12-10). The week fold is now written once per landing as
-- island.fact rows (key villa_bedroom_fill_week, one per week, computed_at = newest calendar read), and the header reads
-- the newest of those. island_nye_villa_bedrooms() is left in place, unused by the header.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

CREATE FUNCTION public.island_fold_header_facts(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; v_at timestamptz; v_doc uuid;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_header_facts', true);
  SELECT cr.fetched_at, cr.document_id INTO v_at, v_doc
  FROM island.calendar_read cr ORDER BY cr.fetched_at DESC, cr.landed_at DESC LIMIT 1;
  IF v_at IS NULL THEN
    RETURN jsonb_build_object('facts_inserted', 0, 'reason', 'no calendar read');
  END IF;
  INSERT INTO island.fact (key, subject_key, subject_date, value, low, high, unit, is_estimate, method, sources, computed_at, document_id)
  SELECT 'villa_bedroom_fill_week', '', b.week_start,
         round(b.bedrooms_booked::numeric / t, 3),
         round(b.bedrooms_booked::numeric / t, 3),
         round((b.bedrooms_booked + b.bedrooms_conflict)::numeric / t, 3),
         'share of read villa bedrooms', true,
         'island.v_island_beds_week: booked bedrooms over booked + conflicting + open; high counts conflicting calendars as booked',
         format('bedrooms booked %s, conflicting %s, open %s; villas booked %s, conflicting %s, open %s, unknown %s',
                b.bedrooms_booked, b.bedrooms_conflict, b.bedrooms_open, b.villas_booked, b.villas_conflict, b.villas_open,
                b.villas_unknown),
         v_at, v_doc
  FROM island.v_island_beds_week b
  CROSS JOIN LATERAL (SELECT nullif(b.bedrooms_booked + b.bedrooms_conflict + b.bedrooms_open, 0)::numeric AS t) x
  WHERE x.t IS NOT NULL
  ON CONFLICT ON CONSTRAINT fact_key DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('facts_inserted', n, 'computed_at', v_at);
END
$$;
COMMENT ON FUNCTION public.island_fold_header_facts(jsonb) IS 'Fold writer: one island.fact row per week of island.v_island_beds_week (key villa_bedroom_fill_week), stamped with the newest calendar read and its document. Idempotent: the same newest read writes nothing new. Called by the landers after calendar reads land. service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_header_facts(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_fold_header_facts(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_header_facts(jsonb) TO service_role;

CREATE OR REPLACE VIEW public.v_island_header AS
WITH latest_booking_day AS (SELECT max(observed_on) AS d FROM island.booking_event),
stays AS (
  SELECT count(*) FILTER (WHERE change = 'booked') AS booked, count(*) FILTER (WHERE change = 'released') AS released,
         sum(value_usd) FILTER (WHERE change = 'booked') AS booked_value,
         count(*) FILTER (WHERE change = 'booked' AND value_usd IS NULL) AS booked_unvalued,
         max(landed_at) AS landed
  FROM island.booking_event, latest_booking_day WHERE observed_on = latest_booking_day.d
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
COMMENT ON VIEW public.v_island_header IS 'Island header facts, one row per key, each with as_of, method and source: stays booked on the newest snapshot day and their estimated value, people on island (night of 2026-12-31), NYE villa fill (newest villa_bedroom_fill_week fact), tonight''s restaurant fill, rental car groups still offered this week.';

SELECT public.island_fold_header_facts('{}'::jsonb);

COMMIT;

NOTIFY pgrst, 'reload schema';
