-- A sale day is not a closing time: the source page's reader sends the day when a house gave only a day.
--
-- Cause (2026-12-20): some auction houses publish a lot's sale day and no hour. Their writers store that day in
-- vehicle_events.ended_at at a fixed clock: RM Sotheby's 12:00 UTC (259 upcoming lots, 6 distinct ends), Mecum midnight
-- Central (3,735 lots, 35 ends), Broad Arrow 00:00 UTC (31 lots, 3 ends). /sources/<house> counted down to that minute,
-- to the second, the same for every lot of a sale.
--
-- Change: one rule row per house names the clock that means "day only". event_end_text gives the day for those and the
-- stored time for everything else; market_source_landing_read uses it in its two places. No stored time is changed.
--
-- Tables: creates and fills sale_day_end_clock. Reads vehicle_events through the reader, writes none of it.
-- Rollback: replace public.event_end_text(x.source_platform, x.ended_at) by x.ended_at::text in the reader, then drop both.
SET statement_timeout = '60s';
SET lock_timeout = '10s';

CREATE TABLE IF NOT EXISTS public.sale_day_end_clock (
  source_platform text PRIMARY KEY,
  time_zone text NOT NULL,
  day_clock time NOT NULL,
  evidence text NOT NULL,
  set_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.sale_day_end_clock IS 'Houses whose vehicle_events.ended_at holds a sale day, not a closing time: at this clock in this zone, only the day is known.';
COMMENT ON COLUMN public.sale_day_end_clock.source_platform IS 'vehicle_events.source_platform the rule applies to.';
COMMENT ON COLUMN public.sale_day_end_clock.time_zone IS 'Zone in which the stored time is the day''s fixed clock.';
COMMENT ON COLUMN public.sale_day_end_clock.day_clock IS 'The fixed clock the writer stores for a day with no hour.';
COMMENT ON COLUMN public.sale_day_end_clock.evidence IS 'What was counted to set the rule.';
COMMENT ON COLUMN public.sale_day_end_clock.set_at IS 'When the rule was written.';
ALTER TABLE public.sale_day_end_clock ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.sale_day_end_clock FROM PUBLIC, anon, authenticated;
-- /auctions reads vehicle_events itself, so it reads the rule too; the rows hold nothing private.
GRANT SELECT ON public.sale_day_end_clock TO anon, authenticated, service_role;
DROP POLICY IF EXISTS sale_day_end_clock_read ON public.sale_day_end_clock;
CREATE POLICY sale_day_end_clock_read ON public.sale_day_end_clock FOR SELECT TO anon, authenticated USING (true);

INSERT INTO public.sale_day_end_clock (source_platform, time_zone, day_clock, evidence) VALUES
  ('rm-sothebys', 'UTC', '12:00', '2026-12-20: 259 upcoming lots, 6 distinct ends, all 12:00 UTC'),
  ('mecum', 'America/Chicago', '00:00', '2026-12-20: 3,735 upcoming lots, 35 distinct ends, all 05:00 or 06:00 UTC'),
  ('broad_arrow', 'UTC', '00:00', '2026-12-20: 31 upcoming lots, 3 distinct ends, all 00:00 UTC')
ON CONFLICT (source_platform) DO NOTHING;

CREATE OR REPLACE FUNCTION public.event_end_text(p_platform text, p_ended_at timestamptz)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT coalesce(
    (SELECT (p_ended_at AT TIME ZONE c.time_zone)::date::text FROM public.sale_day_end_clock c
      WHERE c.source_platform = p_platform AND (p_ended_at AT TIME ZONE c.time_zone)::time = c.day_clock),
    p_ended_at::text)
$function$;
COMMENT ON FUNCTION public.event_end_text(text, timestamptz) IS 'The end of an event as text: the day alone when its house gave only a day (sale_day_end_clock), else the stored time.';
REVOKE ALL ON FUNCTION public.event_end_text(text, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.event_end_text(text, timestamptz) TO service_role;

DO $patch$
DECLARE
  d text := pg_get_functiondef('public.market_source_landing_read(text,timestamp with time zone)'::regprocedure);
  a text;
BEGIN
  IF position('public.event_end_text(' IN d) > 0 THEN
    RETURN;  -- already patched
  END IF;
  FOREACH a IN ARRAY ARRAY['e', 'm'] LOOP
    IF (length(d) - length(replace(d, ' ' || a || '.ended_at::text,', ''))) <> length(' ' || a || '.ended_at::text,') THEN
      RAISE EXCEPTION 'market_source_landing_read: expected one %.ended_at::text', a;
    END IF;
    d := replace(d, ' ' || a || '.ended_at::text,', format(' public.event_end_text(%1$s.source_platform, %1$s.ended_at),', a));
  END LOOP;
  EXECUTE d;
END
$patch$;
