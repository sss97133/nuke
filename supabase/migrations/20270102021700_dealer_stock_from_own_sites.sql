-- A dealer's stock, read from the dealer's own website.
--
-- Why: NUKE holds listings read from dealers' own sites (about 5,000 rows, 49 platform spellings), but 0 of them name the dealer
--   (vehicle_events.source_organization_id is null on all but one dealer's), so nothing says what a dealer has for sale, for how
--   long, at what price, or what left. Measured 2027-01-02.
-- What: dealer_sites says which organization a website host belongs to. Every listing landed from such a host is tied to that
--   dealer as it lands, and updates one row per car in dealer_inventory_seen (existing table, unused since early 2026).
--   dealer_stock_close() is what a site reader calls after it has read a dealer's whole stock: cars no longer there are gone.
--   dealer_stock is one row per dealer: cars in stock, asking prices, days listed, what left in the last 30 days.
-- Marketplaces stay out by construction: a host listed in platform_url_host (eBay, Craigslist, Facebook, the auction houses) can
--   never be a dealer site (trigger + test). Nothing here reads a marketplace seller name or any eBay field: eBay's API licence
--   (section 8.1(d)(2), 8.2(a), read 2027-01-02) needs eBay's written permission for seller records made from its data.
-- Undo: supabase/rollbacks/20270102021700_dealer_stock_from_own_sites_down.sql
-- Locks: first deployed 2027-01-02 01:10 UTC as one transaction and refused whole by a deadlock (run 53227148830): it held organizations and
--   waited for vehicles, which the new foreign key needs, while a writer held vehicles and waited for organizations. Now each busy table is
--   locked in a transaction of its own, and triggers are made with CREATE OR REPLACE, so none has to be dropped. Every part can be run again.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.dealer_site_host(p_url text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = '' AS $$
  SELECT nullif(regexp_replace(lower(substring(btrim(p_url) from '^(?:[A-Za-z][A-Za-z0-9+.-]*://)?(?:[^/?#@]*@)?([^/:?#\s]+\.[^/:?#\s]+)')), '^www\.', ''), '')
$$;
COMMENT ON FUNCTION public.dealer_site_host(text) IS 'The website host of an address, lower case, without www. Null when there is none.';

CREATE OR REPLACE FUNCTION public.dealer_listing_key(p_url text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = '' AS $$
  SELECT nullif(rtrim(coalesce('https://' || regexp_replace(lower(m[1]), '^www\.', '') || m[2], u), '/'), '')
    FROM (SELECT regexp_replace(btrim(p_url), '#.*$', '') AS u) x, LATERAL (SELECT regexp_match(x.u, '^[Hh][Tt][Tt][Pp][Ss]?://([^/?]+)(.*)$') AS m) y
$$;
COMMENT ON FUNCTION public.dealer_listing_key(text) IS 'A dealer page address as dealer_inventory_seen keys it: https, no www, host in lower case, no fragment, no closing slash, so one car page is one row. The address as read is in last_seen_source_url.';

CREATE TABLE IF NOT EXISTS public.dealer_sites (
  host            text PRIMARY KEY CHECK (host = public.dealer_site_host(host)),
  organization_id uuid REFERENCES public.organizations(id) ON DELETE CASCADE,
  excluded_reason text,
  last_full_read_at timestamptz,
  linked_at       timestamptz,
  added_at        timestamptz NOT NULL DEFAULT now(),
  CHECK ((organization_id IS NULL) <> (excluded_reason IS NULL))
);
COMMENT ON TABLE public.dealer_sites IS 'Which dealer a website belongs to: one row per host (grain: host). Filled from organizations.website for dealers. A host with excluded_reason is not a dealer''s own stock page. A marketplace host (platform_url_host) is refused.';
COMMENT ON COLUMN public.dealer_sites.host IS 'Website host, lower case, without www.';
COMMENT ON COLUMN public.dealer_sites.organization_id IS 'The dealer. Where several organization rows share a website, the one with the most linked vehicles.';
COMMENT ON COLUMN public.dealer_sites.excluded_reason IS 'Why this host is not a dealer''s own stock page; null for a dealer.';
COMMENT ON COLUMN public.dealer_sites.last_full_read_at IS 'Last time a reader said it had read the dealer''s whole stock (dealer_stock_close).';
COMMENT ON COLUMN public.dealer_sites.linked_at IS 'When listings already held from this host were recorded in the dealer''s stock (dealer_stock_link_tick); null until done.';
COMMENT ON COLUMN public.dealer_sites.added_at IS 'Row creation.';
CREATE INDEX IF NOT EXISTS dealer_sites_organization_idx ON public.dealer_sites (organization_id);
ALTER TABLE public.dealer_sites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.dealer_sites FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.dealer_sites TO service_role;

CREATE OR REPLACE FUNCTION public.dealer_sites_refuse_marketplace() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.organization_id IS NOT NULL AND EXISTS (
       SELECT 1 FROM platform_url_host m WHERE NEW.host = m.host OR NEW.host LIKE '%.' || m.host) THEN
    RAISE EXCEPTION 'dealer_sites: % is a marketplace or auction host, not a dealer''s own site', NEW.host USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER dealer_sites_refuse_marketplace BEFORE INSERT OR UPDATE ON public.dealer_sites
  FOR EACH ROW EXECUTE FUNCTION public.dealer_sites_refuse_marketplace();

-- Hosts that sit on a dealer-typed organization today but are an index, a registry, a club or an auction house.
INSERT INTO public.dealer_sites (host, excluded_reason) VALUES
  ('classic.com', 'listing index, not a dealer'), ('vehiclehistory.gov', 'government title registry'),
  ('classiccarclub.org', 'club'), ('broadarrowprivatesales.com', 'auction house'), ('speeddigital.com', 'website provider')
ON CONFLICT (host) DO NOTHING;

INSERT INTO public.dealer_sites (host, organization_id)
SELECT DISTINCT ON (o.host) o.host, o.id
  FROM (SELECT g.id, g.created_at, g.is_public, public.dealer_site_host(g.website) AS host,
               (SELECT count(*) FROM public.organization_vehicles ov WHERE ov.organization_id = g.id) AS cars
          FROM public.organizations g
         WHERE g.website IS NOT NULL
           AND (g.business_type = 'dealer' OR g.entity_type IN ('dealer', 'dealer_group', 'franchise_dealer', 'consignment_dealer'))) o
 WHERE o.host IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.platform_url_host m WHERE o.host = m.host OR o.host LIKE '%.' || m.host)
 ORDER BY o.host, o.cars DESC, o.is_public DESC NULLS LAST, o.created_at, o.id
ON CONFLICT (host) DO NOTHING;

-- A dealer added or given a website later gets its site row by itself. Never blocks the organization write.
CREATE OR REPLACE FUNCTION public.dealer_sites_from_organization() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_host text := dealer_site_host(NEW.website);
BEGIN
  IF v_host IS NOT NULL AND NOT EXISTS (SELECT 1 FROM platform_url_host m WHERE v_host = m.host OR v_host LIKE '%.' || m.host) THEN
    INSERT INTO dealer_sites (host, organization_id) VALUES (v_host, NEW.id) ON CONFLICT (host) DO NOTHING;
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'dealer_sites_from_organization %: %', NEW.id, SQLERRM;
  RETURN NULL;
END $$;

-- Sites NUKE already reads as a dealer's (observation_sources, species dealer), now and each time a reader is added: the organization the
-- source names, else the one that has that website, whatever its type; where there is none, the dealer gets a record, not public until
-- someone looks at it. With nothing missing it reads two small tables.
CREATE OR REPLACE FUNCTION public.dealer_sites_from_sources() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_missing text[]; v_n integer;
BEGIN
  SELECT array_agg(DISTINCT x.host) INTO v_missing
    FROM (SELECT dealer_site_host(base_url) AS host FROM observation_sources WHERE species = 'dealer' AND base_url IS NOT NULL) x
   WHERE x.host IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dealer_sites s WHERE s.host = x.host)
     AND NOT EXISTS (SELECT 1 FROM platform_url_host m WHERE x.host = m.host OR x.host LIKE '%.' || m.host);
  IF v_missing IS NULL THEN RETURN 0; END IF;
  INSERT INTO dealer_sites (host, organization_id)
  SELECT DISTINCT ON (dealer_site_host(o.base_url)) dealer_site_host(o.base_url), g.id
    FROM observation_sources o JOIN organizations g ON g.id = o.business_id
   WHERE o.species = 'dealer' AND dealer_site_host(o.base_url) = ANY (v_missing)
   ORDER BY dealer_site_host(o.base_url), o.slug
  ON CONFLICT (host) DO NOTHING;
  INSERT INTO dealer_sites (host, organization_id)
  SELECT DISTINCT ON (o.host) o.host, o.id
    FROM (SELECT g.id, g.created_at, g.is_public, dealer_site_host(g.website) AS host,
                 (SELECT count(*) FROM organization_vehicles ov WHERE ov.organization_id = g.id) AS cars
            FROM organizations g WHERE g.website IS NOT NULL AND dealer_site_host(g.website) = ANY (v_missing)) o
   ORDER BY o.host, o.cars DESC, o.is_public DESC NULLS LAST, o.created_at, o.id
  ON CONFLICT (host) DO NOTHING;
  WITH made AS (
    INSERT INTO organizations (business_name, business_type, entity_type, website, source, is_public)
    SELECT DISTINCT ON (dealer_site_host(o.base_url)) o.display_name, 'dealer', 'dealer', 'https://' || lower(substring(o.base_url from '^https?://([^/]+)')),
           'dealer_sites_from_sources', false
      FROM observation_sources o
     WHERE o.species = 'dealer' AND dealer_site_host(o.base_url) = ANY (v_missing)
       AND NOT EXISTS (SELECT 1 FROM dealer_sites s WHERE s.host = dealer_site_host(o.base_url))
     ORDER BY dealer_site_host(o.base_url), o.slug
    RETURNING id, website)
  INSERT INTO dealer_sites (host, organization_id) SELECT dealer_site_host(website), id FROM made ON CONFLICT (host) DO NOTHING;
  SELECT count(*) INTO v_n FROM dealer_sites WHERE host = ANY (v_missing);
  RETURN v_n;
END $$;
COMMENT ON FUNCTION public.dealer_sites_from_sources() IS 'Gives every dealer source NUKE reads (observation_sources) its dealer_sites row, making a non-public dealer organization where none exists. Returns how many sites it added.';
SELECT public.dealer_sites_from_sources();

COMMIT;

BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
-- vehicles first: the new foreign key needs it, and a writer of cars must never wait on us while we wait on it
LOCK TABLE public.vehicles IN SHARE ROW EXCLUSIVE MODE;
-- One row per dealer and car page: the existing table, with the price and the day the car left.
-- Nothing in the app reads this table; it is about to carry vehicle ids, so it stops being readable by anyone signed out.
DROP POLICY IF EXISTS "Public can view dealer inventory seen" ON public.dealer_inventory_seen;
REVOKE ALL ON public.dealer_inventory_seen FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.dealer_inventory_seen TO service_role;
ALTER TABLE public.dealer_inventory_seen
  ADD COLUMN IF NOT EXISTS vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS first_price numeric,
  ADD COLUMN IF NOT EXISTS last_price numeric,
  ADD COLUMN IF NOT EXISTS price_changes integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS left_at timestamptz,
  ADD COLUMN IF NOT EXISTS left_basis text,
  ADD COLUMN IF NOT EXISTS status_at timestamptz,
  ADD COLUMN IF NOT EXISTS price_at timestamptz,
  ADD COLUMN IF NOT EXISTS full_read_at timestamptz;
CREATE INDEX IF NOT EXISTS dealer_inventory_seen_vehicle_idx ON public.dealer_inventory_seen (vehicle_id) WHERE vehicle_id IS NOT NULL;
ALTER TABLE public.dealer_inventory_seen DROP CONSTRAINT IF EXISTS dealer_inventory_seen_last_seen_status_check;
ALTER TABLE public.dealer_inventory_seen ADD CONSTRAINT dealer_inventory_seen_last_seen_status_check
  CHECK (last_seen_status IN ('in_stock', 'sold', 'gone', 'unknown'));
COMMENT ON COLUMN public.dealer_inventory_seen.vehicle_id IS 'The car the page was filed under, when known.';
COMMENT ON COLUMN public.dealer_inventory_seen.first_price IS 'First asking price read.';
COMMENT ON COLUMN public.dealer_inventory_seen.last_price IS 'Newest asking price read.';
COMMENT ON COLUMN public.dealer_inventory_seen.price_changes IS 'How many times a newer read gave a different asking price.';
COMMENT ON COLUMN public.dealer_inventory_seen.left_at IS 'When the car was first known to have left the dealer''s stock. An upper bound: the day it was noticed. Null on a car already sold when first read, or not seen for 90 days before the read that missed it.';
COMMENT ON COLUMN public.dealer_inventory_seen.left_basis IS 'stated = the page or listing says sold or ended; not_in_full_read = missing from a complete read of the dealer''s stock.';
COMMENT ON COLUMN public.dealer_inventory_seen.status_at IS 'When last_seen_status was true: the sighting that said it, or the complete read that missed the car. Older evidence never changes the status. Null on rows from early 2026: last_seen_at stands in.';
COMMENT ON COLUMN public.dealer_inventory_seen.price_at IS 'When last_price was read. A reading of the page without its price does not move it, and an older price never replaces a newer one.';
COMMENT ON COLUMN public.dealer_inventory_seen.full_read_at IS 'The newest complete read of the dealer''s stock that saw this page; null when none did.';

-- The 1,389 rows already here were read between 2025-12-14 and 2026-02-17 and never again: nobody knows whether those cars are still
-- for sale, so they stop counting as in stock until the dealer's site is read. Same key as new rows, so a car still there keeps its first day.
UPDATE public.dealer_inventory_seen d
   SET last_seen_status = 'unknown',
       listing_url = CASE WHEN EXISTS (SELECT 1 FROM public.dealer_inventory_seen x WHERE x.dealer_id = d.dealer_id
                                          AND x.listing_url <> d.listing_url AND public.dealer_listing_key(x.listing_url) = public.dealer_listing_key(d.listing_url))
                          THEN d.listing_url ELSE coalesce(public.dealer_listing_key(d.listing_url), d.listing_url) END
 WHERE d.last_seen_status = 'in_stock' AND d.last_seen_at < '2026-06-01';

COMMIT;

BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
-- One sighting of one car. Older sightings never overwrite newer ones; a car seen again after it left is back in stock, but only by a
-- sighting later than the read that missed it.
CREATE OR REPLACE FUNCTION public.dealer_stock_seen(p_organization_id uuid, p_url text, p_seen_at timestamptz, p_status text,
  p_price numeric DEFAULT NULL, p_vehicle_id uuid DEFAULT NULL, p_first_at timestamptz DEFAULT NULL, p_left_at timestamptz DEFAULT NULL)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  INSERT INTO dealer_inventory_seen AS d (dealer_id, listing_url, first_seen_at, last_seen_at, last_seen_status, seen_count, last_seen_source_url,
                                          vehicle_id, first_price, last_price, left_at, left_basis, status_at, price_at)
  SELECT p_organization_id, dealer_listing_key(p_url), least(p_seen_at, coalesce(p_first_at, p_seen_at)), p_seen_at, p_status, 1, p_url,
         p_vehicle_id, nullif(p_price, 0), nullif(p_price, 0),
         CASE WHEN p_status IN ('sold', 'gone') THEN p_left_at END,
         CASE WHEN p_status IN ('sold', 'gone') THEN 'stated' END, p_seen_at, CASE WHEN nullif(p_price, 0) IS NOT NULL THEN p_seen_at END
   WHERE p_organization_id IS NOT NULL AND dealer_listing_key(p_url) IS NOT NULL AND p_seen_at IS NOT NULL
  ON CONFLICT (dealer_id, listing_url) DO UPDATE SET
    first_seen_at = least(d.first_seen_at, EXCLUDED.first_seen_at),
    vehicle_id    = coalesce(EXCLUDED.vehicle_id, d.vehicle_id),
    first_price   = coalesce(d.first_price, EXCLUDED.first_price),
    seen_count    = d.seen_count + (EXCLUDED.last_seen_at > d.last_seen_at)::int,
    price_changes = d.price_changes + coalesce(EXCLUDED.price_at >= d.price_at AND EXCLUDED.last_price <> d.last_price, false)::int,
    last_price    = CASE WHEN d.price_at IS NULL OR EXCLUDED.price_at >= d.price_at THEN EXCLUDED.last_price ELSE d.last_price END,
    price_at      = greatest(d.price_at, EXCLUDED.price_at),
    last_seen_status = CASE WHEN EXCLUDED.last_seen_at >= coalesce(d.status_at, d.last_seen_at) AND EXCLUDED.last_seen_status <> 'unknown' THEN EXCLUDED.last_seen_status ELSE d.last_seen_status END,
    left_at       = CASE WHEN EXCLUDED.last_seen_at < coalesce(d.status_at, d.last_seen_at) OR EXCLUDED.last_seen_status = 'unknown' THEN d.left_at
                         WHEN EXCLUDED.last_seen_status = 'in_stock' THEN NULL ELSE coalesce(d.left_at, EXCLUDED.left_at) END,
    left_basis    = CASE WHEN EXCLUDED.last_seen_at < coalesce(d.status_at, d.last_seen_at) OR EXCLUDED.last_seen_status = 'unknown' THEN d.left_basis
                         WHEN EXCLUDED.last_seen_status = 'in_stock' THEN NULL ELSE coalesce(d.left_basis, EXCLUDED.left_basis) END,
    status_at     = CASE WHEN EXCLUDED.last_seen_at >= coalesce(d.status_at, d.last_seen_at) AND EXCLUDED.last_seen_status <> 'unknown' THEN EXCLUDED.last_seen_at ELSE d.status_at END,
    last_seen_source_url = CASE WHEN EXCLUDED.last_seen_at >= d.last_seen_at THEN EXCLUDED.last_seen_source_url ELSE d.last_seen_source_url END,
    last_seen_at  = greatest(d.last_seen_at, EXCLUDED.last_seen_at)
$$;
COMMENT ON FUNCTION public.dealer_stock_seen(uuid,text,timestamptz,text,numeric,uuid,timestamptz,timestamptz) IS 'Records one sighting of one car on a dealer''s own site in dealer_inventory_seen.';

CREATE OR REPLACE FUNCTION public.dealer_stock_event_status(p_status text, p_ended timestamptz, p_sold timestamptz) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_sold IS NOT NULL OR p_status = 'sold' THEN 'sold'
              WHEN p_ended IS NOT NULL OR p_status IN ('ended', 'removed', 'expired', 'withdrawn') THEN 'gone'
              WHEN p_status IN ('active', 'listed', 'live', 'open', 'pending') THEN 'in_stock'
              ELSE 'unknown' END
$$;

CREATE OR REPLACE FUNCTION public.dealer_stock_event_seen_at(p_metadata jsonb, p_ended timestamptz, p_sold timestamptz, p_created timestamptz) RETURNS timestamptz
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  -- the page's own clocks; the day the row was written only when it has none
  SELECT least(coalesce(greatest(safe_to_timestamptz(p_metadata ->> 'last_checked_at'), safe_to_timestamptz(p_metadata ->> 'source_observed_at'),
                                 p_ended, p_sold), p_created), now())
$$;

-- As a listing lands, or is read again: name the dealer whose site it came from, then record the sighting. Both are skipped for the marketplaces
-- and auction houses that make up almost all landings, and neither can stop a listing from landing. When two car records are merged, the
-- stock row follows its listing to the car that stays.
CREATE OR REPLACE FUNCTION public.vehicle_events_name_site_dealer() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  SELECT s.organization_id INTO NEW.source_organization_id FROM dealer_sites s
   WHERE s.host = dealer_site_host(NEW.source_url) AND s.organization_id IS NOT NULL;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'vehicle_events_name_site_dealer: %', SQLERRM;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION public.vehicle_events_dealer_stock() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_org uuid; v_seen timestamptz; v_st text; v_left timestamptz;
BEGIN
  SELECT s.organization_id INTO v_org FROM dealer_sites s
   WHERE s.host = dealer_site_host(NEW.source_url) AND s.organization_id = coalesce(NEW.source_organization_id, s.organization_id);
  IF v_org IS NOT NULL THEN
    v_st := dealer_stock_event_status(NEW.event_status, NEW.ended_at, NEW.sold_at);
    v_seen := dealer_stock_event_seen_at(NEW.metadata, NEW.ended_at, NEW.sold_at, NEW.created_at);
    v_left := coalesce(NEW.ended_at, NEW.sold_at);
    -- A listing that turns sold or ended in this write left when that was read: the page's clock where this write brings a new one, else
    -- today. One already so when first read left on a day nobody knows.
    IF TG_OP = 'UPDATE' AND v_left IS NULL AND v_st IN ('sold', 'gone')
       AND dealer_stock_event_status(OLD.event_status, OLD.ended_at, OLD.sold_at) NOT IN ('sold', 'gone') THEN
      IF v_seen IS NOT DISTINCT FROM dealer_stock_event_seen_at(OLD.metadata, OLD.ended_at, OLD.sold_at, OLD.created_at) THEN v_seen := now(); END IF;
      v_left := v_seen;
    END IF;
    PERFORM dealer_stock_seen(v_org, NEW.source_url, v_seen, v_st, NEW.current_price, NEW.vehicle_id,
      least(NEW.created_at, safe_to_timestamptz(NEW.metadata ->> 'listing_posted_at')), v_left);
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'vehicle_events_dealer_stock %: %', NEW.id, SQLERRM;
  RETURN NULL;
END $$;

-- A listing whose address is corrected, or that is withdrawn, no longer speaks for its old page: the stock row goes with it, unless another
-- listing is from the same page or the dealer's latest complete read saw it. Rows that came only from a reading of the dealer's stock (no vehicle_id) are left alone.
CREATE OR REPLACE FUNCTION public.vehicle_events_dealer_stock_retire() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_key text := dealer_listing_key(OLD.source_url); v_rest text := regexp_replace(dealer_listing_key(OLD.source_url), '^https://', '');
BEGIN
  IF TG_OP = 'UPDATE' AND dealer_listing_key(NEW.source_url) IS NOT DISTINCT FROM v_key THEN RETURN NULL; END IF;
  DELETE FROM dealer_inventory_seen d USING dealer_sites s
   WHERE s.host = dealer_site_host(OLD.source_url) AND d.dealer_id = s.organization_id AND d.listing_url = v_key AND d.vehicle_id IS NOT NULL
     AND (d.full_read_at IS NULL OR d.full_read_at < s.last_full_read_at)
     AND NOT EXISTS (SELECT 1 FROM vehicle_events e WHERE e.event_type IN ('listing', 'dealer_listing') AND e.source_url = ANY (
           SELECT p || v_rest || t FROM unnest(ARRAY['https://www.', 'https://', 'http://www.', 'http://']) p, unnest(ARRAY['', '/']) t));
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'vehicle_events_dealer_stock_retire %: %', OLD.id, SQLERRM;
  RETURN NULL;
END $$;

-- A reader that has read a dealer's whole stock says so, with every car page it saw. Cars it did not see have left.
-- A read that found under half of what was in stock (ten cars or more, seen in the last 90 days) is taken as a broken read and closes
-- nothing. A car last seen longer ago than that is closed without a leaving day: it may have left any time since.
CREATE OR REPLACE FUNCTION public.dealer_stock_close(p_host text, p_urls text[], p_read_at timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_org uuid; v_urls text[]; v_keys text[]; v_in int; v_still int; v_gone int;
BEGIN
  SELECT organization_id INTO v_org FROM dealer_sites WHERE host = dealer_site_host(p_host) AND organization_id IS NOT NULL FOR UPDATE;
  IF v_org IS NULL THEN RETURN jsonb_build_object('ok', false, 'why', 'not a dealer site'); END IF;
  IF p_read_at IS NULL OR p_read_at > now() + interval '5 minutes' THEN RETURN jsonb_build_object('ok', false, 'why', 'read time missing or ahead'); END IF;
  SELECT array_agg(k), array_agg(u) INTO v_keys, v_urls
    FROM (SELECT dealer_listing_key(x) AS k, min(x) AS u FROM unnest(p_urls) x WHERE dealer_site_host(x) = dealer_site_host(p_host) GROUP BY 1) z;
  SELECT count(*), count(*) FILTER (WHERE listing_url = ANY (coalesce(v_keys, '{}'))) INTO v_in, v_still
    FROM dealer_inventory_seen WHERE dealer_id = v_org AND last_seen_status IN ('in_stock', 'unknown') AND dealer_site_host(listing_url) = dealer_site_host(p_host)
     AND last_seen_at >= p_read_at - interval '90 days';
  IF coalesce(cardinality(v_keys), 0) = 0 OR (v_in >= 10 AND v_still * 2 < v_in) THEN
    RETURN jsonb_build_object('ok', false, 'why', 'short read', 'in_stock', v_in, 'seen_again', v_still, 'read', coalesce(cardinality(v_keys), 0));
  END IF;
  PERFORM dealer_stock_seen(v_org, u, p_read_at, 'in_stock') FROM unnest(v_urls) u;
  UPDATE dealer_inventory_seen SET full_read_at = greatest(full_read_at, p_read_at) WHERE dealer_id = v_org AND listing_url = ANY (v_keys);
  UPDATE dealer_inventory_seen SET last_seen_status = 'gone', left_at = CASE WHEN last_seen_at >= p_read_at - interval '90 days' THEN p_read_at END, left_basis = 'not_in_full_read', status_at = p_read_at
   WHERE dealer_id = v_org AND last_seen_status IN ('in_stock', 'unknown') AND last_seen_at < p_read_at AND dealer_site_host(listing_url) = dealer_site_host(p_host);
  GET DIAGNOSTICS v_gone = ROW_COUNT;
  UPDATE dealer_sites SET last_full_read_at = greatest(last_full_read_at, p_read_at) WHERE host = dealer_site_host(p_host);
  RETURN jsonb_build_object('ok', true, 'read', cardinality(v_keys), 'was_in_stock', v_in, 'gone', v_gone);
END $$;
COMMENT ON FUNCTION public.dealer_stock_close(text,text[],timestamptz) IS 'Called by a dealer-site reader after a complete read of the dealer''s stock: marks cars it did not see as gone. Refuses a short read.';

-- Listings already held: record each one's sighting in its dealer's stock, five sites every five minutes, a site at a time. The listing rows
-- themselves are only read (testimony); a held listing gets its dealer's name the next time it is read. A dealer source added since gets
-- its site row first. With nothing left to do, a run reads three small tables.
CREATE OR REPLACE FUNCTION public.dealer_stock_link_tick(p_sites integer DEFAULT 1) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s record; v_n int; v_rows int := 0; v_done int := 0; v_top text := chr(65533);
BEGIN
  PERFORM dealer_sites_from_sources();
  FOR s IN SELECT host, organization_id FROM dealer_sites WHERE organization_id IS NOT NULL AND linked_at IS NULL ORDER BY host LIMIT p_sites FOR UPDATE SKIP LOCKED LOOP
    PERFORM dealer_stock_seen(s.organization_id, x.source_url, x.seen_at, x.st, x.current_price, x.vehicle_id, x.first_at, x.left_at)
       FROM (SELECT v.source_url, v.current_price, v.vehicle_id, coalesce(v.ended_at, v.sold_at) AS left_at,
                    dealer_stock_event_seen_at(v.metadata, v.ended_at, v.sold_at, v.created_at) AS seen_at,
                    dealer_stock_event_status(v.event_status, v.ended_at, v.sold_at) AS st,
                    least(v.created_at, safe_to_timestamptz(v.metadata ->> 'listing_posted_at')) AS first_at
               FROM unnest(ARRAY['https://www.', 'https://', 'http://www.', 'http://']) p
              -- OFFSET 0 keeps this on the address index: without it the planner also reads every listing in the table
              CROSS JOIN LATERAL (SELECT e.* FROM vehicle_events e WHERE e.source_url >= p || s.host || '/' AND e.source_url < p || s.host || '/' || v_top OFFSET 0) v
              WHERE v.event_type IN ('listing', 'dealer_listing') AND coalesce(v.source_organization_id, s.organization_id) = s.organization_id
                AND dealer_site_host(v.source_url) = s.host
              ORDER BY seen_at) x;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    UPDATE dealer_sites SET linked_at = now() WHERE host = s.host;
    v_rows := v_rows + v_n; v_done := v_done + 1;
  END LOOP;
  RETURN jsonb_build_object('rows', v_rows, 'sites_done', v_done, 'sites_left', (SELECT count(*) FROM dealer_sites WHERE organization_id IS NOT NULL AND linked_at IS NULL));
END $$;

CREATE OR REPLACE VIEW public.dealer_stock WITH (security_invoker = true) AS
SELECT s.organization_id, coalesce(o.business_name, o.name) AS dealer, s.host AS website, o.city, o.state,
       c.in_stock, c.listed_unstated, c.median_ask, c.median_days_listed, c.price_changed, c.left_30d, c.median_days_to_leave, c.ever_seen,
       c.last_seen_at, s.last_full_read_at,
       CASE WHEN c.ever_seen IS NULL THEN 'never read' WHEN c.last_seen_at < now() - interval '7 days' THEN 'out of date' ELSE 'current' END AS freshness
  FROM public.dealer_sites s
  JOIN public.organizations o ON o.id = s.organization_id
  LEFT JOIN LATERAL (
    SELECT count(*) FILTER (WHERE d.last_seen_status = 'in_stock') AS in_stock,
           count(*) FILTER (WHERE d.last_seen_status = 'unknown') AS listed_unstated,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY d.last_price::float8) FILTER (WHERE d.last_seen_status = 'in_stock' AND d.last_price IS NOT NULL) AS median_ask,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM now() - d.first_seen_at) / 86400) FILTER (WHERE d.last_seen_status = 'in_stock') AS median_days_listed,
           count(*) FILTER (WHERE d.last_seen_status = 'in_stock' AND d.price_changes > 0) AS price_changed,
           count(*) FILTER (WHERE d.left_at >= now() - interval '30 days') AS left_30d,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM d.left_at - d.first_seen_at) / 86400) FILTER (WHERE d.left_at > d.first_seen_at) AS median_days_to_leave,
           nullif(count(*), 0) AS ever_seen, max(d.last_seen_at) AS last_seen_at
      FROM public.dealer_inventory_seen d
     WHERE d.dealer_id = s.organization_id AND public.dealer_site_host(d.listing_url) = s.host) c ON true;
