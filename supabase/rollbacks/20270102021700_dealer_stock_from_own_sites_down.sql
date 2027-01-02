-- Undo 20270102021700_dealer_stock_from_own_sites.sql. Listings keep the dealer they were tied to unless the UPDATE below is run first.
-- UPDATE public.vehicle_events e SET source_organization_id = NULL FROM public.dealer_sites s
--   WHERE s.organization_id = e.source_organization_id AND public.dealer_site_host(e.source_url) = s.host AND e.source_platform <> 'tactical-fleet';
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'dealer-stock-link';
DROP VIEW IF EXISTS public.dealer_stock;
COMMIT;
-- each busy table in a transaction of its own: dropping a trigger stops every read of the table until the commit
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
DROP TRIGGER IF EXISTS trg_vehicle_events_dealer_stock_retire ON public.vehicle_events;
DROP TRIGGER IF EXISTS trg_vehicle_events_dealer_stock ON public.vehicle_events;
DROP TRIGGER IF EXISTS trg_vehicle_events_name_site_dealer ON public.vehicle_events;
COMMIT;
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
DROP TRIGGER IF EXISTS dealer_sites_from_organization ON public.organizations;
COMMIT;
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.vehicle_events_dealer_stock(), public.vehicle_events_dealer_stock_retire(), public.vehicle_events_name_site_dealer(), public.dealer_sites_from_organization(),
  public.dealer_stock_link_tick(integer), public.dealer_sites_from_sources(), public.dealer_stock_close(text,text[],timestamptz),
  public.dealer_stock_seen(uuid,text,timestamptz,text,numeric,uuid,timestamptz,timestamptz), public.dealer_stock_event_status(text,timestamptz,timestamptz), public.dealer_stock_event_seen_at(jsonb,timestamptz,timestamptz,timestamptz);
DROP TABLE IF EXISTS public.dealer_sites;
-- Dealer records this change created hold no data of their own; remove them by hand if wanted: SELECT id FROM public.organizations WHERE source = 'dealer_sites_from_sources';
DROP FUNCTION IF EXISTS public.dealer_sites_refuse_marketplace(), public.dealer_listing_key(text), public.dealer_site_host(text);
-- Rows this change added to dealer_inventory_seen stay, as do its new columns; 'gone' becomes 'sold' so the old check holds.
-- The 1,389 rows of early 2026 keep status unknown and their addresses without www (the deploy's backup of the table has them as they were).
UPDATE public.dealer_inventory_seen SET last_seen_status = 'sold' WHERE last_seen_status = 'gone';
ALTER TABLE public.dealer_inventory_seen DROP CONSTRAINT IF EXISTS dealer_inventory_seen_last_seen_status_check;
ALTER TABLE public.dealer_inventory_seen ADD CONSTRAINT dealer_inventory_seen_last_seen_status_check CHECK (last_seen_status IN ('in_stock', 'sold', 'unknown'));
DROP POLICY IF EXISTS "Public can view dealer inventory seen" ON public.dealer_inventory_seen;
CREATE POLICY "Public can view dealer inventory seen" ON public.dealer_inventory_seen FOR SELECT USING (true);
GRANT SELECT ON public.dealer_inventory_seen TO anon, authenticated;
COMMIT;
