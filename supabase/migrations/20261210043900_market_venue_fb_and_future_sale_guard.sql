-- market_venue_fb_and_future_sale_guard_v1_20261209
--
-- 1) Facebook Marketplace gets a venue name. market_venue_label() is the allowlist every market reader goes through
--    (mv_treemap_outcomes.source_name, the sources board, the sales-by-house bar). Facebook was not on it, so its
--    ~126K landed listings and the few confirmed sales among them carried a NULL house and fell out of every per-house
--    view. Source keys for it are spread over several spellings (facebook_marketplace, facebook-marketplace,
--    fb_marketplace, facebook, facebook-saved, www.facebook.com ...); all normalize here to one name.
--    Takes effect on the next treemap_refresh_all() (mv_treemap_outcomes) and record_market_source_day().
--
-- 2) Future-dated sales are kept out of the record at write time. Two SBX rows carry sale_status 'sold' with sale dates
--    in 2028 and 2034; the 12-month windows already stop at current_date, but lifetime totals, 'dated' counts and the
--    last-sale clock count them. Upcoming lots (sale_status available / auction_live, e.g. 48 Bonhams lots dated
--    2026-12-14..2027-04-10) legitimately carry a future date and are left alone. A sold row dated more than one day
--    ahead keeps its row; the date is set aside in vehicle_future_sale_dates and the column left NULL until a reader
--    with a real date writes it. Existing rows are not touched (list below for review).

-- The trigger below takes a lock on public.vehicles; wait at most 5 s for it.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT CASE regexp_replace(regexp_replace(lower(p_source), '^(https?://)?(www\.|m\.)?', ''), '[^a-z0-9]', '', 'g')
    WHEN 'bat' THEN 'Bring a Trailer'
    WHEN 'bringatrailer' THEN 'Bring a Trailer'
    WHEN 'gooding' THEN 'Gooding & Co'
    WHEN 'goodingco' THEN 'Gooding & Co'
    WHEN 'goodingcompany' THEN 'Gooding & Co'
    WHEN 'goodingandcompany' THEN 'Gooding & Co'
    WHEN 'rmsothebys' THEN 'RM Sotheby''s'
    WHEN 'carsandbids' THEN 'Cars & Bids'
    WHEN 'carsbids' THEN 'Cars & Bids'
    WHEN 'mecum' THEN 'Mecum'
    WHEN 'mecumauctions' THEN 'Mecum'
    WHEN 'barrettjackson' THEN 'Barrett-Jackson'
    WHEN 'bonhams' THEN 'Bonhams'
    WHEN 'broadarrow' THEN 'Broad Arrow'
    WHEN 'broadarrowauctions' THEN 'Broad Arrow'
    WHEN 'collectingcars' THEN 'Collecting Cars'
    WHEN 'sbxcars' THEN 'SBX Cars'
    WHEN 'pcarmarket' THEN 'PCarMarket'
    WHEN 'classiccom' THEN 'Classic.com'
    ELSE CASE
      WHEN regexp_replace(regexp_replace(lower(p_source), '^(https?://)?(www\.|m\.)?', ''), '[^a-z0-9]', '', 'g')
           ~ '^(facebook|fb)(com)?(marketplace|mp|saved|saveditems)?$'
        THEN 'Facebook Marketplace'
    END
  END
$function$;

CREATE TABLE IF NOT EXISTS public.vehicle_future_sale_dates (
  vehicle_id   uuid        NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  sale_date    date        NOT NULL,
  sale_status  text,
  source       text,
  seen_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vehicle_id, sale_date)
);
ALTER TABLE public.vehicle_future_sale_dates ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.vehicles_future_sale_date_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF NEW.sale_date IS NOT NULL
     AND NEW.sale_date > current_date + 1
     AND (NEW.sale_status = 'sold' OR NEW.auction_outcome = 'sold') THEN
    INSERT INTO public.vehicle_future_sale_dates (vehicle_id, sale_date, sale_status, source)
    VALUES (NEW.id, NEW.sale_date, NEW.sale_status, coalesce(NEW.auction_source, NEW.canonical_platform))
    ON CONFLICT (vehicle_id, sale_date) DO UPDATE SET seen_at = now();
    NEW.sale_date := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

-- The table was created live before this file reached main (history row market_venue_fb_and_future_sale_guard_v1_20261209)
-- without its foreign key, so the key is added here too. Both statements lock public.vehicles, which is written every
-- few seconds: take the lock in short tries (one 5 s wait failed the #4683 deploy, 2026-12-09 18:14Z).
DO $$
BEGIN
  FOR i IN 1..25 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      IF NOT EXISTS (SELECT 1 FROM pg_constraint
                      WHERE conrelid = 'public.vehicle_future_sale_dates'::regclass AND contype = 'f') THEN
        ALTER TABLE public.vehicle_future_sale_dates
          ADD CONSTRAINT vehicle_future_sale_dates_vehicle_id_fkey
          FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE;
      END IF;
      DROP TRIGGER IF EXISTS trg_vehicles_future_sale_date_guard ON public.vehicles;
      CREATE TRIGGER trg_vehicles_future_sale_date_guard
        BEFORE INSERT OR UPDATE OF sale_date, sale_status, auction_outcome ON public.vehicles
        FOR EACH ROW
        WHEN (NEW.sale_date IS NOT NULL AND NEW.sale_date > current_date + 1)
        EXECUTE FUNCTION public.vehicles_future_sale_date_guard();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'vehicle_future_sale_dates: no lock on vehicles after 25 tries';
END
$$;

-- Rows already wrong, for a person to fix by hand (not rewritten here):
--   SELECT id, auction_source, canonical_platform, sale_date, sale_status, listing_url
--   FROM public.vehicles WHERE sale_date > current_date + 1 AND (sale_status = 'sold' OR auction_outcome = 'sold');
--   (2026-12-09: 2 rows, both SBX Cars, sale_date 2028-09-03 and 2034-07-26.)
