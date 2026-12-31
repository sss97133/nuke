-- Disposable PostgreSQL 17 contract of 20270101034500_a_facebook_ad_is_priced_where_it_is_listed, on the page reader's own chain: an ad that
-- states no currency has that of the US town it is listed in, on both of the reader's paths; no other ad's answer moves. Synthetic rows only.
\set ON_ERROR_STOP on
\ir test_a_sold_ad_says_so_on_its_page.sql

-- The rule table, its reader and the listings, from the files that define them. As in production, a visitor may read neither table.
\set rules `sed -n '/^create table if not exists public.event_currency_rules (/,/^alter table public.event_currency_rules enable row level security;/p' supabase/migrations/20261026111000_event_currency_rules.sql; sed -n '/^alter table public.event_currency_rules add column/,/^alter table public.event_currency_rules add constraint .*;$/p' supabase/migrations/20261026120000_event_currency_rules_url_match.sql`
:rules
ALTER TABLE event_currency_rules ADD source_kind text CHECK (source_kind IN ('primary', 'registry', 'secondary'));
CREATE TABLE platform_fee_schedule (platform text, role text, currency text);
\set reader `sed -n '/^CREATE FUNCTION public.house_sale_currency(/,/^\$\$;/p' supabase/migrations/20261231095400_event_sale_currency.sql`
:reader
\set states `sed -n '/^CREATE FUNCTION public.us_state_code(/,/^GRANT EXECUTE ON FUNCTION public.us_state_code/p' supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql`
:states
INSERT INTO event_currency_rules (source_platform, match_on, venue_pattern, currency_code, scope_note, source_url, source_quote, cited_on)
VALUES ('broad_arrow', 'source_url', 'broadarrowauctions\.com/vehicles/po26_', 'USD', 'a rule of another site', 'x', 'x', '2026-12-31');
CREATE TABLE marketplace_listings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), facebook_id text UNIQUE, location text, url text);
ALTER TABLE marketplace_listings ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON marketplace_listings, event_currency_rules TO anon;

-- One Facebook ad a town, and the ad on a car: up since a day, read two hours ago, stating no currency unless it says so.
CREATE TABLE towns (town text, unit text);
INSERT INTO towns VALUES ('Shawnee, OK', 'USD'), ('Washington, DC', 'USD'), ('Mayagüez, PR', 'USD'), ('St. Louis, mo ', 'USD'), ('Winston-Salem,NC', 'USD'), ('Perth Amboy, NJ', 'USD'),
  ('Nogales, Son', ''), ('Tijuana, BC', ''), ('Surrey, BC', ''), ('Toronto, ON', ''), ('Morelia, Mich', ''), ('Mexico City, DF', ''), ('OK', ''), ('Shawnee', ''), ('Shawnee, OK, Mexico', ''), ('', ''), (NULL, '');
