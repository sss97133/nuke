-- Undo of 20270101034500_a_facebook_ad_is_priced_where_it_is_listed: the two readers read the code on the ad's record alone, the function goes,
-- the count is closed. The rule row goes too: it is read by that function only.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $readers$
DECLARE
  edit text[];
  target regprocedure;
  body text;
BEGIN
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    ['public.vehicle_ask_ads(uuid[])',
     $n$c.first_seen, public.event_ask_currency(e.currency_code, e.source_platform, e.source_listing_id)$n$,
     $o$c.first_seen, CASE WHEN e.currency_code ~ '^[A-Z]{3}$' THEN e.currency_code END$o$],
    ['public.vehicle_profile_read(uuid)',
     $n$      SELECT CASE WHEN p.price_kind = 'ask' THEN public.event_ask_currency(ad.currency_code, ad.source_platform, ad.source_listing_id) END$n$,
     $o$      SELECT CASE WHEN p.price_kind = 'ask' AND ad.currency_code ~ '^[A-Z]{3}$' THEN ad.currency_code END$o$]] LOOP
    target := edit[1]::regprocedure;
    body := pg_get_functiondef(target);
    CONTINUE WHEN position('event_ask_currency' IN body) = 0;
    IF cardinality(string_to_array(body, edit[2])) <> 2 THEN
      RAISE EXCEPTION 'a_facebook_ad_is_priced_where_it_is_listed_down: % no longer holds the line this file puts back', target;
    END IF;
    EXECUTE replace(body, edit[2], edit[3]);
  END LOOP;
END
$readers$;
DROP FUNCTION IF EXISTS public.event_ask_currency(text, text, text);
DELETE FROM public.event_currency_rules WHERE source_platform = 'facebook_marketplace' AND match_on = 'venue' AND currency_code = 'USD';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone: 20270101034500_a_facebook_ad_is_priced_where_it_is_listed_down.sql'
 WHERE key = 'facebook-ads-have-a-currency' AND closed_at IS NULL;
COMMIT;