COMMENT ON VIEW public.dealer_stock IS 'One row per dealer website: cars in stock, asking price, days listed, price changes, cars that left in 30 days, and how fresh the reading is. From the dealer''s own site only. listed_unstated = pages read that do not say whether the car is for sale; the next complete read settles them. in_stock on an out of date row is what was last seen, not what is there today.';
REVOKE ALL ON public.dealer_stock FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.dealer_stock TO service_role;

REVOKE ALL ON FUNCTION public.dealer_stock_seen(uuid,text,timestamptz,text,numeric,uuid,timestamptz,timestamptz),
  public.dealer_stock_close(text,text[],timestamptz), public.dealer_stock_link_tick(integer), public.dealer_sites_from_sources() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dealer_stock_seen(uuid,text,timestamptz,text,numeric,uuid,timestamptz,timestamptz),
  public.dealer_stock_close(text,text[],timestamptz), public.dealer_stock_link_tick(integer), public.dealer_sites_from_sources() TO service_role;

COMMIT;

BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE TRIGGER dealer_sites_from_organization AFTER INSERT OR UPDATE OF website, business_type, entity_type ON public.organizations
  FOR EACH ROW WHEN (NEW.website IS NOT NULL
    AND (NEW.business_type = 'dealer' OR NEW.entity_type IN ('dealer', 'dealer_group', 'franchise_dealer', 'consignment_dealer')))
  EXECUTE FUNCTION public.dealer_sites_from_organization();
