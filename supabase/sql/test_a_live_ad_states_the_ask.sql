-- Disposable PostgreSQL 17 contract of 20261231235958_a_live_ad_states_the_ask, on the real text of vehicle_price_facts: which ad states a
-- car's asking price, whether the offer is up, and that the price facts, the header and the live board say one thing. Synthetic rows only.
\set ON_ERROR_STOP on
\ir test_an_ad_states_its_currency.sql
\ir ../migrations/20261231235940_an_ad_states_its_currency.sql

-- The live board's own two functions, from the files that define them.
\set seen_at `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_listing_seen_at/,/^\$fn\$;/p' supabase/migrations/20261201125000_classified_listing_seen_at_index.sql`
:seen_at
\set live_until `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_live_until/,/^\$function\$;/p' supabase/migrations/20261203194100_craigslist_search_card_asks.sql`
:live_until
-- How long an ad of each site lasts, as measured. test.live_hours sets one length for all.
CREATE OR REPLACE VIEW classified_ask_sources WITH (security_invoker = true) AS
  SELECT s.source_platform, true AS admitted, s.observation_source_id, coalesce(nullif(current_setting('test.live_hours', true), '')::int, s.hours) AS live_hours
  FROM (VALUES ('craigslist', md5('publisher')::uuid, 770), ('facebook_marketplace', md5('marketplace')::uuid, 31), ('ebay_motors', md5('ebay')::uuid, 187))
    s(source_platform, observation_source_id, hours);
CREATE TABLE done_checks (key text PRIMARY KEY, expectation text NOT NULL CHECK (length(expectation) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0), said_done_in text NOT NULL,
  stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30), closed_at timestamptz, closed_reason text CHECK (length(closed_reason) >= 20));

-- The first and last lines of the live function were put in outside this repository (20261224235630 names it among the unrecorded), so the
-- chain above lacks them. With them the text under test is production's, to the letter.
CREATE FUNCTION vehicle_sale_price_untrusted_read_batch(p_vehicle_ids uuid[]) RETURNS TABLE (vehicle_id uuid) LANGUAGE sql STABLE AS $$
  SELECT x FROM unnest(p_vehicle_ids) x WHERE public.vehicle_sale_price_untrusted_read(x) $$;
DO $shape$
DECLARE
  body text := pg_get_functiondef('public.vehicle_price_facts(uuid[])'::regprocedure);
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES (1, $was$ LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           CASE WHEN public.vehicle_sale_price_untrusted_read(v.id) THEN NULL ELSE coalesce(v.sale_price_usd, v.sale_price) END AS sale_price, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
$was$, $live$ LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v_raw AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           v.sale_price AS raw_sale_price, v.sale_price_usd, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
  untrusted AS MATERIALIZED (
    SELECT u.vehicle_id
    FROM public.vehicle_sale_price_untrusted_read_batch(
      coalesce((SELECT array_agg(r.id) FROM v_raw r WHERE r.raw_sale_price IS NOT NULL), '{}'::uuid[])
    ) u
  ),
  v AS MATERIALIZED (
    SELECT r.id, r.is_public, r.sale_status, r.auction_outcome, r.reserve_status,
           CASE WHEN u.vehicle_id IS NOT NULL THEN NULL ELSE coalesce(r.sale_price_usd, r.raw_sale_price) END AS sale_price,
           r.bat_sold_price, r.sold_price, r.winning_bid, r.high_bid,
           r.asking_price, r.is_for_sale, r.discovery_url, r.sale_date, r.bat_sale_date, r.listing_updated_at, r.listing_posted_at,
           r.nuke_estimate, r.nuke_estimate_confidence, r.valuation_calculated_at,
           r.canonical_outcome, r.canonical_platform, r.source_url, r.basis, r.auction_end_date
    FROM v_raw r
    LEFT JOIN untrusted u ON u.vehicle_id = r.id
  ),
$live$),
    (2, $was$  FROM f;
$function$$was$, $live$  FROM f;
END;
$function$$live$)) x(n, was, is_live) ORDER BY n LOOP
    ASSERT cardinality(string_to_array(body, r.was)) = 2, 'the chain''s text changed, part ' || r.n;
    body := replace(body, r.was, r.is_live);
  END LOOP;
  EXECUTE body;
  ASSERT (SELECT md5(prosrc) = '690430455e033397e5cacef96aeff8d5' FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure), 'production''s text on 2026-12-31';
