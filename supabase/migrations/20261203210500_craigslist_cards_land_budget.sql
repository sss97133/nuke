-- Craigslist search cards: raise landings from the canary's 3 to 30 a run, stamps to 200, concurrency to 4.
-- Read 2026-12-03 19:30-21:05Z (net._http_response receipts of poll-listing-feeds {"action":"cards"}): 19 runs, 10 gated by
-- the IO ceiling (3 waiters), 9 open; open runs took 226-393 ms with no landing and 2,246 ms for the run that landed 2
-- cards (1,394 ms landing, concurrency 2). Both landings carried their episode, place row (listing_point in the fold)
-- and a 72-hour sighting clock; one minted a model as its make ("Fj40"), which the canonical-make gate in this same
-- change refuses. The IO ceiling stays at 3.
-- Tables touched: platform_config (one row, craigslist_cards).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.platform_config
SET config_value = config_value || '{"max_land": 30, "max_stamps": 200, "concurrency": 4}'::jsonb, updated_at = now()
WHERE config_key = 'craigslist_cards';
