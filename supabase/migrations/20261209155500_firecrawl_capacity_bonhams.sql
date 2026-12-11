-- Bonhams' Firecrawl allocation is 0 (the weekly ranking gives it nothing), so extract-bonhams lot pages were
-- denied every scrape. Account-capacity mode (one metered scrape permitted per call, Firecrawl itself enforces the
-- account's credits) is generalised from the hardcoded collecting-cars / cars_and_bids list to any source whose
-- firecrawl_params row account_capacity_<source> = 1, and turned on for bonhams.
-- The Collecting Cars history crawl (extract-collecting-cars, ~200 credits/day, 82 scored lots for 4,541 credits
-- in 30 days) is switched off: CC results now arrive free through collecting-cars-results (jobs 887/888), and the
-- account had 442 credits left on 2026-12-09, which Bonhams and Cars & Bids need.
-- Revert: UPDATE firecrawl_params SET value = 1 WHERE key = 'account_capacity_collecting-cars';
--         DELETE FROM firecrawl_params WHERE key = 'account_capacity_bonhams';  (param row only)
--         and restore the IN-list body from docs/cron-untangle-2026-12-09/firecrawl_allowance.before.sql.
DO $$
DECLARE d text := pg_get_functiondef('public.firecrawl_allowance(text)'::regprocedure);
BEGIN
  IF position('IN (''collecting-cars'', ''cars_and_bids'')' IN d) > 0 THEN
    d := replace(d, 'p_source IN (''collecting-cars'', ''cars_and_bids'')', 'p_source IS NOT NULL');
  ELSIF position('p_source = ''collecting-cars''' IN d) > 0 THEN
    d := replace(d, 'p_source = ''collecting-cars''
     AND public.firecrawl_param(''account_capacity_collecting-cars'', 0) = 1',
                    'p_source IS NOT NULL
     AND public.firecrawl_param(''account_capacity_'' || p_source, 0) = 1');
  END IF;
  EXECUTE d;
END $$;
INSERT INTO public.firecrawl_params (key, value, note) VALUES ('account_capacity_bonhams', 1,
  'owner rule 2026-12-09: data first, spend approved; one metered scrape per call, Firecrawl enforces account credits')
  ON CONFLICT (key) DO UPDATE SET value = 1;
UPDATE public.firecrawl_params SET value = 0 WHERE key = 'account_capacity_collecting-cars';
