-- A season's years are not a range of rooms: "Noel-Nouvel-An 26/27 / 3 chambres" is a rate for 3 rooms.
--
-- WHY. The rooms of a rate are read from its season's name, and a range ("2-3 br", "1 / 2 ch.") gives none. "26/27 / 3" was taken for one.
--   So 253 running rates on 84 villas named no rooms (counted 2026-12-30), among them the whole New Year season of Marla Villas on 73. The
--   villa's page kept them under "bedrooms unconfirmed" and the list left them out: one villa had no price tonight although its agency
--   publishes one, and two showed a dearer one.
-- WHAT.
--   island.rate_rooms      takes a pair of years out of the name before it looks for a range.
--   public.v_unit_rates    bedrooms = the rooms the rate is for, by its own column or by its season's name. The app reads this column before it
--                          reads the name, so installed apps follow without an update. Same 15 columns, types and rows.
-- Guests may now call island.rate_rooms, which v_unit_rates calls in their name: it reads two values and no table.
-- Tables written: island.rate_left_out and island.villa_price, by their fold.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

CREATE OR REPLACE FUNCTION island.rate_rooms(label text, bedrooms integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
  SELECT CASE
    WHEN bedrooms > 0 THEN bedrooms
    WHEN regexp_count(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 'i') = 1
     AND regexp_replace(left(label, regexp_instr(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 1, 0, 'i', 1) - 1),
                        '\y(?:20)?2\d\s*[/\-–]\s*(?:20)?[23]\d\y', '', 'g')
         !~* '\y\d{1,2}\s*(?:[&/,\-–]|to|or|à)\s*$'
    THEN regexp_substr(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 1, 'i', 1)::integer
  END
$$;
COMMENT ON FUNCTION island.rate_rooms(text, integer) IS
  'The rooms a published rate is for: its bedrooms column, else the only number of rooms in its season''s name ("5 br", "3 ch.", "4 Bedrooms"). A range ("1 & 2 BR") or two numbers give null; a pair of years ("26/27 / 3 chambres") is no range. v_unit_rates.bedrooms carries the answer to the app.';
GRANT EXECUTE ON FUNCTION island.rate_rooms(text, integer) TO anon, authenticated;

CREATE OR REPLACE VIEW public.v_unit_rates AS
SELECT r.unit_id,
       r.agency,
       r.amount AS rate,
       r.currency,
       r.per AS rate_unit,
       r.per_night AS rate_per_night,
       r.label AS season_label,
       lower(part.nights) AS season_start,
       upper(part.nights) - 1 AS season_end,
       r.rooms AS bedrooms,
       r.min_nights,
       r.source_url,
       r.fetched_at AS observed_at,
       r.org_id,
       r.host
  FROM island.v_rate_latest r
  LEFT JOIN LATERAL (
    SELECT range_agg(x.nights) AS nights
      FROM island.rate_left_out o, unnest(o.nights) x(nights)
     WHERE o.property_id = r.property_id AND o.source = r.source AND o.fetched_at = r.fetched_at AND o.ordinal = r.ordinal
  ) cut ON true
 CROSS JOIN LATERAL unnest(datemultirange(daterange(r.start_on, r.end_on, '[]')) - coalesce(cut.nights, '{}'::datemultirange)) part(nights)
 WHERE upper(part.nights) IS NULL OR upper(part.nights) > (now() AT TIME ZONE 'America/St_Barthelemy')::date;
COMMENT ON COLUMN public.v_unit_rates.bedrooms IS 'The rooms the rate is for: as its agency lists them, else as its season''s name says (island.rate_rooms). Null = it does not say.';

DO $again$
DECLARE v_reading jsonb := public.island_fold_villa_prices();
BEGIN
  IF v_reading ->> 'status' IS DISTINCT FROM 'passed' THEN RAISE EXCEPTION 'the villa list and the villa page disagree: %', v_reading; END IF;
  RAISE NOTICE 'island_fold_villa_prices: %', v_reading;
END
$again$;

COMMIT;
