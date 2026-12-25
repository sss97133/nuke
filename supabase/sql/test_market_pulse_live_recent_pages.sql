-- Disposable PG17 only. 20261225024500 gives the same board as the definition production ran before it, for anon, an
-- untied signed-in user, an owner and service_role, with the native observations aged to every half minute from now to
-- 33 minutes, the 15- and 30-minute edges exactly included; grants stay; the undo puts production's text back.
\set ON_ERROR_STOP on
\ir test_market_pulse_live_snapshot_identity.sql
SET search_path = "$user", public, extensions;

-- The fixture gives BaT a made-up source id; production's reader names the real one. The earlier contracts left most
-- receipts two days old, which keeps them off the board whatever their age: they are received now, one instant.
INSERT INTO observation_sources SELECT '4cdc735c-f117-42f2-889f-ba33805639a5','bat-production',species,supported_observations
  FROM observation_sources WHERE slug='bat';
UPDATE vehicle_observations SET source_id='4cdc735c-f117-42f2-889f-ba33805639a5',
  structured_data=structured_data||jsonb_build_object('received_at',now()) WHERE source_id=md5('native-bat')::uuid;

CREATE TEMP TABLE pages_acl AS SELECT proacl FROM pg_proc WHERE oid='public.market_pulse_live()'::regprocedure;
\ir ../migrations/20261225024500_market_pulse_live_recent_pages.sql
\ir revert_20261225024500_market_pulse_live_recent_pages.sql
\ir revert_20261225024500_market_pulse_live_recent_pages.sql
SELECT assert_contract(md5(pg_get_functiondef('public.market_pulse_live()'::regprocedure))='e783a154d33be2649639d000f679fc7b',
 'the undo is production''s text');
DO $copy$ BEGIN
 EXECUTE replace(pg_get_functiondef('public.market_pulse_live()'::regprocedure),
  'FUNCTION public.market_pulse_live()','FUNCTION pg_temp.market_pulse_live_one_by_one()');
END $copy$;
GRANT EXECUTE ON FUNCTION pg_temp.market_pulse_live_one_by_one() TO anon,authenticated,service_role;
\ir ../migrations/20261225024500_market_pulse_live_recent_pages.sql
\ir ../migrations/20261225024500_market_pulse_live_recent_pages.sql
SELECT assert_contract((SELECT proacl FROM pg_proc WHERE oid='public.market_pulse_live()'::regprocedure)
 IS NOT DISTINCT FROM (SELECT proacl FROM pages_acl),'grants unchanged');

-- Even steps: every native observation is the same age. Odd steps: the ages are spread over both halves. The clock is
-- one instant for the whole block, so steps 30 and 60 sit exactly on the edges.
CREATE TEMP TABLE pages_seen(viewer text, k int, board text);
CREATE TEMP TABLE pages_rows AS SELECT id, row_number() OVER (ORDER BY id) n FROM vehicle_observations
 WHERE extraction_method='bat_public_live_v1';
SELECT assert_contract((SELECT count(*)>=5 FROM pages_rows),'native observations to age');
DO $$
DECLARE r record; k int; a jsonb; b jsonb;
BEGIN
 FOR k IN 0..66 LOOP
  UPDATE vehicle_observations o
     SET ingested_at=statement_timestamp()-(CASE WHEN k%2=0 THEN k ELSE (k+p.n*7)%66 END)*interval '30 seconds'
    FROM pages_rows p WHERE p.id=o.id;
  FOR r IN SELECT * FROM plan_viewers LOOP
   PERFORM set_config('request.jwt.claims',CASE WHEN r.sub IS NULL THEN jsonb_build_object('role',r.role)
    ELSE jsonb_build_object('role',r.role,'sub',r.sub) END::text,true);
   PERFORM set_config('request.jwt.claim.sub',coalesce(r.sub,''),true);
   PERFORM set_config('request.jwt.claim.role',r.role,true);
   EXECUTE format('SET LOCAL ROLE %I',r.role);
   SELECT public.market_pulse_live(),pg_temp.market_pulse_live_one_by_one() INTO a,b;
   RESET ROLE;
   IF a::text IS DISTINCT FROM b::text THEN RAISE EXCEPTION 'market_pulse_live changed for % at step %',r.label,k; END IF;
   INSERT INTO pages_seen VALUES (r.label,k,jsonb_build_array(a->'auctions',a->'native_state')::text);
  END LOOP;
 END LOOP;
END $$;
SELECT assert_contract((SELECT count(*)=67*(SELECT count(*) FROM plan_viewers) FROM pages_seen),'every age for every viewer');
SELECT assert_contract((SELECT bool_and(n>=4) FROM (SELECT count(DISTINCT board) n FROM pages_seen GROUP BY viewer) d),
 'the board changes with the age of its observations');
SELECT assert_contract((SELECT count(*)=0 FROM pages_seen x JOIN pages_seen y USING (viewer) WHERE x.k=58 AND y.k=60 AND x.board=y.board),
 'the board drops observations at exactly 30 minutes');
SELECT viewer, count(DISTINCT board) boards FROM pages_seen GROUP BY viewer ORDER BY viewer;
SELECT 'market pulse live recent pages contract passed' AS result;
