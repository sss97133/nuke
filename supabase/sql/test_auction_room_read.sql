-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231005420_auction_room_read.sql: usual follows the open lots and their clocks, the verdict, a stopped
-- feed, houses without a usual, one entry per address, and what a visitor gets.
\ir fixtures/auction_room.sql
\ir ../migrations/20261231005400_auction_room_pace.sql
CREATE FUNCTION public.market_day_read() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT '{"day":"2026-12-30","met":40,"unmet":22,"usual_share":0.61,"state":"normal","lots":["big"]}'::jsonb $$;
\ir ../migrations/20261231005420_auction_room_read.sql

SELECT pg_temp.ok('verdicts', (SELECT array_agg(public.auction_room_state(b, 50) ORDER BY b) FROM unnest(ARRAY[29, 39, 50, 61, 71]) b) = ARRAY['quiet', 'quieter', 'usual', 'busier', 'loud']
  AND public.auction_room_state(9, 4) = 'thin' AND public.auction_room_state(9, NULL) = 'unknown');

CREATE FUNCTION pg_temp.lot(k text, left_ interval, src text DEFAULT 'bat', url text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles (id) VALUES (md5(k)::uuid);
  INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, auction_end_date) VALUES (md5(k)::uuid, src, coalesce(url, 'https://house.test/listing/' || k), 'live', now() + left_) $$;
CREATE FUNCTION pg_temp.say(k text, n int, ago interval, left_ interval, kind text DEFAULT 'bid') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.auction_comments (vehicle_id, platform, source_url, posted_at, created_at, hours_until_close, comment_type, bid_amount, bat_comment_id)
  VALUES (md5(k)::uuid, 'bat', 'https://house.test/listing/' || k, now() - ago, now() - ago, extract(epoch FROM left_ + ago) / 3600, kind, CASE WHEN kind = 'bid' THEN 5 END, n) $$;

-- before anything is counted there is no usual, and no error
SELECT pg_temp.lot('soon', '40 minutes');
SELECT pg_temp.ok('no usual yet', (SELECT r ->> 'state' = 'unknown' AND r -> 'lots' = '[]' AND r -> 'usual_from' = 'null' FROM (SELECT public.auction_room_read() r) x));

-- a flat usual: one bid a minute with 30 to 60 minutes left, a tenth of that a day or more out
INSERT INTO public.auction_room_pace_days (day, hour, source, bin, lots, lot_minutes, bids, comments)
SELECT date '2026-12-01', h, 'bat', b, 10, 1000, CASE b WHEN 5 THEN 1000 WHEN 9 THEN 100 ELSE 0 END, CASE b WHEN 5 THEN 500 ELSE 0 END FROM generate_series(0, 23) h, generate_series(0, 11) b;
SELECT pg_temp.lot('days', '30 hours');
SELECT pg_temp.lot('other', '40 minutes', 'elsewhere');
SELECT pg_temp.lot('soon-twin', '40 minutes', 'bat', 'https://www.house.test/listing/soon/');
SELECT pg_temp.say('soon', n, make_interval(secs => 20 * n), '40 minutes') FROM generate_series(1, 11) n;
SELECT pg_temp.say('soon', 99, '15 minutes', '40 minutes');
CREATE TEMP TABLE r AS SELECT public.auction_room_read() r;
SELECT pg_temp.ok('usual is the open lots at their time left: 10 for one, 1 for the other', (SELECT (r ->> 'usual_bids')::numeric = 11.0 AND (r ->> 'usual_comments')::numeric = 5.0 FROM r));
SELECT pg_temp.ok('ten minutes of bids, not the older one', (SELECT (r ->> 'bids')::int = 11 AND r ->> 'state' = 'usual' FROM r));
SELECT pg_temp.ok('a lot under two vehicles is one, and a house without a usual is not compared', (SELECT (r ->> 'open_lots')::int = 2 AND (r ->> 'closing_within_hour')::int = 1 FROM r));
SELECT pg_temp.ok('a lot far out with nothing said is counted, not listed', (SELECT jsonb_array_length(r -> 'lots') = 1 FROM r));
SELECT pg_temp.ok('each lot has its own usual', (SELECT (l ->> 'lot', (l ->> 'bids')::int, (l ->> 'usual_bids')::numeric) = ('house.test/listing/soon', 11, 10.00) FROM r, jsonb_array_elements(r -> 'lots') l));
SELECT pg_temp.ok('the day''s reserve auctions, without their list', (SELECT r -> 'reserve' = '{"day":"2026-12-30","sold":40,"not_sold":22,"usual_share":0.61,"state":"normal"}'::jsonb FROM r));
SELECT pg_temp.ok('the days usual was counted over', (SELECT (r ->> 'usual_from', r ->> 'usual_to') = ('2026-12-01', '2026-12-01') FROM r));
DROP TABLE r;

SELECT pg_temp.say('soon', 100 + n, make_interval(secs => n), '40 minutes') FROM generate_series(1, 20) n;
SELECT pg_temp.ok('loud', public.auction_room_read() ->> 'state' = 'loud');

-- nothing landed for nine and a half minutes when 16 events in ten were due: the feed has stopped
DELETE FROM public.auction_comments;
SELECT pg_temp.say('soon', 1, '570 seconds', '40 minutes');
SELECT pg_temp.ok('a stopped feed is not a quiet room', (SELECT r ->> 'state' = 'silent' AND r ->> 'last_arrival_at' IS NOT NULL FROM (SELECT public.auction_room_read() r) x));
-- old rows read again do not make the feed look alive
INSERT INTO public.auction_comments (vehicle_id, platform, source_url, posted_at, created_at, comment_type) SELECT md5('soon')::uuid, 'bat', 'https://house.test/listing/soon', now() - interval '3 days', now(), 'observation';
SELECT pg_temp.ok('a re-read thread is not a live feed', public.auction_room_read() ->> 'state' = 'silent');

UPDATE public.vehicles SET is_public = false WHERE id IN (md5('soon')::uuid, md5('soon-twin')::uuid);
SET ROLE anon;
DO $$ DECLARE r jsonb := public.auction_room_read(); BEGIN
  IF r -> 'lots' <> '[]' OR (r ->> 'open_lots')::int <> 1 THEN RAISE EXCEPTION 'a visitor sees a private car: %', r; END IF;
END $$;
RESET ROLE;
\ir revert_20261231005420_auction_room_read.sql
SELECT pg_temp.ok('the undo leaves nothing', to_regproc('public.auction_room_read') IS NULL AND to_regproc('public.auction_room_state') IS NULL);
\echo PASS test_auction_room_read
