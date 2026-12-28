-- Disposable PG17 only (database name dm_refinement_*), run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_pulse_identity -f supabase/sql/test_market_pulse_live_snapshot_identity.sql
-- Contract for 20261213040100_market_pulse_live_snapshot_identity.sql on the BaT board fixture (applied and
-- refused identity links; native overlay). Requires: with identity_candidates built from the current state,
-- market_pulse_live returns what the previous body returned for anon, an untied authenticated user, an owner and
-- service_role; a row with no identity_candidates gives the same; a snapshot an hour old is served, not rebuilt;
-- a candidate whose episode clock has passed is dropped; with no snapshot row the board is built in the reader;
-- grants are unchanged, a visitor cannot write the snapshot or run the refresh; a second apply is a no-op.
\set ON_ERROR_STOP on
\ir test_market_pulse_live_anon_plan.sql

DO $copy$
DECLARE def text:=pg_get_functiondef('public.market_pulse_live()'::regprocedure);
BEGIN
 ASSERT strpos(def,'stable_episodes AS MATERIALIZED')>0 AND strpos(def,'market_pulse_live_identity_candidates')=0,
  'fixture carries the previous body';
 EXECUTE replace(def,'FUNCTION public.market_pulse_live()','FUNCTION pg_temp.market_pulse_live_before_identity()');
END $copy$;
CREATE TEMP TABLE identity_acl AS SELECT proacl FROM pg_proc WHERE oid='public.market_pulse_live()'::regprocedure;

\ir ../migrations/20261213040100_market_pulse_live_snapshot_identity.sql
\ir ../migrations/20261213040100_market_pulse_live_snapshot_identity.sql

SELECT assert_contract((SELECT proacl FROM pg_proc WHERE oid='public.market_pulse_live()'::regprocedure)
 IS NOT DISTINCT FROM (SELECT proacl FROM identity_acl),'grants unchanged');
SELECT assert_contract(strpos(pg_get_functiondef('public.market_pulse_live()'::regprocedure),'stable_episodes')=0
 AND strpos(pg_get_functiondef('public.market_pulse_live()'::regprocedure),'interval ''5 minutes''')=0,
 'the reader no longer probes per lot or rebuilds on age');
SELECT assert_contract((SELECT identity_candidates IS NULL FROM market_pulse_live_snapshot WHERE id=1),
 'the row built before the migration has no candidates');

