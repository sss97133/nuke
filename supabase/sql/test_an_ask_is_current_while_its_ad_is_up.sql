-- Contract of 20261231235957_an_ask_is_current_while_its_ad_is_up, on an empty disposable database: what each kind of ad makes of a
-- header's asking price, the headers that keep their place, who may ask, and the undo. Synthetic rows only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
SET TimeZone = 'UTC';
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  source_platform text, source_listing_id text, source_url text, event_type text DEFAULT 'listing', event_status text, current_price numeric,
  ended_at timestamptz, extraction_method text, extracted_at timestamptz, created_at timestamptz DEFAULT now(), duplicate_of_event_id uuid,
  identity_check text, source_suspect text[], price_basis_conflict boolean, metadata jsonb DEFAULT '{}');
CREATE TABLE public.classified_ask_sources (source_platform text PRIMARY KEY, admitted boolean, live_hours integer);
INSERT INTO public.classified_ask_sources VALUES ('craigslist', true, 770), ('ebay_motors', true, 187), ('facebook_marketplace', true, 31), ('forum', false, 168);
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb, description text);
GRANT USAGE ON SCHEMA public TO anon; GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;
-- The live board's own two functions, from the files that define them.
\ir ../migrations/20261201125000_classified_listing_seen_at_index.sql
\ir ../migrations/20261203194100_craigslist_search_card_asks.sql
-- The profile reader is a stand-in that holds production's text at the place the migration edits.
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET "TimeZone" TO 'UTC' AS $function$
DECLARE relist_doc jsonb; relist_head jsonb; relist_change jsonb;
BEGIN
  relist_doc := jsonb_build_object('vehicle_id', p_vehicle_id, 'sections', jsonb_build_array(current_setting('t.head')::jsonb));
  relist_head := relist_doc#>'{sections,0}';
  -- end_craigslist_ask_v2.
  RETURN relist_doc;
END $function$;
CREATE TEMP TABLE was AS SELECT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) d;

\ir ../migrations/20261231235957_an_ask_is_current_while_its_ad_is_up.sql
\ir ../migrations/20261231235957_an_ask_is_current_while_its_ad_is_up.sql

-- One transaction, so that now() is one moment for the ads and for what is read of them.
BEGIN;
CREATE FUNCTION public.car(k int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.ago(hours numeric) RETURNS text LANGUAGE sql STABLE AS $$ SELECT to_char(now() - hours * interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') $$;
INSERT INTO public.vehicles SELECT public.car(k) FROM generate_series(1, 20) k;
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_listing_id, source_url, current_price, created_at, event_status, ended_at, metadata) VALUES
  -- 1 Marketplace, seen an hour ago
  (public.car(1), 'facebook_marketplace', '1', 'https://www.facebook.com/marketplace/item/1', 5000, now() - interval '9 days', 'active', NULL, jsonb_build_object('source_observed_at', public.ago(1))),
  -- 2 eBay, last read 43 days ago
  (public.car(2), 'ebay_motors', '2', 'https://www.ebay.com/itm/2', 5000, now() - interval '50 days', 'active', NULL, jsonb_build_object('source_observed_at', public.ago(1200), 'last_checked_at', public.ago(1032))),
  -- 3 a post found gone 100 days ago
  (public.car(3), 'craigslist', '3', 'https://www.craigslist.org/view/d/x/3', 5000, now() - interval '120 days', 'ended', now() - interval '100 days', jsonb_build_object('last_checked_at', public.ago(2400))),
  -- 4 a search card seen two hours ago, 5 one last seen 80 hours ago: a card holds for the 72 hours its writer states
  (public.car(4), 'craigslist', 'card:4', 'https://www.craigslist.org/view/d/x/4', 5000, now() - interval '9 days', 'unknown', NULL, jsonb_build_object('last_checked_at', public.ago(2), 'sighting_live_hours', 72)),
  (public.car(5), 'craigslist', 'card:5', 'https://www.craigslist.org/view/d/x/5', 5000, now() - interval '9 days', 'unknown', NULL, jsonb_build_object('last_checked_at', public.ago(80), 'sighting_live_hours', 72)),
  -- 6 the ad that asked 5000 is long unseen, a live one asks 4500
  (public.car(6), 'ebay_motors', '6', 'https://www.ebay.com/itm/6', 5000, now() - interval '50 days', 'active', NULL, '{}'),
  (public.car(6), 'ebay_motors', '66', 'https://www.ebay.com/itm/66', 4500, now() - interval '1 day', 'active', NULL, '{}'),
  -- 7 no ad at the header's amount
  (public.car(7), 'ebay_motors', '7', 'https://www.ebay.com/itm/7', 4500, now() - interval '50 days', 'active', NULL, '{}'),
  -- 8 an ended ad and a live one at the same amount
  (public.car(8), 'facebook_marketplace', '8', 'https://www.facebook.com/marketplace/item/8', 5000, now() - interval '9 days', 'ended', now() - interval '1 hour', '{}'),
  (public.car(8), 'ebay_motors', '88', 'https://www.ebay.com/itm/88', 5000, now() - interval '2 days', 'active', NULL, '{}'),
  -- 9 a post first seen 40 days ago whose last visit the site refused
  (public.car(9), 'craigslist', '9', 'https://www.craigslist.org/view/d/x/9', 5000, now() - interval '40 days', 'active', NULL,
    jsonb_build_object('last_checked_at', public.ago(24), 'source_observed_at', public.ago(24), 'last_check_status', 403)),
  -- 11 the ad is long unseen; the live one states no price
  (public.car(11), 'craigslist', '11', 'https://www.craigslist.org/view/d/x/11', 5000, now() - interval '50 days', 'active', NULL, '{}'),
  (public.car(11), 'craigslist', '111', 'https://www.craigslist.org/view/d/x/111', NULL, now() - interval '1 day', 'active', NULL, '{}'),
  -- 12 the site is not one the board admits, 13 a running bid, 14 withdrawn, 15 the wrong car
  (public.car(12), 'forum', '12', 'https://forum.example/12', 5000, now() - interval '1 day', 'active', NULL, '{}'),
  (public.car(13), 'ebay_motors', '13', 'https://www.ebay.com/itm/13', 5000, now() - interval '1 day', 'active', NULL, '{"price_kind": "current_bid"}'),
  (public.car(14), 'ebay_motors', '14', 'https://www.ebay.com/itm/14', 5000, now() - interval '1 day', 'active', NULL, '{"withdrawn_at": "2026-12-01"}'),
  (public.car(15), 'ebay_motors', '15', 'https://www.ebay.com/itm/15', 5000, now() - interval '1 day', 'active', NULL, '{}'),
  -- 16 sold, with a close that is still ahead: the day is the last sighting
  (public.car(16), 'ebay_motors', '16', 'https://www.ebay.com/itm/16', 5000, now() - interval '3 days', 'sold', now() + interval '3 days', '{}'),
  -- 17 a stated end that has passed since the last sighting
  (public.car(17), 'ebay_motors', '17', 'https://www.ebay.com/itm/17', 5000, now() - interval '3 days', 'active', NULL, jsonb_build_object('listing_ends_at', public.ago(24)));
UPDATE public.vehicle_events SET identity_check = 'mismatch' WHERE vehicle_id = public.car(15);

CREATE FUNCTION public.head(k int, change jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE h jsonb := '{"kind": "masthead", "priceLabel": "Asking", "price": {"value": 5000, "unit": "USD", "trust": 0.5, "observed_at": null,
  "source": {"kind": "listing", "method": "ask", "label": "EBAY MOTORS", "url": "https://ebay.com/itm/2"}}}'::jsonb || change;
