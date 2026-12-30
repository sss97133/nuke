-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231005410_auction_room_events.sql, against the real live_bid_tape (20261108181944): one event once,
-- the cursor and a late commit, contacts, who is left out, and what a visitor gets.
\ir fixtures/auction_room.sql
CREATE TABLE public.vehicle_observations (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source_id uuid, source_url text, source_identifier text,
  observed_at timestamptz, ingested_at timestamptz, kind text, structured_data jsonb, extraction_metadata jsonb, is_superseded boolean, extraction_method text);
CREATE TABLE public.live_board_houses (house text, enabled boolean, label text);
CREATE TABLE public.live_auction_sources (slug text, scraping_config jsonb, last_sync_error text);
CREATE FUNCTION public.observation_is_public(text, jsonb) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
\ir ../migrations/20261108181944_live_bid_tape_source_receipts.sql
RESET lock_timeout; RESET statement_timeout;
\ir ../migrations/20261231005410_auction_room_events.sql

CREATE FUNCTION pg_temp.car(k text) RETURNS uuid LANGUAGE sql AS $$ INSERT INTO public.vehicles (id) VALUES (md5(k)::uuid) ON CONFLICT DO NOTHING; SELECT md5(k)::uuid $$;
CREATE FUNCTION pg_temp.say(k text, n int, ago interval, kind text, words text, amount numeric DEFAULT NULL, who text DEFAULT 'someone', seller boolean DEFAULT false,
  posted interval DEFAULT NULL, url text DEFAULT NULL, plat text DEFAULT 'bat') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.auction_comments (vehicle_id, platform, source_url, posted_at, created_at, comment_type, comment_text, bid_amount, author_username, is_seller, bat_comment_id)
  VALUES (pg_temp.car(k), plat, coalesce(url, 'https://bringatrailer.com/listing/' || k), now() - coalesce(posted, ago + interval '1 second'), now() - ago, kind, words, amount, who, seller, n) $$;
