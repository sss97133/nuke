-- A Facebook ad is priced in the money of the country it is listed in.
--
-- The page of a Facebook ad reads vehicle_events.currency_code, and most ads state none: 5,268 of 6,011 on every 32nd car, 1,206 of 1,874 on
-- every 8th row of the market feed (read 2026-12-31). Those pages say "currency unrecorded", and next to it the feed prints a dollar sign.
-- Each of the 1,206 is listed in a US town, and Facebook says what that makes the price: "in the currency of the listing country" (Meta's
-- guide to the search of Marketplace, PRICE_MIN).
--
--   event_currency_rules       one more row: facebook_marketplace, a town in a US state, Washington or Puerto Rico ("Shawnee, OK"), USD.
--   event_ask_currency(code, site, ad)   what an ad's price is in: the currency its record states, else, for a Facebook ad, what the rule
--                              says of the town on its listing (marketplace_listings). The twin of event_sale_currency, which reads a sale.
--   vehicle_ask_ads(cars), vehicle_profile_read(car)   ask it where they read the code alone.
--   done_checks                facebook-ads-have-a-currency: ads on the feed that have neither.
--
-- The town is the listing's and stays there: no event carries it, so the readers of sales (event_sale_currency) see no change. No ad is
-- rewritten. An ad in another country, or without a town, stays unrecorded.
-- Undo: supabase/rollbacks/20270101034500_a_facebook_ad_is_priced_where_it_is_listed_down.sql.
-- Contract: supabase/sql/test_a_facebook_ad_is_priced_where_it_is_listed.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.event_currency_rules (source_platform, match_on, venue_pattern, currency_code, source_kind, scope_note, source_url, source_quote, cited_on)
VALUES ('facebook_marketplace', 'venue',
  ',\s*(AL|AK|AZ|AR|CA|CO|CT|DE|DC|FL|GA|HI|ID|IL|IN|IA|KS|KY|LA|ME|MD|MA|MI|MN|MS|MO|MT|NE|NV|NH|NJ|NM|NY|NC|ND|OH|OK|OR|PA|PR|RI|SC|SD|TN|TX|UT|VT|VA|WA|WV|WI|WY)\s*$',
  'USD', 'primary',
  'A Facebook Marketplace ad listed in a US state, Washington or Puerto Rico: "town, two letters". The venue is the place on the ad''s listing (marketplace_listings.location). '
    'The importer searches US towns: of 176,047 ads with a place 175,327 end in a US state (2026-12-31), the rest are across the borders, in Mexico ("Son", "BC") and Canada, and match nothing. '
    'Read it again before searching a country whose regions share these letters (Brazil, Italy, Western Australia).',
  'https://developers.facebook.com/documentation/meta-content-library/content-library-api/guides/fb-marketplace',
  'Minimum price for the search in the currency of the listing country when only a single listing country is included.', '2026-12-31')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.event_ask_currency(p_currency_code text, p_source_platform text, p_source_listing_id text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
  SELECT CASE
    WHEN p_currency_code ~ '^[A-Z]{3}$' THEN p_currency_code
    WHEN p_currency_code IS NULL AND p_source_platform = 'facebook_marketplace' THEN (
      SELECT public.house_sale_currency('facebook_marketplace', m.location, m.url) FROM public.marketplace_listings m WHERE m.facebook_id = p_source_listing_id)
    END
$fn$;
COMMENT ON FUNCTION public.event_ask_currency(text, text, text) IS
'What an ad''s price is in (vehicle_events.currency_code, source_platform, source_listing_id): the currency its record states, else for a Facebook ad the cited rule for the town on its listing. Null: unknown. A visitor may not read the listing, so it runs with its owner''s rights and hands out the code alone. Sales: event_sale_currency. Migration 20270101034500.';
REVOKE ALL ON FUNCTION public.event_ask_currency(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.event_ask_currency(text, text, text) TO anon, authenticated, service_role;

DO $readers$
DECLARE
  edit text[];
  target regprocedure;
  body text;
BEGIN
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    ['public.vehicle_ask_ads(uuid[])',
     $o$c.first_seen, CASE WHEN e.currency_code ~ '^[A-Z]{3}$' THEN e.currency_code END$o$,
     $n$c.first_seen, public.event_ask_currency(e.currency_code, e.source_platform, e.source_listing_id)$n$],
    ['public.vehicle_profile_read(uuid)',
     $o$      SELECT CASE WHEN p.price_kind = 'ask' AND ad.currency_code ~ '^[A-Z]{3}$' THEN ad.currency_code END$o$,
     $n$      SELECT CASE WHEN p.price_kind = 'ask' THEN public.event_ask_currency(ad.currency_code, ad.source_platform, ad.source_listing_id) END$n$]] LOOP
    target := edit[1]::regprocedure;
    body := pg_get_functiondef(target);
    CONTINUE WHEN position('event_ask_currency' IN body) > 0;
    IF cardinality(string_to_array(body, edit[2])) <> 2 THEN
      RAISE EXCEPTION 'a_facebook_ad_is_priced_where_it_is_listed: % no longer holds the line this file changes: %', target, edit[2];
    END IF;
    EXECUTE replace(body, edit[2], edit[3]);
  END LOOP;
END
$readers$;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in)
VALUES ('facebook-ads-have-a-currency',
        'Every Facebook ad on the market feed listed in a US town says what its price is in.',
$q$select count(*) filter (where public.us_state_code(substring(m.location from '[^,]+$')) is not null
  and public.event_ask_currency(e.currency_code, e.source_platform, e.source_listing_id) is null) as left_n, count(*) as of_n
from (select f.event_id from public.classified_asks_live f where f.source_platform = 'facebook_marketplace' order by f.folded_at desc limit 2000) f
join public.vehicle_events e on e.id = f.event_id left join public.marketplace_listings m on m.facebook_id = e.source_listing_id$q$, '20270101034500')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  closed_at = NULL, closed_reason = NULL;
COMMIT;