INSERT INTO marketplace_listings (facebook_id, location, url) SELECT 'town ' || coalesce(town, '-'), town, 'x' FROM towns;
GRANT SELECT ON towns TO anon;
CREATE FUNCTION in_town(p_town text, more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT ad(7, 1548, 30, 2, '{"source_platform": "facebook_marketplace", "currency_code": null, "source_url": "https://www.facebook.com/marketplace/item/7"}'
    || jsonb_build_object('source_listing_id', 'town ' || coalesce(p_town, '-')) || more) $$;
-- The car's own row asks the same on the same ad: then the price is the row's, and the page reader looks the unit up itself.
CREATE FUNCTION on_its_row(p_town text, more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT asked('{"asking_price": 1548, "canonical_platform": "facebook_marketplace", "listing_url": "https://www.facebook.com/marketplace/item/7"}', in_town(p_town, more)) $$;
CREATE FUNCTION unit(answer jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT concat_ws('|', answer#>>'{head,priceLabel}', answer#>>'{head,price,value}', answer#>>'{head,price,unit}') $$;

SET ROLE anon;
DO $$ DECLARE t record; BEGIN
  FOR t IN SELECT * FROM towns LOOP
    ASSERT unit(reading(asked('{"asking_price": null}', in_town(t.town)))) = 'Asking · currency unrecorded|1548|' AND unit(reading(on_its_row(t.town))) LIKE 'Asking · currency unrecorded|1548|',
      format('before, %s: %s, %s', t.town, unit(reading(asked('{"asking_price": null}', in_town(t.town)))), unit(reading(on_its_row(t.town))));
  END LOOP;
END $$;
RESET ROLE;

-- One transaction, so that now() is one moment: every car of the earlier contracts before and after.
CREATE TEMP TABLE readers_then AS SELECT p.oid::regprocedure AS fn, pg_get_functiondef(p.oid) AS def, p.proacl::text AS rights FROM pg_proc p WHERE p.oid IN ('vehicle_ask_ads(uuid[])'::regprocedure, 'vehicle_profile_read(uuid)'::regprocedure);
CREATE TEMP TABLE earlier_docs AS SELECT name, doc FROM cases UNION ALL SELECT name, doc FROM sold_cases;
CREATE TEMP TABLE earlier_said (name text, answer jsonb);
CREATE FUNCTION pg_temp.earlier() RETURNS TABLE (name text, answer jsonb) LANGUAGE sql AS $$ SELECT d.name, reading(d.doc) FROM earlier_docs d $$;
-- The file commits by itself, so the moment is held by the texts: each car is read with the old one and the new one in one transaction below.
\ir ../migrations/20270101034500_a_facebook_ad_is_priced_where_it_is_listed.sql
CREATE TEMP TABLE readers_now AS SELECT t.fn, pg_get_functiondef(t.fn) AS def FROM readers_then t;
BEGIN;
DO $$ DECLARE t record; n int; BEGIN
  FOR t IN SELECT def FROM readers_then LOOP EXECUTE t.def; END LOOP;
  INSERT INTO earlier_said SELECT * FROM pg_temp.earlier();
  FOR t IN SELECT def FROM readers_now LOOP EXECUTE t.def; END LOOP;
  SELECT count(*) INTO n FROM earlier_said s JOIN pg_temp.earlier() e USING (name) WHERE e.answer = s.answer;
  ASSERT n = 38 AND (SELECT count(*) = 38 FROM earlier_said), format('%s of %s earlier cars say the same: %s', n, (SELECT count(*) FROM earlier_said),
    (SELECT string_agg(s.name, ', ') FROM earlier_said s JOIN pg_temp.earlier() e USING (name) WHERE e.answer <> s.answer));
END $$;
COMMIT;

SET ROLE anon;
DO $$ DECLARE t record; label text; answer jsonb; n int := 0; BEGIN
  FOR t IN SELECT * FROM towns LOOP
    label := 'Asking' || CASE WHEN t.unit = '' THEN ' · currency unrecorded' ELSE '' END || '|1548|' || t.unit;
    answer := reading(asked('{"asking_price": null}', in_town(t.town)));
    ASSERT unit(answer) = label AND told(answer) LIKE 'ask 1548 up |%', format('%s: %s', t.town, unit(answer));
    ASSERT unit(reading(on_its_row(t.town))) = label, format('%s, on the car''s own row: %s', t.town, unit(reading(on_its_row(t.town))));
    n := n + (t.unit = 'USD')::int;
  END LOOP;
  ASSERT n = 6, n::text;
  -- What the ad states comes first. A town on another site's ad says nothing, and neither does an ad nobody listed.
  ASSERT unit(reading(asked('{"asking_price": null}', in_town('Shawnee, OK', '{"currency_code": "CAD"}')))) = 'Asking|1548|CAD', 'the record comes first: ' || unit(reading(asked('{"asking_price": null}', in_town('Shawnee, OK', '{"currency_code": "CAD"}'))));
  ASSERT unit(reading(asked('{"asking_price": null}', in_town('Nogales, Son', '{"currency_code": "USD"}')))) = 'Asking|1548|USD', 'also where the town says nothing';
  ASSERT unit(reading(asked('{"asking_price": null}', in_town('Shawnee, OK', '{"source_platform": "craigslist"}')))) = 'Asking · currency unrecorded|1548|', 'the rule is Facebook''s: ' || coalesce(unit(reading(asked('{"asking_price": null}', in_town('Shawnee, OK', '{"source_platform": "craigslist"}')))), '-');
  ASSERT unit(reading(asked('{"asking_price": null}', in_town('Nowhere, OK')))) = 'Asking · currency unrecorded|1548|', 'no listing, no town';
  -- An ad that ended keeps the unit of its last ask.
  ASSERT unit(reading(asked('{"asking_price": null}', in_town('Shawnee, OK', jsonb_build_object('event_status', 'ended', 'ended_at', ago(1)))))) = 'Last ask|1548|USD', 'ended';
  ASSERT event_ask_currency('usd', 'facebook_marketplace', 'town Shawnee, OK') IS NULL AND event_ask_currency(NULL, NULL, NULL) IS NULL, 'a code that is none is not read as none stated';
  ASSERT NOT EXISTS (SELECT FROM marketplace_listings) AND NOT EXISTS (SELECT FROM event_currency_rules), 'the visitor reads the answer, not the listing or the rules';
END $$;
RESET ROLE;

-- The readers of sales do not see the town.
DO $$ BEGIN
  ASSERT house_sale_currency('facebook_marketplace', NULL, 'https://www.facebook.com/marketplace/item/7') IS NULL, 'a sale has no town';
  ASSERT house_sale_currency('broad_arrow', NULL, 'https://broadarrowauctions.com/vehicles/po26_r0003') = 'USD', 'another site''s rule';
  ASSERT (SELECT bool_and(p.proacl::text IS NOT DISTINCT FROM t.rights) FROM readers_then t JOIN pg_proc p ON p.oid = t.fn), 'the readers'' rights are as they were';
END $$;

-- The count: one ad on the feed from a US town and two from across the borders. Without the rule the first is left.
CREATE FUNCTION left_c(OUT left_n bigint, OUT of_n bigint) LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE (SELECT count_sql FROM done_checks WHERE key = 'facebook-ads-have-a-currency') INTO left_n, of_n; END $$;
BEGIN;  -- the stand-ins hold a car for one transaction
SELECT fixture_apply(asked('{"asking_price": null}', in_town('Shawnee, OK'), in_town('Nogales, Son', jsonb_build_object('id', md5('ad 8')::uuid)), in_town('Surrey, BC', jsonb_build_object('id', md5('ad 9')::uuid))));
ALTER VIEW classified_asks_live RENAME TO board_as_the_page_reads_it;
CREATE TABLE classified_asks_live AS SELECT e.vehicle_id, e.id AS event_id, e.source_platform, now() AS folded_at FROM vehicle_events e;
DO $$ BEGIN
  ASSERT (SELECT left_n = 0 AND of_n = 3 FROM left_c()), 'the count: ' || to_jsonb(left_c())::text;
  DELETE FROM event_currency_rules WHERE source_platform = 'facebook_marketplace';
  ASSERT (SELECT left_n = 1 AND of_n = 3 FROM left_c()), 'the count without the rule: ' || to_jsonb(left_c())::text;
END $$;
ROLLBACK;

-- Twice is once. The undo, twice: the earlier texts, one rule less, a closed count.
\ir ../migrations/20270101034500_a_facebook_ad_is_priced_where_it_is_listed.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) = 2 FROM event_currency_rules) AND (SELECT bool_and(pg_get_functiondef(n.fn) = n.def) FROM readers_now n), 'a second run changes nothing';
END $$;
\ir ../rollbacks/20270101034500_a_facebook_ad_is_priced_where_it_is_listed_down.sql
\ir ../rollbacks/20270101034500_a_facebook_ad_is_priced_where_it_is_listed_down.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(pg_get_functiondef(t.fn) = t.def) FROM readers_then t), 'the earlier texts';
  ASSERT to_regprocedure('event_ask_currency(text,text,text)') IS NULL AND (SELECT count(*) = 1 FROM event_currency_rules)
    AND (SELECT closed_at IS NOT NULL FROM done_checks WHERE key = 'facebook-ads-have-a-currency'), 'nothing left behind';
END $$;
SELECT 'a Facebook ad is priced where it is listed: 17 towns on 2 paths, 38 earlier cars unmoved, 6 that must not follow the town, the count and the undo' AS result;
