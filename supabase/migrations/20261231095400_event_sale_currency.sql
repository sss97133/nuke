-- The currency a vehicle_events sale was made in, for readers that turn it into dollars. Reads only; nothing calls it yet.
-- Order: the event's currency_code; the importer's own note (metadata currency_code / currency, the field
-- vehicle_events_currency_guard copies for new rows); the house's, when its fee schedule holds exactly one. Else null: unknown.
-- Counted 2026-12-31: 219 sold Gooding events state USD in their note while currency_code is empty.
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

-- No SET clause, so a reader can inline it and reach the later steps only for an event without currency_code.
CREATE FUNCTION public.event_sale_currency(p_currency_code text, p_metadata jsonb, p_source_platform text)
 RETURNS text
 LANGUAGE sql
 STABLE
AS $$
  SELECT coalesce(
    nullif(upper(btrim(p_currency_code)), ''),
    substring(upper(coalesce(p_metadata->>'currency_code', p_metadata->>'currency')) from '^[A-Z]{3}$'),
    public.house_sale_currency(p_source_platform))
$$;
COMMENT ON FUNCTION public.event_sale_currency(text, jsonb, text) IS
  'Currency of a vehicle_events sale: currency_code, else the importer''s metadata currency, else the house''s only currency, else null. A null is unknown and is never read as USD.';

GRANT EXECUTE ON FUNCTION public.house_sale_currency(text), public.event_sale_currency(text, jsonb, text) TO anon, authenticated, service_role;