BEGIN
  PERFORM set_config('t.head', h::text, true);
  RETURN public.vehicle_profile_read(public.car(k))#>'{sections,0}';
END $$;
SET ROLE anon;
DO $$ DECLARE h jsonb; k int; BEGIN
  h := public.head(1);
  ASSERT h->>'priceLabel' = 'Asking' AND NOT h->'price' ? 'qualification' AND h#>>'{header_form,status}' = 'seen', 'an ad that is up: ' || h::text;
  ASSERT h->'header_form' = jsonb_build_object('kind', 'classified_ask', 'method', 'ad_ask_v1', 'vehicle_id', public.car(1), 'site', 'facebook_marketplace',
    'event_id', (SELECT id FROM public.vehicle_events WHERE vehicle_id = public.car(1)), 'url', 'https://www.facebook.com/marketplace/item/1',
    'checked_at', h#>'{price,observed_at}', 'status', 'seen'), 'the form names its ad: ' || h::text;
  ASSERT (h#>>'{price,observed_at}')::timestamptz = public.ago(1)::timestamptz AND h#>>'{price,observed_at}' LIKE '%+00:00', 'the sighting dates the amount: ' || h::text;
  ASSERT h#>'{price,source}' = '{"kind": "listing", "method": "ask", "label": "FACEBOOK MARKETPLACE", "url": "https://www.facebook.com/marketplace/item/1"}',
    'the price opens the ad that states it: ' || h::text;

  h := public.head(2);
  ASSERT h->>'priceLabel' = 'Last ask' AND h#>>'{header_form,status}' = 'unseen' AND (h#>>'{header_form,checked_at}')::timestamptz = public.ago(1032)::timestamptz
    AND h#>'{price,observed_at}' = h#>'{header_form,checked_at}', 'not seen for longer than its site''s ads last: ' || h::text;
  ASSERT h#>'{price,qualification}' = '{"role": "Last observed ask", "limitation": "The ad has not been seen since. Sale outcome unknown."}' AND h#>>'{price,value}' = '5000',
    'and what that says of a sale: ' || h::text;
  ASSERT h#>>'{price,source,url}' = 'https://ebay.com/itm/2', 'the header''s own link stays when it opens this ad: ' || h::text;
  ASSERT public.head(2, '{"priceLabel": "Asking · currency unrecorded"}')->>'priceLabel' = 'Last ask · currency unrecorded', 'an unrecorded currency stays said';

  h := public.head(3);
  ASSERT h->>'priceLabel' = 'Last ask' AND h#>>'{header_form,status}' = 'ended' AND (h#>>'{header_form,checked_at}')::timestamptz = now() - interval '100 days'
    AND h#>>'{price,observed_at}' IS NULL AND h#>>'{price,qualification,limitation}' = 'The ad has ended. Sale outcome unknown.', 'an ad that ended: ' || h::text;

  h := public.head(4);
  ASSERT h->>'priceLabel' = 'Asking' AND (h#>>'{price,observed_at}')::timestamptz = public.ago(2)::timestamptz
    AND h#>>'{price,source,url}' = 'https://www.craigslist.org/view/d/x/4' AND h#>>'{price,source,label}' = 'CRAIGSLIST', 'a search card: ' || h::text;
  h := public.head(4, '{"price": {"value": 5000, "unit": "", "source": {"kind": "listing", "method": "ask", "label": "CRAIGSLIST", "url": null}}}');
  ASSERT h#>>'{price,source,url}' = 'https://www.craigslist.org/view/d/x/4', 'a header without a link gets the ad''s: ' || h::text;
  ASSERT public.head(5)->>'priceLabel' = 'Last ask' AND (public.head(5)#>>'{header_form,checked_at}')::timestamptz = public.ago(80)::timestamptz, 'a card not seen again';

  h := public.head(8);
  ASSERT h->>'priceLabel' = 'Asking' AND h#>>'{header_form,url}' = 'https://www.ebay.com/itm/88', 'the ad that is up speaks, not the one that ended: ' || h::text;
  h := public.head(9);
  ASSERT h->>'priceLabel' = 'Last ask' AND (h#>>'{header_form,checked_at}')::timestamptz = now() - interval '40 days' AND h#>>'{price,observed_at}' IS NULL,
    'a refused visit is no sighting, and a visit to a post does not date its amount: ' || h::text;
  ASSERT public.head(11)->>'priceLabel' = 'Last ask', 'a live ad without a price does not keep an old amount current';
  h := public.head(16);
  ASSERT h#>>'{header_form,status}' = 'ended' AND (h#>>'{header_form,checked_at}')::timestamptz = now() - interval '3 days', 'an end that is still ahead is no end day: ' || h::text;
  ASSERT public.head(17)->>'priceLabel' = 'Last ask', 'past its stated end and not seen since';

  -- 6 a live ad asks another amount, 7 no ad at this amount, 12 to 15 no ad that counts, 18 no ad at all: as it was
  FOREACH k IN ARRAY ARRAY[6, 7, 12, 13, 14, 15, 18] LOOP
    ASSERT public.head(k) = current_setting('t.head')::jsonb, 'as it was, car ' || k;
  END LOOP;
  -- Another claim keeps its place.
  FOR h IN SELECT c::jsonb FROM (VALUES ('{"header_form": {"kind": "classified_ask"}}'), ('{"listing": {"status": "live"}}'), ('{"priceLabel": "High bid"}'),
      ('{"price": {"value": 5000, "source": {"kind": "listing", "method": "sold"}}}'), ('{"price": {"value": 5000, "source": {"kind": "observation", "method": "ask"}}}'),
      ('{"price": {"value": 5000, "qualification": {"role": "x"}, "source": {"kind": "listing", "method": "ask"}}}'),
      ('{"price": {"value": 5000, "reported_agreement": {}, "source": {"kind": "listing", "method": "ask"}}}'), ('{"kind": "strip"}'), ('{"price": null}')) t(c) LOOP
    ASSERT public.head(2, h) = current_setting('t.head')::jsonb, 'keeps its place: ' || h::text;
  END LOOP;
END $$;
-- The state is the board's: an ad is seen while classified_ask_live_until is ahead, on the clocks as they stand (no refused visit here).
DO $$ BEGIN
  ASSERT (SELECT count(*) = 14 AND bool_and((a.state = 'seen') = (a.state <> 'ended' AND public.classified_ask_live_until(
      public.classified_listing_seen_at(e.extraction_method, e.metadata, e.extracted_at, e.created_at), e.metadata, s.live_hours) > now()))
    FROM public.vehicle_ask_ads((SELECT array_agg(v.id) FROM public.vehicles v)) a JOIN public.vehicle_events e ON e.id = a.event_id
    JOIN public.classified_ask_sources s ON s.source_platform = a.site WHERE e.vehicle_id <> public.car(9)), 'one rule for the board and the page';
END $$;
RESET ROLE;
COMMIT;

\ir ../rollbacks/20261231235957_an_ask_is_current_while_its_ad_is_up_down.sql
\ir ../rollbacks/20261231235957_an_ask_is_current_while_its_ad_is_up_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) = (SELECT d FROM was), 'the undo restores the text';
  ASSERT to_regprocedure('public.vehicle_ask_ads(uuid[])') IS NULL AND to_regprocedure('public.vehicle_ad_ask_claim(uuid,jsonb)') IS NULL, 'undone';
END $$;
