-- Disposable PostgreSQL 17 contract of the words of 20270101020000_a_sold_ad_says_so, on the page reader's own chain: the header of a car whose
-- seller marked its ad sold says so and in what time, states no price for the sale, and the answer for no other car moves. Synthetic rows only.
-- What the listing and the event hold is tested in test_a_sold_ad_says_so.sql.
\set ON_ERROR_STOP on
\ir test_a_live_ad_states_the_ask.sql
\ir ../migrations/20261231235958_a_live_ad_states_the_ask.sql

-- A Facebook ad that asked 1548, listed and read as sold (or gone) this many hours ago.
CREATE FUNCTION fb(p_listed numeric, p_read numeric, p_reason text DEFAULT 'displayed_sold', more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT ad(7, 1548, 30, 1, jsonb_build_object('source_platform', 'facebook_marketplace', 'source_listing_id', '7', 'source_url', 'https://www.facebook.com/marketplace/item/7',
    'event_status', 'ended', 'ended_at', ago(p_read), 'metadata', jsonb_strip_nulls(jsonb_build_object('source', 'marketplace_listings', 'source_observed_at', ago(p_read),
      'listing_posted_at', ago(p_listed), 'removal', jsonb_build_object('reason', p_reason, 'observed_at', ago(p_read))))) || more) $$;
\set blank '''{"asking_price": null}'''
CREATE TEMP VIEW sold_cases(name, doc, now_says, limitation, sold) AS VALUES
  ('sold within a day and a half', asked(:blank, fb(30, 2)), 'none past | Last ask · marked sold 1548 ended', 'The seller marked it sold within 28 hours of listing it. What it sold for is not stated.', '28 hours'),
  ('the car''s row asks the same', asked('{"asking_price": 1548}', fb(200, 2)), 'ask 1548 past | Last ask · marked sold 1548 ended', 'The seller marked it sold within 9 days of listing it. What it sold for is not stated.', '9 days'),
  ('no currency', asked(:blank, fb(30, 2, more => '{"currency_code": null}')), 'none past | Last ask · marked sold · currency unrecorded 1548 ended', 'The seller marked it sold within 28 hours of listing it. What it sold for is not stated.', '28 hours'),
  ('listed at a time nobody knows', asked(:blank, fb(NULL, 2)), 'none past | Last ask · marked sold 1548 ended', 'The seller marked it sold. What it sold for is not stated.', ''),
  ('listed half a year before', asked(:blank, fb(4400, 2)), 'none past | Last ask · marked sold 1548 ended', 'The seller marked it sold. What it sold for is not stated.', ''),
  -- What nobody marked sold.
  ('gone', asked(:blank, fb(30, 2, 'revisit_unavailable')), 'none past | Last ask 1548 ended', 'The ad has ended. Sale outcome unknown.', NULL),
  ('found gone by a sweep', asked(:blank, fb(30, 2, 'disappeared')), 'none past | Last ask 1548 ended', 'The ad has ended. Sale outcome unknown.', NULL),
  ('up again since', asked(:blank, fb(30, 2, more => '{"event_status": "active", "ended_at": null}')), 'ask 1548 up | Asking 1548 seen', NULL, NULL),
  ('another ad of the car is up', asked('{}', fb(30, 2), new_ad()), 'ask 4500 up | Asking 4500 seen', NULL, NULL),
  ('another ad of the car ended later', asked(:blank, fb(30, 2), old_ad(jsonb_build_object('event_status', 'ended', 'ended_at', ago(1)))), 'none past | Last ask 5000 ended', 'The ad has ended. Sale outcome unknown.', NULL),
  ('its sale is on record', asked('{"sale_status": "sold", "sale_price": 7000, "sale_date": "2026-05-01"}', fb(30, 2)), 'sold 7000 past', NULL, NULL);
GRANT SELECT ON sold_cases TO anon;

-- One transaction, so that now() is one moment: every earlier car before and after the words change.
BEGIN;
CREATE TEMP TABLE earlier_cars AS SELECT c.name, c.doc, reading(c.doc) AS answer FROM cases c;
\set words `sed -n '/^CREATE OR REPLACE FUNCTION public.ad_marked_sold(/,/^GRANT EXECUTE ON FUNCTION public.ad_marked_sold(/p; /^CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(/,/^\$function\$;/p' supabase/migrations/20270101020000_a_sold_ad_says_so.sql`
:words
DO $$ DECLARE c record; answer jsonb; n int := 0; BEGIN
  FOR c IN SELECT * FROM earlier_cars LOOP
    answer := reading(c.doc); n := n + 1;
    ASSERT answer = c.answer, format('%s: %s was %s', c.name, answer, c.answer);
  END LOOP;
  ASSERT n = 27, n::text;
END $$;
COMMIT;

SET ROLE anon;
DO $$ DECLARE c record; answer jsonb; says text; head jsonb; n int := 0; BEGIN
  FOR c IN SELECT * FROM sold_cases LOOP
    answer := reading(c.doc); says := told(answer); head := answer->'head'; n := n + 1;
    ASSERT split_part(says, CASE WHEN c.now_says LIKE '%|%' THEN E'\n' ELSE ' |' END, 1) = c.now_says, format('%s: %s', c.name, says);
    ASSERT c.now_says NOT LIKE '%|%' OR head#>>'{price,qualification,limitation}' IS NOT DISTINCT FROM c.limitation, format('%s: %s', c.name, head->'price');
    ASSERT (head#>'{header_form,sold}' IS NOT NULL) = (c.sold IS NOT NULL) AND coalesce(head#>>'{header_form,sold,within}', '') = coalesce(c.sold, ''), format('%s: %s', c.name, head->'header_form');
    -- The ask stays an ask: no sale, no sale price, in neither reader.
    ASSERT c.name = 'its sale is on record' OR (answer#>>'{fact,price_kind}' IS DISTINCT FROM 'sold' AND answer#>>'{fact,outcome}' IS DISTINCT FROM 'sold'), format('%s: %s', c.name, answer->'fact');
  END LOOP;
  ASSERT n = 11, n::text;
  head := reading(asked('{"asking_price": null}', fb(30, 2)))->'head';
  ASSERT (head#>>'{header_form,sold,by}')::timestamptz = date_trunc('milliseconds', ago(2)::timestamptz) OR (head#>>'{header_form,sold,by}')::timestamptz = ago(2)::timestamptz, 'by when it was read: ' || (head->'header_form')::text;
  ASSERT (head#>>'{header_form,sold,listed_at}')::timestamptz = ago(30)::timestamptz, 'and since when it was listed: ' || (head->'header_form')::text;
END $$;
RESET ROLE;
SELECT 'a sold ad says so on its page: 11 cars, 27 earlier ones unmoved' AS result;
