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
  -- Account-capacity mode returns permission for one scrape, NOT a credit balance.
  -- Each actual request remains metered; Firecrawl enforces its available credits.
  IF p_source = 'collecting-cars'
     AND public.firecrawl_param('account_capacity_collecting-cars', 0) = 1 THEN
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
END $function$
