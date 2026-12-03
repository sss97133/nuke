-- Pause the Craigslist search-card lander (20261203194100) until its duplicate guards ship.
-- Read 2026-12-03 22:10Z: 168 card vehicles minted, 168 distinct (title, price) keys among them. But a card carries one
-- photo, and ingest's re-post match (repostMatch.ts) needs 5 shared photos, so the same car cross-posted on several
-- Craigslist sites, or already held from another site, is not caught before minting. The adoption path for the detail
-- ingest (Tier 2b on the share URL) has no contract test yet. Off until both are tested; the landed rows stay as
-- landed and leave the board on their 72-hour sighting clock.
-- Tables touched: platform_config (one row, craigslist_cards).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.platform_config
SET config_value = config_value || '{"enabled": false}'::jsonb, updated_at = now()
WHERE config_key = 'craigslist_cards';
