-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231005400_auction_room_pace.sql: the clock as it stood, one lot per address, who is counted, the fold,
-- the hourly fallback and what a visitor may read.
\ir fixtures/auction_room.sql
CREATE FUNCTION pg_temp.v(k text) RETURNS uuid LANGUAGE sql AS $$ SELECT md5(k)::uuid $$;
CREATE FUNCTION pg_temp.lot(k text, ends timestamptz, src text DEFAULT 'bat', url text DEFAULT NULL, outcome text DEFAULT 'sold') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles (id) VALUES (md5(k)::uuid);
  INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, auction_end_date) VALUES (md5(k)::uuid, src, coalesce(url, 'https://house.test/listing/' || k), outcome, ends) $$;
-- a live row: clock is the lot's end after the event
CREATE FUNCTION pg_temp.say(k text, n int, at timestamptz, clock timestamptz, kind text DEFAULT 'bid', lag interval DEFAULT '1 second', url text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.auction_comments (vehicle_id, platform, source_url, posted_at, created_at, hours_until_close, comment_type, bid_amount, bat_comment_id, comment_text)
  VALUES (md5(k)::uuid, 'bat', coalesce(url, 'https://www.house.test/listing/' || k || '/'), at, at + lag, greatest(0, extract(epoch FROM clock - at) / 3600), kind, CASE WHEN kind = 'bid' THEN 1000 END, n, 'x') $$;
\ir ../migrations/20261231005400_auction_room_pace.sql

-- Lot "late": scheduled for 20:00:00. Bids at 19:50, 19:59 (clock to 20:01), 20:00:30 (to 20:02:30), a comment at 20:01:30, the sale.
SELECT set_config('t.d', ((now() AT TIME ZONE 'America/Los_Angeles')::date - 3)::text, false);
CREATE FUNCTION pg_temp.at(hms text) RETURNS timestamptz LANGUAGE sql AS $$ SELECT (current_setting('t.d') || ' ' || hms)::timestamp AT TIME ZONE 'America/Los_Angeles' $$;
SELECT pg_temp.lot('late', pg_temp.at('12:02:30'));
SELECT pg_temp.say('late', 1, pg_temp.at('11:50:00'), pg_temp.at('12:00:00'));
SELECT pg_temp.say('late', 2, pg_temp.at('11:59:00'), pg_temp.at('12:01:00'));
SELECT pg_temp.say('late', 3, pg_temp.at('12:00:30'), pg_temp.at('12:02:30'));
SELECT pg_temp.say('late', 4, pg_temp.at('12:01:30'), pg_temp.at('12:02:30'), 'observation');
SELECT pg_temp.say('late', 5, pg_temp.at('12:02:31'), pg_temp.at('12:02:31'), 'sold');
CREATE TEMP TABLE p AS SELECT * FROM public.auction_room_lot_pace(pg_temp.at('11:00:00'), pg_temp.at('13:00:00'), '1 hour', '1 day');
SELECT pg_temp.ok('two bids fall in the last two minutes, by the clock before each', (SELECT sum(bids) FROM p WHERE bin = 1) = 2);
SELECT pg_temp.ok('the bid ten minutes out is in its own bin', (SELECT sum(bids) FROM p WHERE bin = 3) = 1);
SELECT pg_temp.ok('no bid lands after the clock', coalesce((SELECT sum(bids) FROM p WHERE bin = 0), 0) = 0);
-- 11:58:00-11:59:00 (1 min), 11:59:00-12:00:30 on 12:01 (1.5), 12:00:30-12:02:30 (2)
SELECT pg_temp.ok('minutes in the last two are the ones it really spent there', (SELECT round(sum(minutes)::numeric, 3) FROM p WHERE bin = 1) = 4.5);
SELECT pg_temp.ok('ten minutes after the clock', (SELECT round(sum(minutes)::numeric, 3) FROM p WHERE bin = 0) = 10);
SELECT pg_temp.ok('the comment counts, the sale line does not', (SELECT sum(comments) FROM p) = 1);
SELECT pg_temp.ok('hours are Pacific and split at the hour', (SELECT array_agg(DISTINCT hour ORDER BY hour) FROM p) = ARRAY[11, 12]::smallint[]);
SELECT pg_temp.ok('all the time it was open is there once', (SELECT round(sum(minutes)::numeric, 3) FROM p) = 72.5);
DROP TABLE p;

-- The same lot under a second vehicle, the same comments filed twice: still one lot, one count.
SELECT pg_temp.lot('late-twin', pg_temp.at('12:02:30'), 'bat', 'https://www.house.test/listing/late/?a=1');
SELECT pg_temp.say('late-twin', 3, pg_temp.at('12:00:30'), pg_temp.at('12:02:30'), 'bid', '1 second', 'https://house.test/listing/late');
SELECT pg_temp.ok('a lot filed under two vehicles is one lot', (SELECT (count(DISTINCT lot), sum(bids), round(sum(minutes)::numeric, 1)) = (1, 3, 72.5)
  FROM public.auction_room_lot_pace(pg_temp.at('11:00:00'), pg_temp.at('13:00:00'), '1 hour', '1 day')));

-- A bid read off the page an hour later is not counted, and its final clock is not believed.
SELECT pg_temp.lot('reread', pg_temp.at('12:03:00'));
SELECT pg_temp.say('reread', 1, pg_temp.at('11:40:00'), pg_temp.at('12:00:00'));
SELECT pg_temp.say('reread', 2, pg_temp.at('11:59:30'), pg_temp.at('12:03:00'), 'bid', '1 hour');
SELECT pg_temp.say('reread', 3, pg_temp.at('12:01:00'), pg_temp.at('12:03:00'));
SELECT pg_temp.say('reread', 4, pg_temp.at('11:58:30'), pg_temp.at('12:00:30'), 'bid', '100 seconds');
SELECT pg_temp.ok('a row that landed late neither counts nor sets the clock; one that landed in time does both', (SELECT (sum(bids) FILTER (WHERE bin = 0), sum(bids) FILTER (WHERE bin = 1), sum(bids)) = (1, 1, 3)
  FROM public.auction_room_lot_pace(pg_temp.at('11:00:00'), pg_temp.at('13:00:00'), '1 hour', '2 minutes') WHERE lot = 'house.test/listing/reread'));

-- Who is not counted: private, deleted, cancelled, a duplicate episode. A parts lot is.
SELECT pg_temp.lot(k, pg_temp.at('12:00:00')) FROM unnest(ARRAY['private', 'deleted', 'cancelled', 'dup', 'parts']) k;
SELECT pg_temp.say(k, 9, pg_temp.at('11:30:00'), pg_temp.at('12:00:00')) FROM unnest(ARRAY['private', 'deleted', 'cancelled', 'dup', 'parts']) k;
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.v('private');
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.v('deleted');
UPDATE public.vehicles SET listing_kind = 'non_vehicle_item' WHERE id = pg_temp.v('parts');
UPDATE public.auction_events SET outcome = 'cancelled' WHERE vehicle_id = pg_temp.v('cancelled');
UPDATE public.auction_events SET duplicate_of = (SELECT id FROM public.auction_events WHERE vehicle_id = pg_temp.v('late')) WHERE vehicle_id = pg_temp.v('dup');
SELECT pg_temp.ok('only public, open, single lots, parts among them', (SELECT array_agg(DISTINCT lot ORDER BY lot) FROM public.auction_room_lot_pace(pg_temp.at('11:00:00'), pg_temp.at('13:00:00'), '1 hour', '1 day'))
  = ARRAY['house.test/listing/late', 'house.test/listing/parts', 'house.test/listing/reread']);

-- A house whose bids never land as rows gets no row, not a zero.
SELECT pg_temp.lot('quiet-house', pg_temp.at('12:00:00'), 'other');
SELECT pg_temp.lot('yesterday', pg_temp.at('12:00:00') + interval '2 days');
SELECT pg_temp.say('yesterday', 1, pg_temp.at('11:55:00') + interval '2 days', pg_temp.at('12:00:00') + interval '2 days');
SELECT pg_temp.lot('today', now());
SELECT pg_temp.say('today', 1, date_trunc('day', now(), 'America/Los_Angeles'), now());
SELECT pg_temp.ok('the fold writes', public.auction_room_pace_fold(5, 60) > 0);
SELECT pg_temp.ok('a house without bid rows has no pace', NOT EXISTS (SELECT 1 FROM public.auction_room_pace_days WHERE source = 'other'));
SELECT pg_temp.ok('days are Pacific, yesterday among them', (SELECT array_agg(DISTINCT day ORDER BY day) FROM public.auction_room_pace_days WHERE bids > 0) = ARRAY[current_setting('t.d')::date, (now() AT TIME ZONE 'America/Los_Angeles')::date - 1]);
SELECT pg_temp.ok('bids by day are the bids that were made', (SELECT sum(bids) FROM public.auction_room_pace_days) = 3 + 3 + 1 + 1);
SELECT pg_temp.ok('today is not counted before it is over', (SELECT max(day) FROM public.auction_room_pace_days) < (now() AT TIME ZONE 'America/Los_Angeles')::date);
CREATE TEMP TABLE kept AS SELECT * FROM public.auction_room_pace_days;
SELECT public.auction_room_pace_fold(5, 60);
SELECT pg_temp.ok('a counted day is not counted again', NOT EXISTS (TABLE public.auction_room_pace_days EXCEPT TABLE kept));

-- The view: every hour has a rate; a thin hour takes the bin's.
TRUNCATE public.auction_room_pace_days;
INSERT INTO public.auction_room_pace_days (day, hour, source, bin, lots, lot_minutes, bids, comments) VALUES
  ('2026-12-01', 12, 'bat', 1, 9, 1000, 1000, 100), ('2026-12-01', 13, 'bat', 1, 1, 100, 0, 0), ('2026-10-01', 12, 'bat', 1, 9, 1000, 0, 0);
SELECT pg_temp.ok('24 hours for the bin', (SELECT count(*) FROM public.auction_room_usual) = 24);
SELECT pg_temp.ok('a full hour has its own rate', (SELECT (bids_a_minute, by_hour) = (1.0, true) FROM public.auction_room_usual WHERE hour = 12));
SELECT pg_temp.ok('a thin hour takes the bin''s rate and says so', (SELECT round(bids_a_minute, 4) = 0.9091 AND NOT by_hour FROM public.auction_room_usual WHERE hour = 13));
SELECT pg_temp.ok('days older than the window are out', (SELECT DISTINCT (days, from_day, to_day) = (1::bigint, date '2026-12-01', date '2026-12-01') FROM public.auction_room_usual));

SET ROLE anon;
SELECT count(*) FROM public.auction_room_usual;
DO $$ BEGIN
  BEGIN PERFORM public.auction_room_pace_fold(1, 1); RAISE EXCEPTION 'a visitor ran the fold'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM * FROM public.auction_room_lot_pace(now(), now(), '1 hour', '0'); RAISE EXCEPTION 'a visitor ran the internal count'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN DELETE FROM public.auction_room_pace_days; RAISE EXCEPTION 'a visitor wrote'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
\ir revert_20261231005400_auction_room_pace.sql
SELECT pg_temp.ok('the undo leaves nothing', to_regclass('public.auction_room_pace_days') IS NULL AND to_regproc('public.auction_room_lot_pace') IS NULL
  AND NOT EXISTS (SELECT 1 FROM cron.job) AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry));
\echo PASS test_auction_room_pace