CREATE FUNCTION pg_temp.tape(k text, ident text, d jsonb, ago interval, url text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations (vehicle_id, source_id, source_url, source_identifier, observed_at, ingested_at, kind, structured_data)
  VALUES (pg_temp.car(k), '00000000-0000-4000-8000-000000000099', url, ident, now() - ago - interval '1 second', now() - ago, 'bid', d) $$;
CREATE FUNCTION pg_temp.e(p_since timestamptz DEFAULT NULL, p_limit int DEFAULT 200) RETURNS TABLE (j jsonb) LANGUAGE sql AS $$
  SELECT x FROM jsonb_array_elements(public.auction_room_events(p_since, p_limit) -> 'events') WITH ORDINALITY y(x, i) ORDER BY i $$;

-- one bid in both tables, and the lot under two vehicles
SELECT pg_temp.say('one', 42, '5 minutes', 'bid', 'USD $5,000 bid placed by someone', 5000);
SELECT pg_temp.say('one-twin', 42, '5 minutes', 'bid', 'USD $5,000 bid placed by someone', 5000, url => 'https://www.bringatrailer.com/listing/one/');
SELECT pg_temp.tape('one', 'public-live:1:comment:42:a', '{"public_live_frame":{"data":{"comment":{"id":42,"bidAmount":5000}}}}', '5 minutes', 'https://bringatrailer.com/listing/one');
-- a bid only the tape has, and a polled house read twice at the same state
SELECT pg_temp.tape('one', 'public-live:1:comment:43:a', '{"public_live_frame":{"data":{"comment":{"id":43,"bidAmount":5100}}}}', '4 minutes', 'https://bringatrailer.com/listing/one');
SELECT pg_temp.tape('polled', 'collecting-cars-bid:5:42:1000', '{"amount":1000,"currency":"EUR","bid_count":42}', '3 minutes', 'https://collectingcars.com/for-sale/polled');
SELECT pg_temp.tape('polled', 'collecting-cars-bid:5:42:1000b', '{"amount":1000,"currency":"EUR","bid_count":42}', '2 minutes', 'https://collectingcars.com/for-sale/polled');
-- PCarMarket: the same bid in both tables under two ids, and a second bid half a minute later (one statement, so one clock)
SELECT pg_temp.say('pcm', NULL, '3 minutes', 'bid', 'USD $5,000 bid', 5000.00, posted => '241 seconds', url => 'https://www.pcarmarket.com/auction/pcm', plat => 'pcarmarket'),
  pg_temp.tape('pcm', 'pcarmarket-bid:1', '{"bid_id":"8c795862-0000-4000-8000-000000000001","amount":5000,"currency":"USD","clock":"source_event_time"}', '4 minutes', 'https://www.pcarmarket.com/auction/pcm'),
  pg_temp.tape('pcm', 'pcarmarket-bid:2', '{"bid_id":"8c795862-0000-4000-8000-000000000002","amount":5250,"currency":"USD","clock":"source_event_time"}', '210 seconds', 'https://www.pcarmarket.com/auction/pcm');
CREATE TEMP TABLE a AS SELECT * FROM pg_temp.e();
SELECT pg_temp.ok('one bid in two tables and under two vehicles is one event', (SELECT count(*) FROM a WHERE j ->> 'id' = 'bringatrailer.com/listing/one#42') = 1);
SELECT pg_temp.ok('the comment row wins: it knows who', (SELECT j ->> 'user' FROM a WHERE j ->> 'id' LIKE '%one#42') = 'someone');
SELECT pg_temp.ok('a bid only the tape has still lands', (SELECT (j ->> 'amount', j ->> 'currency') = ('5100', 'USD') FROM a WHERE j ->> 'id' LIKE '%one#43'));
SELECT pg_temp.ok('a polled state read twice is one event, marked polled', (SELECT count(*) = 1 AND bool_and((j ->> 'polled')::boolean) AND min(j ->> 'house') = 'Collecting Cars' AND min(j ->> 'currency') = 'EUR' FROM a WHERE j ->> 'lot' LIKE 'collectingcars%'));
SELECT pg_temp.ok('a PCarMarket bid in both tables is one event, and the next bid another', (SELECT array_agg((j ->> 'amount')::numeric ORDER BY j ->> 'at') = ARRAY[5000, 5250]::numeric[] AND count(j ->> 'user') = 1 FROM a WHERE j ->> 'url' LIKE '%pcarmarket%'));
SELECT pg_temp.ok('nothing else', (SELECT count(*) FROM a) = 5);
DROP TABLE a;

-- kinds, money, seller, contacts
SELECT pg_temp.say('two', 50, '100 seconds', 'sold', 'Sold on 12/30/26 for USD $102,000.00 to Winner', who => 'Winner');
SELECT pg_temp.say('two', 51, '99 seconds', 'bid', 'Offer €9,000', 9000);
SELECT pg_temp.say('two', 52, '98 seconds', 'bid', 'Sold $7,500', 7500);
SELECT pg_temp.say('two', 53, '97 seconds', 'seller_response', 'Call me at (702) 555-0142 or write me@example.com, VIN 9113101234', seller => true);
SELECT pg_temp.say('two', 54, '96 seconds', 'observation', repeat('a', 274) || ' 702-555-0142 and more');
SELECT pg_temp.say('two', 55, '95 seconds', 'question', 'Rust?', who => 'me@example.com');
SELECT pg_temp.say('two', 56, '94 seconds', 'bid', 'no marker', 800);
CREATE TEMP TABLE a AS SELECT split_part(j ->> 'id', '#', 2) n, j FROM pg_temp.e(now() - interval '110 seconds');
SELECT pg_temp.ok('a sale has its price and currency', (SELECT (j ->> 'kind', (j ->> 'amount')::numeric, j ->> 'currency') = ('sale', 102000, 'USD') FROM a WHERE n = '50'));
SELECT pg_temp.ok('an offer is not a bid', (SELECT j ->> 'kind' = 'comment' AND j -> 'amount' IS NULL FROM a WHERE n = '51'));
SELECT pg_temp.ok('a sale typed as a bid is a sale', (SELECT (j ->> 'kind', (j ->> 'amount')::numeric) = ('sale', 7500) FROM a WHERE n = '52'));
SELECT pg_temp.ok('phone and email are masked, the chassis number is not', (SELECT j ->> 'text' !~ '555-0142|example.com' AND j ->> 'text' ~ '9113101234' AND (j ->> 'seller')::boolean FROM a WHERE n = '53'));
SELECT pg_temp.ok('masked before it is cut', (SELECT length(j ->> 'text') = 280 AND j ->> 'text' !~ '702' FROM a WHERE n = '54'));
SELECT pg_temp.ok('a name that is an address is masked', (SELECT j ->> 'user' !~ 'example' FROM a WHERE n = '55'));
SELECT pg_temp.ok('an unstated currency stays unstated', (SELECT j ->> 'kind' = 'bid' AND j -> 'currency' IS NULL AND j -> 'text' IS NULL FROM a WHERE n = '56'));
SELECT pg_temp.ok('oldest first', (SELECT array_agg(n) FROM a) = ARRAY['50', '51', '52', '53', '54', '55', '56']);
DROP TABLE a;

-- left out: private, deleted, no car, and an old thread read again
SELECT pg_temp.say(k, 60, '50 seconds', 'observation', 'SECRET') FROM unnest(ARRAY['private', 'deleted']) k;
UPDATE public.vehicles SET is_public = false WHERE id = md5('private')::uuid;
UPDATE public.vehicles SET deleted_at = now() WHERE id = md5('deleted')::uuid;
INSERT INTO public.auction_comments (platform, source_url, posted_at, created_at, comment_type, comment_text) VALUES ('bat', 'https://x.test/a', now() - interval '51 seconds', now() - interval '50 seconds', 'observation', 'SECRET');
SELECT pg_temp.say('old', n, '50 seconds', 'observation', 'SECRET', posted => interval '3 days') FROM generate_series(1, 300) n;
SELECT pg_temp.ok('none of them is told', (SELECT count(*) FROM pg_temp.e(now() - interval '60 seconds')) = 0);

-- the cursor
CREATE TEMP TABLE c AS SELECT public.auction_room_events(now() - interval '60 seconds') r;
SELECT pg_temp.ok('next stays behind the clock', (SELECT (r ->> 'next')::timestamptz = (r ->> 'as_of')::timestamptz - interval '15 seconds' AND NOT (r ->> 'more')::boolean FROM c));
SELECT pg_temp.say('three', 70, '10 seconds', 'observation', 'committed late');
SELECT pg_temp.ok('a row that began before the last call and landed after it is told', (SELECT count(*) FROM pg_temp.e((SELECT (r ->> 'next')::timestamptz FROM c))) = 1);
SELECT pg_temp.ok('no cursor: ten minutes; an old one: thirty', (SELECT (r ->> 'from')::timestamptz = (r ->> 'as_of')::timestamptz - interval '10 minutes' FROM (SELECT public.auction_room_events() r) x)
  AND (SELECT (r ->> 'from')::timestamptz = (r ->> 'as_of')::timestamptz - interval '30 minutes' FROM (SELECT public.auction_room_events('2020-01-01') r) x));
SELECT pg_temp.ok('a cursor from the future returns nothing and does not move on', (SELECT r -> 'events' = '[]' AND r ->> 'next' = r ->> 'as_of' FROM (SELECT public.auction_room_events(now() + interval '1 day') r) x));

SELECT pg_temp.say('burst', n, make_interval(secs => 9 - n), 'observation', 'now') FROM generate_series(1, 8) n;
SELECT pg_temp.ok('a full page does not pass the guard', (SELECT (r ->> 'more')::boolean AND r ->> 'next' = to_jsonb((r ->> 'as_of')::timestamptz - interval '15 seconds') #>> '{}' FROM (SELECT public.auction_room_events(now() - interval '20 seconds', 4) r) x));
SELECT pg_temp.ok('asked from the guard it goes on', (SELECT (r ->> 'more')::boolean AND (r ->> 'next')::timestamptz > (r ->> 'as_of')::timestamptz - interval '15 seconds' FROM (SELECT public.auction_room_events(now() - interval '15 seconds', 4) r) x));

-- pages: 25 minutes back there are 20 bids by comment row, 5 at one instant, and 6 the tape alone has between them
SELECT pg_temp.say('page', 100 + n, interval '25 minutes' - make_interval(secs => CASE WHEN n BETWEEN 8 AND 12 THEN 8 ELSE n END), 'bid', '$1', 100 + n) FROM generate_series(1, 20) n;
SELECT pg_temp.tape('page', 'public-live:9:comment:' || (200 + n) || ':a', jsonb_build_object('public_live_frame', jsonb_build_object('data', jsonb_build_object('comment', jsonb_build_object('id', 200 + n, 'bidAmount', 200 + n)))),
  interval '25 minutes' - make_interval(secs => 3 * n + 0.5), 'https://bringatrailer.com/listing/page') FROM generate_series(1, 6) n;
CREATE TEMP TABLE seen (id text, page int);
DO $$
DECLARE r jsonb; s timestamptz := now() - interval '26 minutes'; i int := 0;
BEGIN
  LOOP
    r := public.auction_room_events(s, 4); i := i + 1;
    INSERT INTO seen SELECT x ->> 'id', i FROM jsonb_array_elements(r -> 'events') x WHERE x ->> 'lot' LIKE '%/page';
    PERFORM pg_temp.ok('the cursor moves', (r ->> 'next')::timestamptz > s);
    s := (r ->> 'next')::timestamptz;
    EXIT WHEN NOT (r ->> 'more')::boolean OR s > now() - interval '20 minutes';
    IF i > 30 THEN RAISE EXCEPTION 'the pages do not end'; END IF;
  END LOOP;
END $$;
SELECT pg_temp.ok('small pages return every event once', (SELECT (count(*), count(DISTINCT id)) = (26, 26) FROM seen));

-- a page full of twins shrinks to fewer events; a tape bid after it must wait, or the comment between them is skipped
SELECT pg_temp.say(k, 300 + n, interval '29 minutes' - make_interval(secs => n), 'observation', 'twin', url => 'https://bringatrailer.com/listing/pair') FROM unnest(ARRAY['pair', 'pair-twin']) k, generate_series(1, 2) n;
SELECT pg_temp.say('pair', 303, interval '29 minutes' - interval '3 seconds', 'observation', 'between', url => 'https://bringatrailer.com/listing/pair');
SELECT pg_temp.tape('pair', 'public-live:3:comment:304:a', '{"public_live_frame":{"data":{"comment":{"id":304,"bidAmount":900}}}}', interval '29 minutes' - interval '4 seconds', 'https://bringatrailer.com/listing/pair');
SELECT pg_temp.ok('the tape does not run past a full page', (SELECT array_agg(split_part(x ->> 'id', '#', 2)) = ARRAY['301', '302'] AND bool_and((r ->> 'more')::boolean)
  FROM (SELECT public.auction_room_events(now() - interval '29 minutes 5 seconds', 4) r) y, jsonb_array_elements(r -> 'events') x));

SET ROLE anon;
DO $$ DECLARE r jsonb := public.auction_room_events(); BEGIN
  IF jsonb_array_length(r -> 'events') = 0 OR r::text LIKE '%SECRET%' THEN RAISE EXCEPTION 'a visitor got % events', jsonb_array_length(r -> 'events'); END IF;
END $$;
RESET ROLE;
\ir revert_20261231005410_auction_room_events.sql
SELECT pg_temp.ok('the undo leaves nothing', to_regproc('public.auction_room_events') IS NULL);
\echo PASS test_auction_room_events
