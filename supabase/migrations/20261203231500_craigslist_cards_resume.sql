-- Resume the Craigslist search-card lander (paused by 20261203221500) now that its guards are deployed (#4441):
-- cross-posts by (state, price, year, make, model word) land as unresolved listing observations with no vehicle, the
-- model stops at the canonical_models / oem_trim_levels catalog, vehicles say model_source 'title_only_card', pages are
-- read newest first, and the card-then-detail adoption on one share URL is under test. The run keeps its measured
-- budget: 12 pages, 30 landings and 200 stamps a run, IO ceiling 3 (20261203210500).
-- Tables touched: platform_config (one row, craigslist_cards).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.platform_config
SET config_value = config_value || '{"enabled": true}'::jsonb, updated_at = now()
WHERE config_key = 'craigslist_cards';
