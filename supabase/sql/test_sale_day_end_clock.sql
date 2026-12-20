-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_sale_day_end_clock -f this-file.sql
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic rows in an empty throwaway database; the included contract refuses any other.
-- Contract for 20261220212000_sale_day_end_clock.sql, on top of the source page reader's window contract:
--   * a lot whose house gave only a day reads as that day, in the house's zone, summer and winter; Mecum at either of
--     its two clocks (20261220221500);
--   * the same house at any other clock, and any other house at that clock, keep the stored time;
--   * both of the reader's lists say the same, signed out, and only record_date changes.
\ir test_market_source_landing_window.sql

INSERT INTO public.observation_sources (slug, display_name, category, created_at) VALUES
  ('rm-sothebys', 'RM Sotheby''s', 'auction', '2025-01-01'), ('mecum', 'Mecum', 'auction', '2025-01-01'),
  ('broad_arrow', 'Broad Arrow', 'auction', '2025-01-01'), ('bat', 'Bring a Trailer', 'auction', '2025-01-01')
ON CONFLICT DO NOTHING;
INSERT INTO public.market_source_days (day, source_slug, display_name, landed_lots, landed_at)
SELECT current_date, s, s, 1, now() FROM unnest(ARRAY['rm-sothebys', 'mecum', 'broad_arrow', 'bat']) s ON CONFLICT DO NOTHING;
INSERT INTO public.vehicle_events (source_platform, created_at, event_type, event_status, source_listing_id, ended_at, metadata) VALUES
  ('rm-sothebys', now() - interval '1 minute', 'auction', 'pending', 'rm-day', '2027-01-29 12:00Z', '{}'),
  ('rm-sothebys', now() - interval '1 minute', 'auction', 'pending', 'rm-hour', '2027-01-29 15:30Z', '{}'),
  ('mecum', now() - interval '1 minute', 'auction', 'upcoming', 'mecum-winter', '2027-01-08 06:00Z', '{}'),
  ('mecum', now() - interval '1 minute', 'auction', 'upcoming', 'mecum-summer', '2027-05-15 05:00Z', '{}'),
  ('mecum', now() - interval '1 minute', 'auction', 'upcoming', 'mecum-winter-five', '2027-01-06 05:00Z', '{}'),
  ('mecum', now() - interval '1 minute', 'auction', 'upcoming', 'mecum-hour', '2027-01-08 03:30Z', '{}'),
  ('broad_arrow', now() - interval '1 minute', 'auction', 'upcoming', 'ba-day', '2027-03-05 00:00Z', '{}'),
  ('bat', now() - interval '1 minute', 'auction', 'active', 'bat-noon', '2027-01-29 12:00Z', '{}');

CREATE FUNCTION pg_temp.lots() RETURNS TABLE(list text, lot text, record_date text, rest jsonb) LANGUAGE sql AS $$
  SELECT s, r ->> 'lot', r ->> 'record_date', r - 'record_date'
  FROM unnest(ARRAY[NULL, 'rm-sothebys', 'mecum', 'broad_arrow', 'bat']) s, jsonb_array_elements(public.market_source_landing_read(s) -> 'recent') r $$;
GRANT USAGE ON SCHEMA public TO anon;
CREATE TEMP TABLE was AS SELECT * FROM pg_temp.lots();
\ir ../migrations/20261220212000_sale_day_end_clock.sql
\ir ../migrations/20261220212000_sale_day_end_clock.sql
\ir ../migrations/20261220221500_sale_day_end_clock_mecum_clocks.sql
\ir ../migrations/20261220221500_sale_day_end_clock_mecum_clocks.sql

SET ROLE anon;
DO $$
DECLARE r record; n int := 0;
BEGIN
  FOR r IN SELECT w.lot, w.want, s.src FROM (VALUES
      ('rm-day', 'rm-sothebys', '2027-01-29'), ('rm-hour', 'rm-sothebys', timestamptz '2027-01-29 15:30Z'::text),
      ('mecum-winter', 'mecum', '2027-01-08'), ('mecum-summer', 'mecum', '2027-05-15'), ('mecum-winter-five', 'mecum', '2027-01-06'), ('mecum-hour', 'mecum', timestamptz '2027-01-08 03:30Z'::text),
      ('ba-day', 'broad_arrow', '2027-03-05'), ('bat-noon', 'bat', timestamptz '2027-01-29 12:00Z'::text)) w(lot, src, want),
      LATERAL (VALUES (NULL::text), (w.src)) s(src) LOOP
    IF (SELECT array_agg(x ->> 'record_date') FROM jsonb_array_elements(public.market_source_landing_read(r.src) -> 'recent') x WHERE x ->> 'lot' = r.lot)
        IS DISTINCT FROM ARRAY[r.want] THEN
      RAISE EXCEPTION '% in list %: wanted %, got %', r.lot, coalesce(r.src, 'all'), r.want,
        (SELECT array_agg(x ->> 'record_date') FROM jsonb_array_elements(public.market_source_landing_read(r.src) -> 'recent') x WHERE x ->> 'lot' = r.lot);
    END IF;
    n := n + 1;
  END LOOP;
  IF n <> 16 THEN RAISE EXCEPTION 'checked % of 16', n; END IF;
  IF (SELECT count(*) FROM public.sale_day_end_clock) <> 4 THEN RAISE EXCEPTION 'a visitor does not read the four rules'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF EXISTS ((SELECT list, lot, rest FROM was EXCEPT ALL SELECT list, lot, rest FROM pg_temp.lots())
             UNION ALL (SELECT list, lot, rest FROM pg_temp.lots() EXCEPT ALL SELECT list, lot, rest FROM was)) THEN
    RAISE EXCEPTION 'something other than record_date changed';
  END IF;
  IF has_table_privilege('anon', 'public.sale_day_end_clock', 'INSERT, UPDATE, DELETE') OR has_function_privilege('anon', 'public.event_end_text(text,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'a visitor can write the rules or call the helper';
  END IF;
END $$;
\echo 'ok: sale day end clock'
