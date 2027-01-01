-- The Sources board counts duPont REGISTRY Live's lots under duPont REGISTRY Live.
--
-- record_market_source_day() folds source slugs without their punctuation, so 'dupont-registry' (the dealer-ads site, no observation on
-- 2027-01-01) and 'dupontregistry' (the auctions, 36 lots) are one name to it, and the older row won. The lots then stood on a source
-- without a species, and the deploy's source_species_gaps() check failed (#6177's run). market_slug is the column for a registration
-- that is not a market of its own, as for classic-driver and erclassics. When dealer ads of dupont-registry are read, the board has to
-- tell the two names apart first.
-- Rows: one in observation_sources, one derived row of today's board. Safe to replay.
-- Undo: supabase/rollbacks/20270101144719_dupont_registry_is_one_market_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.observation_sources SET market_slug = 'dupontregistry', updated_at = now()
 WHERE slug = 'dupont-registry' AND market_slug IS DISTINCT FROM 'dupontregistry'
   AND EXISTS (SELECT FROM public.observation_sources o WHERE o.slug = 'dupontregistry' AND o.species IS NOT NULL);

-- The next daily run writes the right name; the day already written would keep the old one until then.
UPDATE public.market_source_days d SET source_slug = o.slug, display_name = o.display_name, category = o.category::text
  FROM public.observation_sources o
 WHERE o.slug = 'dupontregistry' AND d.source_slug = 'dupont-registry'
   AND NOT EXISTS (SELECT FROM public.market_source_days x WHERE x.day = d.day AND x.source_slug = 'dupontregistry');

DO $$ BEGIN
  IF EXISTS (SELECT FROM public.source_species_gaps() g WHERE g.slug = 'dupont-registry') THEN
    RAISE EXCEPTION 'dupont-registry still holds lots on the board without a species';
  END IF;
END $$;