COMMIT;

BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE TRIGGER trg_vehicle_events_name_site_dealer BEFORE INSERT OR UPDATE OF source_url, current_price, event_status, metadata ON public.vehicle_events
  FOR EACH ROW WHEN (NEW.source_organization_id IS NULL AND NEW.source_url IS NOT NULL AND NEW.event_type IN ('listing', 'dealer_listing')
    AND NEW.source_platform <> ALL (ARRAY['ebay','ebay_motors','ebay-motors','craigslist','facebook_marketplace','facebook-saved','ksl','classiccars','bat','mecum','barrettjackson','bonhams','cars_and_bids','pcarmarket','barnfinds','conceptcarz','purplewave','collecting_cars']))
  EXECUTE FUNCTION public.vehicle_events_name_site_dealer();
CREATE OR REPLACE TRIGGER trg_vehicle_events_dealer_stock
  AFTER INSERT OR UPDATE OF vehicle_id, source_url, source_organization_id, current_price, event_status, ended_at, sold_at, metadata ON public.vehicle_events
  FOR EACH ROW WHEN (NEW.source_url IS NOT NULL AND NEW.event_type IN ('listing', 'dealer_listing')
    AND NEW.source_platform <> ALL (ARRAY['ebay','ebay_motors','ebay-motors','craigslist','facebook_marketplace','facebook-saved','ksl','classiccars','bat','mecum','barrettjackson','bonhams','cars_and_bids','pcarmarket','barnfinds','conceptcarz','purplewave','collecting_cars']))
  EXECUTE FUNCTION public.vehicle_events_dealer_stock();