CREATE OR REPLACE FUNCTION pg_temp.identity_same(p_state text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; a jsonb; b jsonb;
BEGIN
 FOR r IN SELECT * FROM plan_viewers LOOP
  PERFORM set_config('request.jwt.claims',CASE WHEN r.sub IS NULL THEN jsonb_build_object('role',r.role)
   ELSE jsonb_build_object('role',r.role,'sub',r.sub) END::text,true);
  PERFORM set_config('request.jwt.claim.sub',coalesce(r.sub,''),true);
  PERFORM set_config('request.jwt.claim.role',r.role,true);
  EXECUTE format('SET LOCAL ROLE %I',r.role);
  SELECT public.market_pulse_live(),pg_temp.market_pulse_live_before_identity() INTO a,b;
  RESET ROLE;
  IF a::text IS DISTINCT FROM b::text THEN
   RAISE EXCEPTION 'market_pulse_live changed for % in state %',r.label,p_state;
  END IF;
  IF jsonb_array_length(a->'auctions')=0 THEN RAISE EXCEPTION 'empty board in state %',p_state; END IF;
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.market_pulse_live_before_identity() TO anon,authenticated,service_role;

-- A row from before the migration: the reader computes the candidates itself.
UPDATE market_pulse_live_snapshot SET built_at=now();
BEGIN; SELECT pg_temp.identity_same('no stored candidates'); COMMIT;

-- The refresh stores them; the reader reads them.
SELECT public.refresh_market_pulse_live_snapshot();
SELECT assert_contract((SELECT jsonb_array_length(identity_candidates)>=2 FROM market_pulse_live_snapshot WHERE id=1),
 'the refresh stores the candidates');
SELECT assert_contract((SELECT identity_candidates=public.market_pulse_live_identity_candidates(payload)
 FROM market_pulse_live_snapshot WHERE id=1),'stored candidates are the function of the stored payload');
BEGIN; SELECT pg_temp.identity_same('stored candidates, applied alias'); COMMIT;
DO $$ BEGIN ASSERT public.market_pulse_live()#>>'{identity_links,https://bringatrailer.com/listing/relisted-217,applied}'
 ='true','an applied link is served from the stored candidates'; END $$;

-- A second locator row for lot 217 in the payload: the refusal still comes from the reader's own test.
UPDATE market_pulse_live_snapshot SET payload=jsonb_set(payload,'{auctions}',payload->'auctions'||
 (SELECT jsonb_agg(jsonb_set(a,'{0}','"00000000-0000-0000-0000-000000000399"')) FROM jsonb_array_elements(payload->'auctions') a
  WHERE a->>10='https://bringatrailer.com/listing/relisted-217'));
UPDATE market_pulse_live_snapshot SET identity_candidates=public.market_pulse_live_identity_candidates(payload);
BEGIN; SELECT pg_temp.identity_same('ambiguous inventory locator'); COMMIT;
DO $$ BEGIN ASSERT public.market_pulse_live()#>>'{identity_links,https://bringatrailer.com/listing/relisted-217,refusal_reason}'
 ='ambiguous_inventory_locator','the refusal state is reached'; END $$;

-- A snapshot an hour old is served as stored: same board as when fresh, and no build in the reader.
BEGIN;
CREATE TEMP TABLE fresh_board ON COMMIT DROP AS SELECT public.market_pulse_live() board;
UPDATE market_pulse_live_snapshot SET built_at=now()-interval '1 hour',
 payload=jsonb_set(payload,'{source}','"stored snapshot"');
SELECT assert_contract(public.market_pulse_live()->>'source'='stored snapshot','an hour-old snapshot is served, not rebuilt');
SELECT assert_contract((public.market_pulse_live()-'source')::text=((SELECT board FROM fresh_board)-'source')::text,
 'and it is the same board');
ROLLBACK;

-- A candidate whose episode ended after the build drops out of the links.
BEGIN;
UPDATE market_pulse_live_snapshot SET identity_candidates=(SELECT jsonb_agg(
 CASE WHEN x->>1='https://bringatrailer.com/listing/relisted-200' THEN jsonb_set(x,'{6}',to_jsonb(now()-interval '1 second')) ELSE x END)
 FROM jsonb_array_elements(identity_candidates) x);
SELECT assert_contract(public.market_pulse_live()->'identity_links'->'https://bringatrailer.com/listing/relisted-200' IS NULL,
 'an ended episode is no longer a link');
ROLLBACK;

-- No snapshot row: the reader builds, as before.
BEGIN;
DELETE FROM market_pulse_live_snapshot;
SELECT assert_contract(jsonb_array_length(public.market_pulse_live()->'auctions')>0,'with no snapshot the board is built now');
ROLLBACK;

-- A visitor reads the board; the snapshot and the refresh stay closed to them.
SELECT assert_contract(has_function_privilege('anon','public.market_pulse_live_identity_candidates(jsonb)','EXECUTE')
 AND NOT has_function_privilege('anon','public.refresh_market_pulse_live_snapshot()','EXECUTE')
 AND NOT has_table_privilege('anon','public.market_pulse_live_snapshot','INSERT,UPDATE,DELETE'),
 'anon can run the candidates function, not the refresh, and cannot write the snapshot');
SELECT 'market pulse live snapshot identity contract passed' AS result;

-- 20261228170325 derives units before identity remapping and emits only the
-- active listings. Continued coverage of the original SQL form of these readers.
CREATE FUNCTION public.external_auction_bid_currency(text,text) RETURNS text LANGUAGE sql
  IMMUTABLE AS $$ SELECT CASE WHEN $2='a sterling bid' THEN 'GBP' END $$;
CREATE TEMP TABLE saved_units_acl AS
  SELECT oid,proacl,prosecdef,md5(prosrc) body FROM pg_proc
  WHERE oid IN ('market_pulse_live()'::regprocedure,'market_pulse_live_build()'::regprocedure);
GRANT SELECT ON saved_units_acl TO anon;
\ir ../migrations/20261228170325_pulse_listing_units.sql
\ir ../migrations/20261228170325_pulse_listing_units.sql
-- Project a set of source currencies onto this test's existing synthetic vehicles.
ALTER TABLE public.vehicles RENAME TO vehicles_before_units;
DO $$
DECLARE cols text;
BEGIN
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
    WHERE attrelid='public.vehicles_before_units'::regclass AND attnum>0 AND NOT attisdropped AND attname<>'origin_metadata';
  EXECUTE 'CREATE VIEW public.vehicles AS SELECT ' || cols || $v$,
    coalesce(origin_metadata,'{}'::jsonb) || jsonb_build_object('currency',
      CASE WHEN listing_url LIKE '%/current-1' THEN ' gbp '
           WHEN listing_url LIKE '%/relisted-200' THEN 'EUR'
           WHEN listing_url LIKE '%/relisted-201' THEN ' eur '
           WHEN listing_url LIKE '%/current-6' THEN '??'
           ELSE 'USD' END) AS origin_metadata,
    CASE WHEN right(id::text,6) BETWEEN '000200' AND '000207' THEN 'reserve_not_met' END AS auction_outcome
    FROM public.vehicles_before_units$v$;
END $$;
GRANT SELECT ON public.vehicles TO anon,authenticated,service_role;
-- The existing snapshot has no units yet, including when a quarter-hour
-- measurement lands before the normal refresh.
SET ROLE anon;
DO $$
DECLARE b jsonb := public.market_pulse_live();
BEGIN
 ASSERT b->'bid_units'->>'https://bringatrailer.com/listing/current-1'='GBP','old snapshot bridge';
 ASSERT b->'bid_units'->>'https://bringatrailer.com/listing/current-6' IS NULL,'unrecognized unit stays unknown';
END $$;
RESET ROLE;
SELECT public.refresh_market_pulse_live_snapshot();
SET ROLE anon;
DO $$
DECLARE b jsonb := public.market_pulse_live(); r text:='https://bringatrailer.com/listing/';
BEGIN
 ASSERT b->'bid_units'->>(r||'current-1')='GBP','the listing unit travels beside the amount';
 ASSERT b->'bid_units'->>(r||'current-6') IS NULL,'a bad code is unknown';
 ASSERT b->'bid_units'->>(r||'relisted-200')='EUR','the locator retains its unit after a change of identity';
 ASSERT (b->'identity_links'->(r||'relisted-200')->>'applied')::boolean, 'the relist still resolves';
 ASSERT NOT EXISTS (SELECT FROM jsonb_object_keys(b->'bid_units') u
   WHERE NOT EXISTS (SELECT FROM jsonb_array_elements(b->'auctions') a WHERE rtrim(a->>10,'/')=u)),
   'no stale, retired or unavailable listing URL in the map';
 ASSERT NOT EXISTS (SELECT FROM jsonb_array_elements(b->'auctions') a WHERE jsonb_array_length(a)<>jsonb_array_length(b->'columns')),
    'no new position in the auction array';
 ASSERT NOT EXISTS (SELECT FROM saved_units_acl s LEFT JOIN pg_proc p ON p.oid=s.oid
     WHERE p.oid IS NULL OR p.proacl IS DISTINCT FROM s.proacl OR p.prosecdef<>s.prosecdef),'access unchanged';
END $$;
RESET ROLE;
-- A native frame may be a comment or a clock update without a monetary
-- amount. The exact relist is still open when its original inventory slot
-- expires. Keep that listing's currency, never the older car's dollar unit.
BEGIN;
UPDATE market_pulse_live_snapshot
   SET payload=jsonb_set(payload,'{bid_units}',(payload->'bid_units')-'https://bringatrailer.com/listing/relisted-201');
CREATE TEMP TABLE no_inventory AS SELECT public.market_pulse_live() AS board;
GRANT SELECT ON no_inventory TO anon;
\ir ../migrations/20261228181530_extended_listing_units.sql
\ir ../migrations/20261228181530_extended_listing_units.sql
SET ROLE anon;
DO $$
DECLARE b jsonb:=public.market_pulse_live(); r text:='https://bringatrailer.com/listing/relisted-201';
BEGIN
 ASSERT (SELECT board->'bid_units'->>r FROM no_inventory) IS NULL,'precondition: the catalog no longer names this active lot';
 ASSERT b->'bid_units'->>r='EUR','currency from the admitted relist after late bidding';
 ASSERT b#>>'{native_state,00000000-0000-0000-0000-000000000201,currency}'='EUR','native state and visible lot agree';
 ASSERT (SELECT board->'auctions' FROM no_inventory)=b->'auctions','no lot count, bid, identity or clock changes';
 ASSERT NOT EXISTS (SELECT FROM saved_units_acl s LEFT JOIN pg_proc p ON p.oid=s.oid
     WHERE p.oid IS NULL OR p.proacl IS DISTINCT FROM s.proacl OR p.prosecdef<>s.prosecdef),'access unchanged';
END $$;
RESET ROLE;
UPDATE market_pulse_live_snapshot SET payload=jsonb_set(payload,
 '{bid_units,https://bringatrailer.com/listing/relisted-201}','"GBP"');
SET ROLE anon;
DO $$ BEGIN
 ASSERT public.market_pulse_live()#>>'{bid_units,https://bringatrailer.com/listing/relisted-201}' IS NULL,
   'contradictory claims on the same listing still withhold the unit';
END $$;
RESET ROLE;
\ir ../rollbacks/20261228181530_extended_listing_units_down.sql
ROLLBACK;
\ir helpers/board_prior_lot_contract.sql
\ir ../rollbacks/20261228170325_pulse_listing_units_down.sql
DO $$ BEGIN
 ASSERT (SELECT bool_and(s.body=md5(p.prosrc)) FROM saved_units_acl s JOIN pg_proc p ON p.oid=s.oid),'undo restores both readers';
END $$;
