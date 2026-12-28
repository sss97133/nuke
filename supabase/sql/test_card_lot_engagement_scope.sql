-- Disposable PostgreSQL only. Run scripts/ci/run-db-contracts.sh test_card_lot_engagement_scope.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty dm_refinement database';
  END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE public.card_zone_requirements (source text, zone_key text, req_key text);
-- All market inputs are generated read-only views. The clock stays fixed across migration transactions.
-- 1 has a public sibling's live lot, 2 has its own, 3 has closed, 4 has two open auctions.
-- 5-10 test a parent that is private, deleted, merged, duplicate, non-vehicle or absent.
-- 11 has a private card, 12 only looks similar, 13 is overdue, 14 has only a page read.
CREATE FUNCTION fixture_key(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
  SELECT lpad(n::text,32,'0')::uuid
$$;
CREATE TABLE fixture_clock AS SELECT now() AS t;
CREATE VIEW vehicles AS
SELECT fixture_key(n) id, 'https://example.org/listing/vehicle-'||n listing_url, n NOT IN (11,105) is_public,
       CASE WHEN n=108 THEN 'duplicate' END status, CASE WHEN n=106 THEN t END deleted_at,
       CASE WHEN n=107 THEN fixture_key(1) END merged_into_vehicle_id,
       CASE WHEN n=109 THEN 'non_vehicle_item' ELSE 'vehicle' END listing_kind
FROM generate_series(1,220) n CROSS JOIN fixture_clock WHERE n <> 110;
CREATE VIEW auction_events_canonical AS
SELECT fixture_key(n+300) id, fixture_key(CASE WHEN n=2 THEN n ELSE n+100 END) vehicle_id, 'venue'::text source,
       listing_url||CASE WHEN n=12 THEN '-again' ELSE '' END source_url, 200 page_views, 8 watchers,
       3 total_bids, 2 unique_bidders, 9 comments_count, t updated_at,
       t+CASE WHEN n IN (3,13) THEN -interval '1 hour' ELSE interval '1 day' END auction_end_date,
       CASE WHEN n=3 THEN 'sold' ELSE 'live' END outcome
FROM generate_series(1,14) n JOIN vehicles ON id=fixture_key(n) CROSS JOIN fixture_clock
UNION ALL
SELECT fixture_key(399), fixture_key(4), 'venue', 'https://example.org/listing/other',
       10,2,1,1,2,t,t+interval '1 hour','live' FROM fixture_clock;
CREATE VIEW auction_comments AS
SELECT fixture_key(n+500) id, fixture_key(101) vehicle_id, fixture_key(301) auction_event_id, source_url,
       'author'::text author_username, CASE WHEN n = 3 THEN 'bid' ELSE 'question' END comment_type,
       updated_at - n*interval '1 hour' posted_at, updated_at created_at
FROM auction_events_canonical CROSS JOIN generate_series(1,3) n WHERE id=fixture_key(301)
UNION ALL
-- Preserve the existing unkeyed matching rule. The other listing's entry stays out.
SELECT fixture_key(520+n), vehicle_id, NULL, source_url||CASE WHEN n=1 THEN '' ELSE '-again' END,
       'seller', 'seller_response', updated_at, updated_at
FROM auction_events_canonical CROSS JOIN generate_series(1,2) n WHERE id=fixture_key(302);
GRANT SELECT ON vehicles, auction_events_canonical, auction_comments TO anon,authenticated,service_role;

\ir ../migrations/20261209030000_card_lot_engagement_any_lot.sql
CREATE VIEW fixture_cards AS SELECT array_agg(fixture_key(n) ORDER BY n) ids FROM generate_series(1,14) n;
CREATE TEMP TABLE before_change AS
  SELECT r.* FROM fixture_cards c, LATERAL card_lot_engagement(c.ids) r;
GRANT SELECT ON fixture_cards, before_change TO anon;
\ir ../migrations/20261228152207_card_lot_engagement_scope.sql
\ir ../migrations/20261228152207_card_lot_engagement_scope.sql

SET ROLE anon;
DO $$
DECLARE
  batch uuid[] := (SELECT ids FROM fixture_cards);
  item record;
BEGIN
  IF (SELECT count(*) FROM before_change) <> 14 OR EXISTS (
    SELECT FROM before_change a FULL JOIN card_lot_engagement_read(batch) b USING (vehicle_id)
    WHERE to_jsonb(a) IS DISTINCT FROM (to_jsonb(b)-'discussion_auction')
  ) OR EXISTS (
    SELECT FROM before_change a FULL JOIN card_lot_engagement(batch) b USING (vehicle_id)
    WHERE to_jsonb(a) IS DISTINCT FROM to_jsonb(b)
  ) THEN RAISE EXCEPTION 'Engagement, caller shape or clocks changed'; END IF;
  IF EXISTS (
    SELECT FROM card_lot_engagement_read(batch)
    WHERE discussion_auction IS NOT NULL AND vehicle_id NOT IN (fixture_key(1),fixture_key(14))
  ) THEN RAISE EXCEPTION 'Unqualified cross-record link'; END IF;
  SELECT * INTO STRICT item FROM card_lot_engagement_read(ARRAY[fixture_key(1)]);
  IF item.discussion_auction IS DISTINCT FROM (
      SELECT jsonb_build_object('id',id,'vehicle_id',vehicle_id,'source_url',source_url,'source',source,
                                'outcome',outcome,'auction_end_date',auction_end_date)
      FROM auction_events_canonical WHERE id=fixture_key(301)
    ) OR item.questions IS DISTINCT FROM 2 OR item.bids IS DISTINCT FROM 1 OR item.comments IS DISTINCT FROM 2
  THEN RAISE EXCEPTION 'The questions, count and event must belong to one lot'; END IF;
  IF NOT EXISTS (
    SELECT FROM card_lot_engagement_read(batch)
    WHERE vehicle_id=fixture_key(2) AND comments=1 AND seller_replies=1 AND discussion_auction IS NULL
  ) THEN RAISE EXCEPTION 'Original same-vehicle discussion changed'; END IF;
  IF (SELECT count(*) FROM card_lot_engagement_read(ARRAY(SELECT fixture_key(n) FROM generate_series(1,220) n))) > 200
     OR EXISTS (SELECT FROM card_lot_engagement_read(NULL::uuid[]))
     OR (SELECT count(*) FROM card_lot_engagement_read(ARRAY[fixture_key(1),fixture_key(1)])) <> 1
  THEN RAISE EXCEPTION 'Batch or duplicate cap changed'; END IF;
END $$;
RESET ROLE;

-- An invoker cannot reach through a withdrawn parent.
REVOKE SELECT ON vehicles FROM anon;
SET ROLE anon;
DO $$ BEGIN
  PERFORM * FROM card_lot_engagement_read(ARRAY[fixture_key(1)]);
  RAISE EXCEPTION 'A reader bypassed the caller permission';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;
RESET ROLE;
\ir ../rollbacks/20261228152207_card_lot_engagement_scope_down.sql
DO $$ BEGIN
  IF md5(pg_get_functiondef('public.card_lot_engagement(uuid[])'::regprocedure)) <> '9358814b5011bb2bab9dcd4d96ab81ec'
     OR to_regprocedure('public.card_lot_engagement_read(uuid[])') IS NOT NULL
  THEN RAISE EXCEPTION 'Rollback did not restore the recorded live function'; END IF;
END $$;
\ir ../migrations/20261228152207_card_lot_engagement_scope.sql
