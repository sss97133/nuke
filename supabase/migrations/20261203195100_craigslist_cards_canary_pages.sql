-- Craigslist search cards (20261203194100): walk 12 stored pages a run, keep landings at the canary's 3.
-- Measured 2026-12-03 19:30-19:50Z: of 1,229 stored Craigslist search pages in the 6-hour window, 762 are under 20 KB
-- (no or few cards), so a run reading one page reached no card to land in its first three open runs (lag held at 360
-- minutes). Pages are read from the stored snapshots (about 300 KB each at most); landings stay at 3 a run until the
-- first landed cards are read against their pages.
-- Tables touched: platform_config (one row, craigslist_cards).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.platform_config
SET config_value = config_value || '{"max_pages": 12}'::jsonb, updated_at = now()
WHERE config_key = 'craigslist_cards';
