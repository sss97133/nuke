-- Cars & Bids: Firecrawl account capacity, as Collecting Cars has (2026-11-10).
-- Owner direction 2026-12-09: get the C&B sales since 2026-10-19 first, then optimise; the scored allocation had cars_and_bids at 0
-- credits, so discover_targets and batch_from_targets were refused with firecrawl_allowance_exhausted.
-- Account-capacity mode returns permission for one metered scrape, not a credit balance: every request is still logged in
-- firecrawl_spend_log and the callers' own min_balance floor (job 571 body) stops the run before the account is empty.
-- Revert: update firecrawl_params set value = 0 where key = 'account_capacity_cars_and_bids';  (or delete the row).
insert into public.firecrawl_params (key, value, note)
values ('account_capacity_cars_and_bids', 1,
        'Approved Cars & Bids intake (owner 2026-12-09) uses provider account capacity, not the scored source allocation. 1 permits one metered scrape per check; it is not a remaining-credit balance. The job body min_balance floor still applies.')
on conflict (key) do nothing;

create or replace function public.firecrawl_allowance(p_source text)
 returns numeric
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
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
