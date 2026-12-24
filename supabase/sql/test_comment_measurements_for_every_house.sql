-- Contract for 20261225004100_comment_measurements_for_every_house and its undo. Every row is synthetic.
-- Checked: a Bring a Trailer lot answers exactly as before, in every filter, with the hourly buckets, with a cutoff and on
-- a pinned second page; lots of other houses answer from their own URL and platform; each refusal still refuses; the undo
-- restores the older definition.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
CREATE TABLE vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES vehicles(id), status text, listing_kind text);
CREATE TABLE auction_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES vehicles(id), source text, source_url text,
  auction_end_date timestamptz, canonical boolean DEFAULT true);
CREATE VIEW auction_events_canonical WITH (security_invoker = true) AS SELECT * FROM auction_events WHERE canonical;
CREATE TABLE external_identities (id uuid PRIMARY KEY, platform text);
CREATE TABLE auction_comments (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES vehicles(id),
  auction_event_id uuid REFERENCES auction_events(id), comment_type text, bid_amount numeric, posted_at timestamptz,
  created_at timestamptz, is_seller boolean, external_identity_id uuid REFERENCES external_identities(id),
  comment_text text, media_urls text[], bat_comment_id bigint, source_url text, platform text);
GRANT SELECT ON vehicles, auction_events, auction_events_canonical, external_identities, auction_comments TO anon;
CREATE FUNCTION popup_vehicle_intel(uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('legacy', $1) $$;
\ir ../migrations/20261128044336_market_comment_surface_reader.sql
\ir ../migrations/20261128124100_market_comment_hourly_trajectory.sql

CREATE FUNCTION pg_temp.ok(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', label; END IF; END $$;
CREATE FUNCTION pg_temp.u(kind int, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS
  $$ SELECT (kind || '0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO external_identities VALUES (pg_temp.u(9, 1), 'bat'), (pg_temp.u(9, 2), 'cars_and_bids'), (pg_temp.u(9, 3), 'pcarmarket');

-- Lot n with 25 comments, 1 bid and 1 comment from 15 days before the close. Comment URLs are p_comment.
CREATE FUNCTION pg_temp.lot(n int, p_source text, p_url text, p_comment text, p_platform text, p_identity int, p_native boolean)
RETURNS void LANGUAGE sql AS $f$
  INSERT INTO vehicles (id, is_public) VALUES (pg_temp.u(1, n), true);
  INSERT INTO auction_events VALUES (pg_temp.u(2, n), pg_temp.u(1, n), p_source, p_url, '2026-01-20 20:00Z');
  -- ALLOW_RAW_TESTIMONY_WRITE: synthetic rows in a disposable test database
  INSERT INTO auction_comments SELECT pg_temp.u(3, n * 100 + g), pg_temp.u(1, n), pg_temp.u(2, n),
    CASE WHEN g = 26 THEN 'bid' ELSE 'question' END, CASE WHEN g = 26 THEN 5000 END,
    CASE WHEN g = 27 THEN timestamptz '2026-01-05 20:00Z' ELSE timestamptz '2026-01-19 20:00Z' + g * interval '7 minutes' END,
    '2026-01-21', g % 2 = 0, CASE WHEN g < 20 THEN pg_temp.u(9, p_identity) END, 'Show 10 psi?', NULL,
    CASE WHEN p_native THEN 1000 + g END, p_comment || CASE WHEN p_native AND g = 3 THEN '#comment-1003' ELSE '' END, p_platform
  FROM generate_series(1, 27) g;
$f$;
SELECT pg_temp.lot(1, 'bat', 'https://bringatrailer.com/listing/a-car/', 'https://www.bringatrailer.com/listing/a-car/', 'bat', 1, true);
SELECT pg_temp.lot(2, 'bat', 'https://bringatrailer.com/listing/b-car', 'https://bringatrailer.com/listing/other-car/', 'bat', 1, true);
SELECT pg_temp.lot(3, 'bat', 'https://bringatrailer.com/listing/c-car', 'https://bringatrailer.com/listing/c-car', NULL, 1, true);
SELECT pg_temp.lot(4, 'cars_and_bids', 'https://carsandbids.com/auctions/98VpWZyd/1990-van', 'https://carsandbids.com/auctions/98VpWZyd/1990-van', 'cars_and_bids', 2, false);
SELECT pg_temp.lot(5, 'pcarmarket', 'https://www.pcarmarket.com/auction/a-coupe', 'https://pcarmarket.com/auction/a-coupe/', 'pcarmarket', 3, false);
-- another lot's page on the same house; ids differ only in letter case
SELECT pg_temp.lot(6, 'cars_and_bids', 'https://carsandbids.com/auctions/AbCdEfGh/a-car', 'https://carsandbids.com/auctions/abcdefgh/a-car', 'cars_and_bids', 2, false);
-- identities of another platform do not count as this house's commenters
SELECT pg_temp.lot(7, 'cars_and_bids', 'https://carsandbids.com/auctions/7/a-car', 'https://carsandbids.com/auctions/7/a-car', 'cars_and_bids', 1, false);
SELECT pg_temp.lot(8, 'cars_and_bids', 'https://carsandbids.com/auctions/8/a-car?ref=x', 'https://carsandbids.com/auctions/8/a-car', 'cars_and_bids', 2, false);
-- one URL on two canonical rows
SELECT pg_temp.lot(9, 'pcarmarket', 'https://pcarmarket.com/auction/twice', 'https://pcarmarket.com/auction/twice', 'pcarmarket', 3, false);
SELECT pg_temp.lot(10, 'pcarmarket', 'https://pcarmarket.com/auction/twice/', 'https://pcarmarket.com/auction/twice', 'pcarmarket', 3, false);
SELECT pg_temp.lot(11, 'pcarmarket', 'https://pcarmarket.com/auction/hidden', 'https://pcarmarket.com/auction/hidden', 'pcarmarket', 3, false);
UPDATE vehicles SET is_public = false WHERE id = pg_temp.u(1, 11);
SELECT pg_temp.lot(12, 'cars_and_bids', 'http://carsandbids.com/auctions/12/a-car', 'http://carsandbids.com/auctions/12/a-car', 'cars_and_bids', 2, false);

-- The hash covers the clock of the call unless the request names a cutoff, so it is compared only then and on the pinned page.
CREATE FUNCTION pg_temp.ask(n int, r jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS
  $$ SELECT CASE WHEN r ? 'cutoff' THEN a ELSE (a #- '{evidence,snapshot_hash}') - 'recorded_cutoff' END
     FROM (SELECT popup_vehicle_intel(pg_temp.u(1, n), pg_temp.u(2, n), r) - 'measured_at' AS a) x $$;
CREATE TEMP TABLE requests AS SELECT * FROM (VALUES
  ('{}'::jsonb), ('{"evidence_filter":"text"}'), ('{"include_trajectory":true}'),
  ('{"include_trajectory":true,"evidence_bucket":"2026-01-19T21:00:00Z"}'),
  ('{"knowledge_mode":"recorded_input_reconstruction","cutoff":"2026-01-21T01:00:00Z"}'),
  ('{"cutoff":"soon"}'), ('{"offset":20}')) v(r);
CREATE TEMP TABLE before AS SELECT n, r, pg_temp.ask(n, r) AS a FROM generate_series(1, 3) n, requests;
CREATE TEMP TABLE pin AS SELECT popup_vehicle_intel(pg_temp.u(1, 1), pg_temp.u(2, 1)) AS p;
SELECT pg_temp.ok((SELECT count(*) = 2 FROM generate_series(1, 3) n WHERE pg_temp.ask(n)->>'state' = 'partial'), 'two of the three lots answered before');
SELECT pg_temp.ok((SELECT bool_and(pg_temp.ask(n)->>'reason' = 'unknown_or_ineligible_episode') FROM generate_series(4, 12) n), 'no other house answered before');

\ir ../migrations/20261225004100_comment_measurements_for_every_house.sql
\ir ../migrations/20261225004100_comment_measurements_for_every_house.sql
SELECT pg_temp.ok((SELECT count(*) = 21 AND bool_and(a = pg_temp.ask(n, r)) FROM before), 'Bring a Trailer answers are the same');
SELECT pg_temp.ok((SELECT q->>'state' = 'partial' AND jsonb_array_length(q#>'{evidence,contributors}') = 5
    AND q#>>'{evidence,snapshot_hash}' = p#>>'{evidence,snapshot_hash}'
  FROM pin, LATERAL (SELECT popup_vehicle_intel(pg_temp.u(1, 1), pg_temp.u(2, 1), jsonb_build_object('offset', 20,
    'snapshot_hash', p#>'{evidence,snapshot_hash}', 'event_cutoff', p->'event_cutoff', 'recorded_cutoff', p->'recorded_cutoff')) q) s),
  'a page pinned under the older definition still opens');
SELECT pg_temp.ok((SELECT bool_and(a->>'state' = 'partial' AND a#>>'{features,discussion_entries}' = '25'
    AND a#>>'{features,keyed_participant_count}' = '1' AND a#>>'{features,unkeyed_participant_entries}' = '6'
    AND a#>>'{coverage,outside_event_window}' = '1' AND a#>>'{coverage,source_bid_marked_rows}' = '1')
  FROM generate_series(4, 5) n, LATERAL (SELECT pg_temp.ask(n) a) s), 'the other two houses answer');
SELECT pg_temp.ok(pg_temp.ask(4)->>'source_url' = 'https://carsandbids.com/auctions/98VpWZyd/1990-van/'
  AND pg_temp.ask(4)#>>'{evidence,contributors,0,source_url}' = 'https://carsandbids.com/auctions/98VpWZyd/1990-van/', 'the URL is the lot''s own');
SELECT pg_temp.ok(pg_temp.ask(6)->>'reason' = 'conflicting_comment_source_relation', 'a comment from another lot withholds the answer');
SELECT pg_temp.ok(pg_temp.ask(7)#>>'{features,keyed_participant_count}' = '0', 'an identity of another platform is not a commenter here');
SELECT pg_temp.ok((SELECT bool_and(pg_temp.ask(n)->>'reason' = 'unknown_or_ineligible_episode') FROM unnest(ARRAY[8, 11, 12]) n), 'query URL, hidden car and http URL refuse');
SELECT pg_temp.ok((SELECT bool_and(pg_temp.ask(n)->>'reason' = 'ambiguous_source_episode') FROM unnest(ARRAY[9, 10]) n), 'one URL on two rows refuses');
SET ROLE anon;
SELECT pg_temp.ok(popup_vehicle_intel('10000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000004')->>'state' = 'partial', 'a logged-out reader gets it');
RESET ROLE;

\ir revert_20261225004100_comment_measurements_for_every_house.sql
SELECT pg_temp.ok((SELECT bool_and(a = pg_temp.ask(n, r)) FROM before) AND pg_temp.ask(4)->>'state' = 'unavailable', 'the undo restores the older answers');
\echo 'comment measurements for every house: passed'