END $shape$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
\ir ../migrations/20261231235957_an_ask_is_current_while_its_ad_is_up.sql

-- A car whose row asks 5000 at item 1, and an ad: number, amount, hours since it was first and last seen.
CREATE FUNCTION ago(hours numeric) RETURNS text LANGUAGE sql STABLE AS $$ SELECT to_char(now() - hours * interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') $$;
CREATE FUNCTION ad(k int, amount numeric, first numeric, checked numeric, more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('id', md5('ad ' || k)::uuid, 'vehicle_id', md5('ask car')::uuid, 'event_type', 'listing', 'event_status', 'active',
    'source_platform', 'ebay_motors', 'source_listing_id', (100000000000 + k)::text, 'source_url', 'https://www.ebay.com/itm/' || (100000000000 + k),
    'current_price', amount, 'currency_code', 'USD', 'created_at', ago(first),
    'metadata', jsonb_build_object('source_observed_at', ago(first), 'last_checked_at', ago(checked))) || more $$;
CREATE FUNCTION asked(row_says jsonb, VARIADIC ads jsonb[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('vehicle', jsonb_build_object('id', md5('ask car')::uuid, 'is_public', true, 'is_for_sale', true, 'sale_status', 'available',
    'canonical_platform', 'ebay-motors', 'listing_url', 'https://ebay.com/itm/100000000001', 'asking_price', 5000) || row_says, 'events', to_jsonb(ads)) $$;
-- Both readers in one line: kind, amount and state of the offer | the header's word, amount and what became of its ad.
CREATE FUNCTION told(answer jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT concat_ws(' ', coalesce(answer#>>'{fact,price_kind}', 'none'), answer#>>'{fact,price_amount}',
      CASE answer#>>'{fact,price_live}' WHEN 'true' THEN 'up' WHEN 'false' THEN 'past' ELSE 'unknown' END, '|',
    coalesce(answer#>>'{head,priceLabel}', 'blank'), answer#>>'{head,price,value}', answer#>>'{head,header_form,status}') $$;
-- The row's own ad has not been seen for 1100 hours, a newer one was seen two hours ago.
CREATE FUNCTION old_ad(more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT ad(1, 5000, 1200, 1100, more) $$;
CREATE FUNCTION new_ad(more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT ad(2, 4500, 30, 2, more) $$;

CREATE TEMP VIEW cases(name, doc, was, now_says) AS VALUES
  ('the newer ad is up', asked('{}', old_ad(), new_ad()), 'ask 5000 past | Asking 5000', 'ask 4500 up | Asking 4500 seen'),
  ('two are up: the one first seen last', asked('{}', ad(1, 5000, 100, 1), ad(2, 4500, 50, 20)), 'ask 5000 past | Asking 5000 seen', 'ask 4500 up | Asking 4500 seen'),
  ('the newer ad asks the same', asked('{}', old_ad(), new_ad('{"current_price": 5000}')), 'ask 5000 past | Asking 5000 seen', 'ask 5000 up | Asking 5000 seen'),
  ('no ad is up', asked('{}', old_ad()), 'ask 5000 past | Last ask 5000 unseen', 'ask 5000 past | Last ask 5000 unseen'),
  ('the ad ended', asked('{}', old_ad(jsonb_build_object('event_status', 'ended', 'ended_at', ago(50)))), 'ask 5000 past | Last ask 5000 ended', 'ask 5000 past | Last ask 5000 ended'),
  ('no ad on file, quoted three days ago', asked(jsonb_build_object('listing_updated_at', ago(72))), 'ask 5000 past | Asking 5000', 'ask 5000 up | Asking 5000'),
  ('no ad on file, quoted a month ago', asked(jsonb_build_object('listing_updated_at', ago(720))), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('no ad on file, no day', asked('{}'), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('an older ad asks something else', asked('{}', ad(3, 4800, 900, 800)), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('a person holds the car', asked(jsonb_build_object('user_id', md5('person')::uuid), new_ad()), 'ask 5000 past | Asking 5000', 'ask 5000 unknown | Asking 5000'),
  ('a person holds the car, their ad is down', asked(jsonb_build_object('uploaded_by', md5('person')::uuid), old_ad(), new_ad()), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000 unseen'),
  ('a person holds the car and asks nothing', asked(jsonb_build_object('owner_id', md5('person')::uuid, 'asking_price', NULL), old_ad()), 'none past | blank', 'none past | blank'),
  ('offered again after its auction', asked(jsonb_build_object('sale_status', 'not_sold', 'high_bid', 3000, 'auction_end_date', left(ago(240), 10)), new_ad()), 'bid 3000 past', 'ask 4500 up'),
  ('an ad last seen before the auction ended', asked(jsonb_build_object('sale_status', 'not_sold', 'high_bid', 3000, 'auction_end_date', left(ago(24), 10)), ad(2, 4500, 100, 72)), 'bid 3000 past', 'bid 3000 past'),
  ('an auction still ahead', asked(jsonb_build_object('auction_end_date', left(ago(-240), 10)), new_ad()), 'ask 5000 past | Asking 5000', 'ask 4500 up | Asking 4500 seen'),
  ('at auction now', asked('{"sale_status": "auction_live", "high_bid": 3000}', new_ad()), 'bid 3000 up', 'bid 3000 up'),
  ('sold', asked('{"sale_status": "sold", "sale_price": 7000, "sale_date": "2026-05-01"}', new_ad()), 'sold 7000 past', 'sold 7000 past'),
  ('blank: the last ask', asked('{"asking_price": null}', old_ad(jsonb_build_object('event_status', 'ended', 'ended_at', ago(50)))), 'none past | blank', 'none past | Last ask 5000 ended'),
  ('blank: the ad last seen, not the first', asked('{"asking_price": null}', old_ad(), ad(3, 4800, 900, 800)), 'none past | blank', 'none past | Last ask 4800 unseen'),
  ('blank: no currency', asked('{"asking_price": null}', old_ad('{"currency_code": null}')), 'none past | blank', 'none past | Last ask · currency unrecorded 5000 unseen'),
  ('blank: no ad states a price', asked('{"asking_price": null}', old_ad('{"current_price": null}')), 'none past | blank', 'none past | blank'),
  ('blank: an ad is up', asked('{"asking_price": null}', old_ad(), new_ad()), 'none past | blank', 'ask 4500 up | Asking 4500 seen'),
  ('an ad of another car', asked('{}', new_ad('{"identity_check": "mismatch"}')), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('a copy of an ad', asked('{}', new_ad(jsonb_build_object('duplicate_of_event_id', md5('ad 9')::uuid))), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('a site the board does not take', asked('{}', new_ad('{"source_platform": "forum"}')), 'ask 5000 past | Asking 5000', 'ask 5000 past | Last ask 5000'),
  ('a live post without a price', asked('{}', old_ad(), new_ad('{"current_price": null}')), 'ask 5000 past | Last ask 5000 unseen', 'ask 5000 past | Last ask 5000 unseen'),
  ('a Craigslist post, its currency unrecorded', asked('{}', old_ad(), new_ad('{"source_platform": "craigslist", "source_url": "https://www.craigslist.org/view/d/x/2", "source_listing_id": "2", "currency_code": null}')),
    'ask 5000 past | Asking 5000', 'ask 4500 up | Asking · currency unrecorded 4500 seen');

-- What the earlier contracts read, before and after. Their ads are of February 2026: at 20000 hours they are up, at 1 hour they are not.
CREATE FUNCTION earlier(which text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT CASE which WHEN 'ebay' THEN opening_fixture(false) WHEN 'second item' THEN previous_item_fixture() ELSE ad_case(which) END $$;
CREATE TEMP TABLE before_read(which text, hours int, answer jsonb, PRIMARY KEY (which, hours));
CREATE TEMP TABLE texts AS SELECT p.oid::regprocedure::text AS name, pg_get_functiondef(p.oid) AS def, to_jsonb(p) - 'prosrc' - 'oid' AS settings,
  obj_description(p.oid) AS says FROM pg_proc p WHERE p.oid IN ('vehicle_price_facts(uuid[])'::regprocedure, 'vehicle_profile_read(uuid)'::regprocedure,
  'vehicle_ask_ads(uuid[])'::regprocedure, 'vehicle_ad_ask_claim(uuid,jsonb)'::regprocedure);
CREATE TEMP TABLE sales AS SELECT * FROM fixture_read;
GRANT SELECT ON cases TO anon; GRANT SELECT, INSERT ON before_read TO anon;

SET ROLE anon;
DO $$ DECLARE c record; which text; h int; doc jsonb; says text; BEGIN
  FOR c IN SELECT * FROM cases LOOP
    says := told(reading(c.doc));
    ASSERT split_part(says, CASE WHEN c.was LIKE '%|%' THEN E'\n' ELSE ' |' END, 1) = c.was, format('before, %s: %s', c.name, says);
  END LOOP;
  FOREACH h IN ARRAY ARRAY[20000, 1] LOOP
    PERFORM set_config('test.live_hours', h::text, true);
    FOREACH which IN ARRAY ARRAY['page','page again','page checked','page gone','page gone lower','card','card again','card lower','marketplace','marketplace lower','ebay','second item'] LOOP
      -- The board drops an ad when its hours are over.
      doc := CASE h WHEN 1 THEN earlier(which) - 'board' ELSE earlier(which) END;
      INSERT INTO before_read VALUES (which, h, reading(doc));
    END LOOP;
  END LOOP;
END $$;
RESET ROLE;

\ir ../migrations/20261231235958_a_live_ad_states_the_ask.sql
\ir ../migrations/20261231235958_a_live_ad_states_the_ask.sql

SET ROLE anon;
DO $$ DECLARE c record; b record; doc jsonb; told_now jsonb; says text; f jsonb; h jsonb; n int := 0; BEGIN
  FOR c IN SELECT * FROM cases LOOP
    told_now := reading(c.doc); says := told(told_now);
    ASSERT split_part(says, CASE WHEN c.now_says LIKE '%|%' THEN E'\n' ELSE ' |' END, 1) = c.now_says, format('%s: %s', c.name, says);
    f := told_now->'fact'; h := told_now->'head';
    -- One word for one state: "Asking" while the offer is up or only its holder can say, "Last ask" when it is not.
    IF f->>'price_kind' = 'ask' THEN
      ASSERT (h->>'priceLabel' LIKE 'Last ask%') = (f->'price_live' = 'false') AND h->'price'->'value' = f->'price_amount', format('%s: page and facts differ, %s', c.name, told_now);
      ASSERT (f->>'outcome' = 'for_sale') = (f->'price_live' IS DISTINCT FROM 'false'), format('%s: a past ask is no offer, %s', c.name, f);
    END IF;
    n := n + 1;
  END LOOP;
  ASSERT n = 27, n::text;

  -- The ad states its amount, day, site and link together; nothing of the older ad stays on them.
  told_now := reading(asked(jsonb_build_object('listing_updated_at', ago(700), 'canonical_platform', 'craigslist'), old_ad(), new_ad()));
  f := told_now->'fact';
  ASSERT f @> jsonb_build_object('price_amount', 4500, 'ask_amount', 4500, 'platform', 'ebay_motors', 'source_url', 'https://www.ebay.com/itm/100000000002', 'outcome', 'for_sale')
    AND (f->>'price_as_of')::timestamptz = ago(2)::timestamptz AND f->'ask_as_of' = f->'price_as_of', 'the ad that is up: ' || f::text;
  ASSERT told_now#>>'{head,header_form,event_id}' = md5('ad 2')::uuid::text AND told_now#>>'{head,price,source,url}' = f->>'source_url'
    AND (told_now#>>'{head,price,observed_at}')::timestamptz = ago(2)::timestamptz AND told_now#>>'{head,price,unit}' = 'USD', 'and the header opens it: ' || (told_now->'head')::text;
  -- A visit to a Craigslist post says that it is up, not what it asks: the amount has no day, and none is borrowed.
  f := reading(asked(jsonb_build_object('listing_updated_at', ago(700)), new_ad('{"source_platform": "craigslist", "source_url": "https://www.craigslist.org/view/d/x/2", "source_listing_id": "2"}')))->'fact';
  ASSERT f->>'price_amount' = '4500' AND f->'price_as_of' = 'null' AND f->'ask_as_of' = 'null' AND f->>'platform' = 'craigslist', 'an amount without a day: ' || f::text;
  -- The row's own ad: its link stays the row's.
  f := reading(asked('{}', ad(1, 5000, 30, 2)))->'fact';
  ASSERT f->>'source_url' = 'https://ebay.com/itm/100000000001' AND f->'price_live' = 'true', 'the row''s own ad: ' || f::text;

  -- A header without a price.
  h := reading(asked('{"asking_price": null}', old_ad(jsonb_build_object('event_status', 'ended', 'ended_at', ago(50)))))->'head';
  ASSERT h->'price' = jsonb_build_object('value', 5000, 'unit', 'USD', 'trust', 0.5, 'observed_at', NULL,
      'source', jsonb_build_object('kind', 'listing', 'method', 'ask', 'url', 'https://www.ebay.com/itm/100000000001', 'label', 'EBAY MOTORS'),
      'qualification', '{"role": "Last observed ask", "limitation": "The ad has ended. Sale outcome unknown."}'::jsonb)
    AND (h#>>'{header_form,checked_at}')::timestamptz = ago(50)::timestamptz, 'the whole claim of a last ask: ' || h::text;
  h := reading(asked('{"asking_price": null}', old_ad('{"currency_code": null}')))->'head';
  ASSERT h#>>'{price,unit}' = '' AND (h#>>'{price,observed_at}')::timestamptz = ago(1100)::timestamptz, 'a unit nobody stated stays unstated: ' || h::text;
  h := reading(asked('{}'))->'head';
  ASSERT h->'price'->'qualification' = '{"role": "Last observed ask", "limitation": "No ad on file states this price now. Sale outcome unknown."}'
    AND h->'header_form' = 'null' AND h#>>'{price,source,url}' = 'https://ebay.com/itm/100000000001', 'a price no ad on file states: ' || h::text;

  -- The earlier contracts' cars.
  FOR b IN SELECT * FROM before_read LOOP
    PERFORM set_config('test.live_hours', b.hours::text, true);
    doc := CASE b.hours WHEN 1 THEN earlier(b.which) - 'board' ELSE earlier(b.which) END;
    told_now := reading(doc); f := told_now->'fact'; h := told_now->'head';
    ASSERT f->>'price_kind' IS DISTINCT FROM 'ask' OR (h->>'priceLabel' LIKE 'Last ask%') = (f->'price_live' = 'false'), format('%s at %s hours: %s', b.which, b.hours, told_now);
    CONTINUE WHEN b.which = 'second item' AND b.hours = 20000;
    ASSERT f - ARRAY['price_live', 'outcome'] = (b.answer->'fact') - ARRAY['price_live', 'outcome'], format('%s at %s hours, the facts: %s was %s', b.which, b.hours, f, b.answer->'fact');
    -- The eBay fixture dates its sighting an hour before now, and now has moved between the two readings.
    ASSERT CASE b.which WHEN 'ebay' THEN h #- '{price,observed_at}' #- '{header_form,checked_at}' = (b.answer->'head') #- '{price,observed_at}' #- '{header_form,checked_at}'
        ELSE h = b.answer->'head' END OR b.answer#>>'{head,price}' IS NULL AND h->>'priceLabel' LIKE 'Last ask%',
      format('%s at %s hours, the header: %s was %s', b.which, b.hours, h, b.answer->'head');
  END LOOP;
  -- The rule this reverses: the first item ended and took its price along, and the second item was context only. While that one is up it
  -- states the price, and after that it is what was asked last.
  PERFORM set_config('test.live_hours', '20000', true);
  told_now := reading(earlier('second item'));
  ASSERT told(told_now) = 'ask 8200 up | Asking 8200 seen' AND told_now#>>'{fact,source_url}' = 'https://www.ebay.com/itm/912345678902'
    AND (SELECT told(answer) FROM before_read WHERE which = 'second item' AND hours = 20000) = 'none past | blank', 'the second item: ' || told_now::text;
  PERFORM set_config('test.live_hours', '1', true);
  ASSERT told(reading(earlier('second item'))) = 'none past | Last ask · currency unrecorded 8200 unseen', 'the second item, no longer up: ' || reading(earlier('second item'))::text;
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT EXISTS ((TABLE sales EXCEPT ALL TABLE fixture_read) UNION ALL (TABLE fixture_read EXCEPT ALL TABLE sales)), 'recorded sales';
  ASSERT (SELECT count(*) = 2 AND bool_and(to_jsonb(p) - 'prosrc' - 'oid' = t.settings AND pg_get_functiondef(p.oid) <> t.def) FROM texts t JOIN pg_proc p ON p.oid = to_regprocedure(t.name)
    WHERE t.name IN ('vehicle_price_facts(uuid[])', 'vehicle_profile_read(uuid)')), 'the two readers keep their settings and rights';
  ASSERT (SELECT bool_and(has_function_privilege(r, f, 'execute')) FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r,
    unnest(ARRAY['vehicle_ask_ads(uuid[])', 'ask_is_up(boolean,timestamptz,boolean)', 'vehicle_ad_ask_claim(uuid,jsonb)']) f), 'who may ask';
  ASSERT ask_is_up(true, NULL, true) AND ask_is_up(false, now(), false) IS FALSE AND ask_is_up(NULL, now() - interval '167 hours', false)
    AND ask_is_up(NULL, now() - interval '169 hours', false) IS FALSE AND ask_is_up(NULL, NULL, false) IS FALSE AND ask_is_up(NULL, now(), true) IS NULL, 'the rule by itself';
END $$;

-- The daily count, with the car drawn for certain: agreeing, disagreeing, and an ad written since the board last read it.
DO $$ DECLARE q text; r record; board jsonb := jsonb_build_object('vehicle_id', md5('ask car')::uuid, 'event_id', md5('ad 2')::uuid, 'source_platform', 'ebay_motors',
    'current_price', 4500, 'live_until', now() + interval '1 day', 'folded_at', now() - interval '10 minutes'); BEGIN
  SELECT replace(count_sql, 'gen_random_uuid()', quote_literal('00000000-0000-0000-0000-000000000000') || '::uuid') INTO STRICT q FROM done_checks WHERE key = 'ask-same-on-page-and-board' AND closed_at IS NULL;
  PERFORM fixture_apply(asked('{}', old_ad(), new_ad()) || jsonb_build_object('board', board));
  EXECUTE q INTO r; ASSERT r.left_n = 0 AND r.of_n = 1, 'the board and the page agree: ' || r::text;
  PERFORM fixture_apply(asked('{}', old_ad(), new_ad()) || jsonb_build_object('board', board || '{"current_price": 5000}'));
  EXECUTE q INTO r; ASSERT r.left_n = 1 AND r.of_n = 1, 'they do not: ' || r::text;
  PERFORM fixture_apply(asked('{}', old_ad(), new_ad(jsonb_build_object('updated_at', ago(0.1)))) || jsonb_build_object('board', board || '{"current_price": 5000}'));
  EXECUTE q INTO r; ASSERT r.of_n = 0, 'the board has not read it yet: ' || r::text;
END $$;

\ir ../rollbacks/20261231235958_a_live_ad_states_the_ask_down.sql
\ir ../rollbacks/20261231235958_a_live_ad_states_the_ask_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) = 4 AND bool_and(pg_get_functiondef(p.oid) = t.def AND to_jsonb(p) - 'prosrc' - 'oid' = t.settings) FROM texts t JOIN pg_proc p ON p.oid = to_regprocedure(t.name)), 'the undo restores the four texts';
  ASSERT (SELECT bool_and(obj_description(to_regprocedure(t.name)) = t.says) FROM texts t WHERE t.name IN ('vehicle_ask_ads(uuid[])', 'vehicle_ad_ask_claim(uuid,jsonb)')), 'and what they say';
  ASSERT to_regprocedure('ask_is_up(boolean,timestamptz,boolean)') IS NULL AND (SELECT closed_at IS NOT NULL FROM done_checks WHERE key = 'ask-same-on-page-and-board'), 'undone';
END $$;
SELECT 'a live ad states the ask: 27 cars, 12 earlier ones at two lifetimes, the daily count and the undo' AS result;
