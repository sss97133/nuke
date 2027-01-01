-- Lets dupont-registry stand as a market of its own again. The board row is rewritten by the next daily run.
SET lock_timeout = '5s';
UPDATE public.observation_sources SET market_slug = NULL, updated_at = now() WHERE slug = 'dupont-registry' AND market_slug = 'dupontregistry';
