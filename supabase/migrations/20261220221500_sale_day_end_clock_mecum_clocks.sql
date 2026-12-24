-- Mecum stores a sale day at 05:00 or at 06:00 UTC in every season, not at midnight Chicago time.
--
-- Cause (2026-12-20, after 20261220212000): signed out, /auctions still counted down on 339 Mecum cards. In January,
-- midnight in Chicago is 06:00 UTC, so the 05:00 UTC lots (midnight with the summer offset) were read as real times.
-- Upcoming Mecum lots, by UTC clock: 05:00 and 06:00 only, in winter months as well as summer ones.
--
-- Change: a house may name more than one clock (key: source_platform, day_clock). Mecum's rule becomes two rows in UTC,
-- 05:00 and 06:00, and the day is the UTC date. event_end_text is unchanged: it already matches a house's clock rows.
--
-- Tables: sale_day_end_clock (key and Mecum rows). No other table is read or written.
SET statement_timeout = '60s';
SET lock_timeout = '10s';

DO $key$
BEGIN
  IF (SELECT array_agg(a.attname ORDER BY a.attname) FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
       WHERE i.indrelid = 'public.sale_day_end_clock'::regclass AND i.indisprimary) = ARRAY['source_platform']::name[] THEN
    ALTER TABLE public.sale_day_end_clock DROP CONSTRAINT sale_day_end_clock_pkey;
    ALTER TABLE public.sale_day_end_clock ADD PRIMARY KEY (source_platform, day_clock);
  END IF;
END
$key$;

DELETE FROM public.sale_day_end_clock WHERE source_platform = 'mecum' AND time_zone <> 'UTC';
INSERT INTO public.sale_day_end_clock (source_platform, time_zone, day_clock, evidence) VALUES
  ('mecum', 'UTC', '05:00', '2026-12-20: upcoming Mecum lots end at 05:00 or 06:00 UTC only, in winter and summer months alike'),
  ('mecum', 'UTC', '06:00', '2026-12-20: upcoming Mecum lots end at 05:00 or 06:00 UTC only, in winter and summer months alike')
ON CONFLICT (source_platform, day_clock) DO NOTHING;
COMMENT ON TABLE public.sale_day_end_clock IS 'Houses whose vehicle_events.ended_at holds a sale day, not a closing time: at any of a house''s clocks in its zone, only the day is known.';
