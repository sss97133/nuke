-- Fresh disposable PostgreSQL only. No listing testimony.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.classified_asks_live') IS NOT NULL
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable PG17'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE TABLE public.classified_asks_live AS
 SELECT md5('car-'||n)::uuid vehicle_id,
        CASE WHEN n%4=0 THEN 'craigslist' ELSE 'example' END source_platform,
        jsonb_build_object('url','https://www.craigslist.org/view/d/place-'||n||'/'||md5('ad-'||n)) card,
        now()+interval '1 day' live_until
 FROM generate_series(1,92000) n;
ALTER TABLE public.classified_asks_live ADD PRIMARY KEY(vehicle_id);
ALTER TABLE public.classified_asks_live ENABLE ROW LEVEL SECURITY;
CREATE POLICY ask_read ON public.classified_asks_live FOR SELECT TO anon USING (true);
GRANT SELECT ON public.classified_asks_live TO anon;
ANALYZE public.classified_asks_live;

CREATE TEMP TABLE saved_board_acl AS
  SELECT oid,relowner,relacl,relrowsecurity,relforcerowsecurity FROM pg_class WHERE oid='public.classified_asks_live'::regclass;
\ir ../migrations/20261230055323_classified_craigslist_share_lookup.sql
CREATE TEMP TABLE saved_board_index AS SELECT 'public.classified_asks_live_craigslist_share'::regclass::oid AS oid;
\ir ../migrations/20261230055323_classified_craigslist_share_lookup.sql
ANALYZE public.classified_asks_live;
DO $$ BEGIN
  ASSERT (SELECT oid='public.classified_asks_live_craigslist_share'::regclass::oid FROM saved_board_index),
    'replay must not rebuild the index';
END $$;
SET ROLE anon;
DO $test$
DECLARE p json;
BEGIN
  EXECUTE $q$EXPLAIN (FORMAT JSON) SELECT 1 FROM public.classified_asks_live peer
     WHERE peer.source_platform='craigslist'
       AND split_part(peer.card->>'url','/',7)=md5('ad-1000')
       AND peer.vehicle_id<>md5('car-540')::uuid AND peer.live_until>now() OFFSET 0$q$ INTO STRICT p;
  ASSERT p::text LIKE '%classified_asks_live_craigslist_share%', 'signed-out share check stays indexed';
  ASSERT (SELECT count(*)=1 FROM public.classified_asks_live peer WHERE peer.source_platform='craigslist'
     AND split_part(peer.card->>'url','/',7)=md5('ad-1000') AND peer.live_until>now()
     AND peer.vehicle_id<>md5('car-540')::uuid);
  ASSERT NOT EXISTS (SELECT FROM public.classified_asks_live peer WHERE peer.source_platform='craigslist'
     AND split_part(peer.card->>'url','/',7)=md5('ad-1001'));
END $test$;
RESET ROLE;
\ir ../rollbacks/20261230055323_classified_craigslist_share_lookup_down.sql
\ir ../rollbacks/20261230055323_classified_craigslist_share_lookup_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.classified_asks_live_craigslist_share') IS NULL;
  ASSERT (SELECT ROW(c.relowner,c.relacl,c.relrowsecurity,c.relforcerowsecurity)
      IS NOT DISTINCT FROM ROW(s.relowner,s.relacl,s.relrowsecurity,s.relforcerowsecurity)
    FROM saved_board_acl s JOIN pg_class c USING(oid));
  ASSERT (SELECT count(*)=92000 FROM public.classified_asks_live);
END $$;
