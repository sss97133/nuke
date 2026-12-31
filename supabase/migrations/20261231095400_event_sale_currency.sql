-- The currency a vehicle_events sale was made in, for readers that turn it into dollars. Reads only; nothing calls it yet.
-- Order: the event's currency_code; the importer's own note (metadata currency_code / currency, the field
-- vehicle_events_currency_guard copies for new rows); for BaT the lot's own line, quoted in bat_listing_currency_v1; for any other
-- house its only currency, when the fee schedule holds exactly one. Else null: unknown.
-- Counted 2026-12-31: 421 sold Gooding events state USD in their note while currency_code is empty.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE FUNCTION public.house_sale_currency(p_platform text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $$
  -- letters and digits only: the same house is written barrettjackson and barrett-jackson
  SELECT min(upper(f.currency)) FROM public.platform_fee_schedule f
   WHERE f.role = 'buyer'
     AND regexp_replace(lower(f.platform), '[^a-z0-9]', '', 'g') = regexp_replace(lower(p_platform), '[^a-z0-9]', '', 'g')
  HAVING count(DISTINCT upper(f.currency)) = 1
$$;
COMMENT ON FUNCTION public.house_sale_currency(text) IS
  'The currency a house sells in, when platform_fee_schedule holds exactly one for it; else null (several, or a house not in the schedule).';

-- The register has row security and no policy: a visitor's read finds no row and says nothing. So this one reads it with its
-- owner's rights and hands out the code alone. comp_eligible_vehicle_events is a security_invoker view and calls it as a visitor.
CREATE FUNCTION public.bat_sale_currency(p_source_url text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  SELECT c.currency_code FROM public.bat_listing_currency_v1 c WHERE c.listing_url = public.bat_listing_url_key(p_source_url)
$$;
COMMENT ON FUNCTION public.bat_sale_currency(text) IS
  'The currency BaT''s own line states for this lot (bat_listing_currency_v1), else null. BaT sells in several, so there is no default.';

-- No SET clause, so a reader can inline it and reach the later steps only for an event without currency_code.
CREATE FUNCTION public.event_sale_currency(p_currency_code text, p_metadata jsonb, p_source_platform text, p_source_url text)
 RETURNS text
 LANGUAGE sql
 STABLE
AS $$
  SELECT coalesce(
    nullif(upper(btrim(p_currency_code)), ''),
    substring(upper(coalesce(p_metadata->>'currency_code', p_metadata->>'currency')) from '^[A-Z]{3}$'),
    CASE WHEN p_source_platform = 'bat' THEN public.bat_sale_currency(p_source_url)
         ELSE public.house_sale_currency(p_source_platform) END)
$$;
COMMENT ON FUNCTION public.event_sale_currency(text, jsonb, text, text) IS
  'Currency of a vehicle_events sale: currency_code, else the importer''s metadata currency, else BaT''s own line for the lot or another house''s only currency, else null. A null is unknown and is never read as USD.';

GRANT EXECUTE ON FUNCTION public.house_sale_currency(text), public.bat_sale_currency(text), public.event_sale_currency(text, jsonb, text, text)
  TO anon, authenticated, service_role;
