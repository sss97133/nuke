-- The currency a vehicle_events sale was made in, for readers that turn it into dollars. Reads only; nothing calls it yet.
-- Order, first answer wins:
--   1. BaT: the lot's own line, quoted in bat_listing_currency_v1. It goes before the row's code, because a run of 2026-10-23 stamped
--      "bat lists prices in USD only" on every row, euro and sterling lots included. BaT has no default: it sells in several currencies.
--   2. the row's currency_code
--   3. the importer's own note (metadata currency_code / currency, the field vehicle_events_currency_guard copies for new rows)
--   4. the house's cited rules for a venue or a sale code (event_currency_rules), when every rule that matches names one currency
--   5. a house without any such rule: its only currency in platform_fee_schedule
-- Else null: unknown, never read as USD. A house with rules never reaches step 5, so a new sale of RM Sotheby's or Broad Arrow
-- stays unknown until a rule for it is cited.
-- Counted 2026-12-31: 421 sold Gooding events state USD in their note while currency_code is empty.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

-- Steps 1 and 4 read tables with row security and no policy, where a visitor's read finds no row and says nothing. So these two
-- read them with their owner's rights and hand out the code alone: comp_eligible_vehicle_events is a security_invoker view.
CREATE FUNCTION public.house_sale_currency(p_platform text, p_venue text, p_source_url text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  WITH house AS (SELECT regexp_replace(lower(p_platform), '[^a-z0-9]', '', 'g') AS k),  -- barrettjackson is barrett-jackson
  rules AS MATERIALIZED (
    SELECT r.currency_code, coalesce(CASE r.match_on WHEN 'venue' THEN p_venue ELSE p_source_url END, '') ~* r.venue_pattern AS hit
      FROM public.event_currency_rules r, house WHERE regexp_replace(lower(r.source_platform), '[^a-z0-9]', '', 'g') = house.k)
  SELECT CASE WHEN EXISTS (SELECT 1 FROM rules)
    THEN (SELECT min(currency_code) FROM rules WHERE hit HAVING count(DISTINCT currency_code) = 1)
    ELSE (SELECT min(upper(f.currency)) FROM public.platform_fee_schedule f, house
           WHERE f.role = 'buyer' AND regexp_replace(lower(f.platform), '[^a-z0-9]', '', 'g') = house.k
          HAVING count(DISTINCT upper(f.currency)) = 1) END
$$;
COMMENT ON FUNCTION public.house_sale_currency(text, text, text) IS
  'The currency of a house''s sale: from its cited rules (event_currency_rules) when it has any, all matching ones agreeing; for a house without rules the only currency in platform_fee_schedule. Else null.';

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

-- No SET clause, so a reader can inline it and reach the later steps only for a row the earlier ones do not answer.
CREATE FUNCTION public.event_sale_currency(p_currency_code text, p_metadata jsonb, p_source_platform text, p_source_url text)
 RETURNS text
 LANGUAGE sql
 STABLE
AS $$
  SELECT coalesce(
    CASE WHEN p_source_platform IN ('bat', 'bringatrailer') THEN public.bat_sale_currency(p_source_url) END,
    nullif(upper(btrim(p_currency_code)), ''),
    substring(upper(coalesce(p_metadata->>'currency_code', p_metadata->>'currency')) from '^[A-Z]{3}$'),
    CASE WHEN p_source_platform NOT IN ('bat', 'bringatrailer')
         THEN public.house_sale_currency(p_source_platform, public.event_venue_text(p_metadata), p_source_url) END)
$$;
COMMENT ON FUNCTION public.event_sale_currency(text, jsonb, text, text) IS
  'Currency of a sale (vehicle_events or auction_events): BaT''s own line for the lot, else currency_code, else the importer''s metadata currency, else for another house its cited rule for the sale (its only currency when it has no rules), else null. A null is unknown and is never read as USD.';

GRANT EXECUTE ON FUNCTION public.house_sale_currency(text, text, text), public.bat_sale_currency(text), public.event_sale_currency(text, jsonb, text, text)
  TO anon, authenticated, service_role;