CREATE OR REPLACE TRIGGER trg_vehicle_events_dealer_stock_retire AFTER DELETE OR UPDATE OF source_url ON public.vehicle_events
  FOR EACH ROW WHEN (OLD.source_url IS NOT NULL AND OLD.event_type IN ('listing', 'dealer_listing')
    AND OLD.source_platform <> ALL (ARRAY['ebay','ebay_motors','ebay-motors','craigslist','facebook_marketplace','facebook-saved','ksl','classiccars','bat','mecum','barrettjackson','bonhams','cars_and_bids','pcarmarket','barnfinds','conceptcarz','purplewave','collecting_cars']))
  EXECUTE FUNCTION public.vehicle_events_dealer_stock_retire();
COMMIT;

BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';
SELECT cron.schedule('dealer-stock-link', '2-59/5 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '20s'; SET lock_timeout = '3s'; SELECT public.dealer_stock_link_tick(5);$c$);
DO $reg$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'dealer-stock-link') THEN
    PERFORM public.job_registry_register('dealer-stock-link', 'skylar',
      'Records listings already held from a dealer''s own site in that dealer''s stock, for each new row in dealer_sites (about 120 at the start, two hours), and gives a newly read dealer its row; otherwise finds nothing to do.',
      20000, 60, 0.34, interval '1 hour', 0.002,
      'Tested on a local copy of the 5,381 dealer-site rows on 2027-01-02. Each run reads at most five sites; the largest holds about 2,000 listings.',
      'migration 20270102021700_dealer_stock_from_own_sites', true, 3,
      'supabase/migrations/20270102021700_dealer_stock_from_own_sites.sql');
  END IF;
END $reg$;

COMMIT;
