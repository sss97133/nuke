-- Cars & Bids: the home page read takes every model year, every 4 hours, and stops when Firecrawl is refused.
--
-- Rows: listing_feeds 2b0fa29b ("C&B - Live Auctions"), read by poll-listing-feeds (job poll-listing-feeds), which hands
--   each new lot to ingest -> extract-cars-and-bids-core.
-- Measured 2026-12-31: the feed queues model years 1964-1991 only (slug_year_min / slug_year_max, 2026-10-15). The other
--   years came from the daily alert mail, which stopped on 2026-12-23 11:01Z. Lots held that closed 28 December: 57;
--   29 December: 2; 30 December: 3, all model year 1991 or older. The feed itself saw 33, 28, 27, 24 and 21 further new lots
--   on 23, 24, 25, 29 and 30 December and left them for the targets job, which reads a lot 8 days after it was found.
-- Interval: one run reads lots one after another inside 110 s; a C&B lot takes 10 to 20 s, so a read lands 5 to 10. C&B
--   lists 24 to 39 lots on a weekday: 6 reads a day cover them, 2 do not. A read with nothing new costs one credit.
-- Collecting Cars lost its year slice the same way on 2026-11-09 (20261109231057).
--
-- Spending: every scrape asks firecrawl_allowance('cars_and_bids') first (firecrawl.ts, meterAllowance). In
--   account-capacity mode that answer was always 1. It is now 0 once the last logged balance is at or under
--   account_floor_cars_and_bids (100, the min_balance the close-read and targets jobs already send), and the feed defers.
-- Undo: set slug_year_min 1964, slug_year_max 1991 and poll_interval_minutes 1440 on the feed; delete the floor row;
--   put back the body of firecrawl_allowance from 20261209165700_cnb_account_capacity.sql (without the floor, a missing row
--   still means 100).

BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';

INSERT INTO public.firecrawl_params (key, value, note)
VALUES ('account_floor_cars_and_bids', 100,
        'firecrawl_allowance(cars_and_bids) is 0 while the newest firecrawl_balance_log row holds this many credits or fewer. Same floor as the min_balance of cab-close-read and cars-and-bids-targets-landing. Set 2026-12-31.')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.firecrawl_allowance(p_source text)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_day int := firecrawl_param('period_start_day', 4)::int;
  v_start date;
  v_end date;
  v_alloc numeric;
  v_spent_before numeric;
  v_spent_today numeric;
  v_days_left int;
BEGIN
  IF EXISTS (SELECT 1 FROM public.firecrawl_source_params WHERE source = p_source AND paused IS NOT NULL) THEN RETURN 0; END IF;
  IF p_source = 'cars_and_bids'
     AND (SELECT b.remaining_credits FROM public.firecrawl_balance_log b ORDER BY b.read_at DESC LIMIT 1)
         <= public.firecrawl_param('account_floor_cars_and_bids', 100) THEN
    RETURN 0;
  END IF;
  -- Account-capacity mode returns permission for one scrape, NOT a credit balance.
  -- Each actual request remains metered; Firecrawl enforces its available credits.
  IF p_source IN ('collecting-cars', 'cars_and_bids')
     AND public.firecrawl_param('account_capacity_' || p_source, 0) = 1 THEN
    RETURN 1;
  END IF;
  v_start := CASE WHEN extract(day FROM current_date) >= v_day
                  THEN make_date(extract(year FROM current_date)::int, extract(month FROM current_date)::int, v_day)
                  ELSE (make_date(extract(year FROM current_date)::int, extract(month FROM current_date)::int, v_day) - interval '1 month')::date END;
  v_end := (v_start + interval '1 month')::date;
  IF p_source='receipt-products' THEN
    SELECT coalesce(sum(credits),0) INTO v_spent_today FROM public.firecrawl_spend_log
    WHERE spent_at>=v_start AND spent_at<v_end AND NOT historical;
    RETURN greatest(0,floor(public.firecrawl_param('monthly_credits',0)
      *(1-public.firecrawl_param('reserve_fraction',0.15))-v_spent_today));
  END IF;
  SELECT a.monthly_credits INTO v_alloc
    FROM public.firecrawl_target_allocation a
   WHERE a.source = p_source AND a.vehicle_group = '*'
     AND a.computed_at = (SELECT max(computed_at) FROM public.firecrawl_target_allocation)
   LIMIT 1;
  IF v_alloc IS NULL OR v_alloc <= 0 THEN RETURN 0; END IF;
  SELECT coalesce(sum(credits) FILTER (WHERE spent_at < current_date), 0), coalesce(sum(credits) FILTER (WHERE spent_at >= current_date), 0)
    INTO v_spent_before, v_spent_today FROM public.firecrawl_spend_log WHERE source = p_source AND spent_at >= v_start AND NOT historical;
  v_days_left := greatest(1, v_end - current_date);
  RETURN greatest(0, least(v_alloc - v_spent_before - v_spent_today, ceil((v_alloc - v_spent_before) / v_days_left) - v_spent_today));
END $function$;

DO $$
DECLARE changed integer;
BEGIN
  UPDATE public.listing_feeds
  SET search_criteria = search_criteria - 'slug_year_min' - 'slug_year_max',
      poll_interval_minutes = 240,
      updated_at = now()
  WHERE id = '2b0fa29b-30ed-42ce-8677-0a9eebe6d13b'
    AND source_slug = 'carsandbids'
    AND feed_url = 'https://carsandbids.com/'
    AND enabled
    AND poll_interval_minutes = 1440
    AND search_criteria->>'slug_year_min' = '1964'
    AND search_criteria->>'slug_year_max' = '1991';
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed <> 1 THEN
    RAISE EXCEPTION 'Cars & Bids feed changed; read its row before widening it';
  END IF;
END $$;
COMMIT;
