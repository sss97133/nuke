-- Fresh PG17 only. Reuse the pre-finds reader, cabinet cases and masked observations.
-- scripts/ci/run-db-contracts.sh test_classified_private_seller_scope.sql
\set ON_ERROR_STOP on
\ir test_vehicle_card_cohort_newest_cabinet.sql
ALTER TABLE public.classified_asks_live ADD PRIMARY KEY (vehicle_id),
  ADD UNIQUE (observation_id), ADD witnessed_at timestamptz;
ALTER TABLE public.vehicles ADD is_public boolean DEFAULT true, ADD deleted_at timestamptz;
UPDATE public.vehicles SET is_public=false WHERE id=md5('5')::uuid;
UPDATE public.vehicles SET deleted_at=now() WHERE id=md5('6')::uuid;
-- Each synthetic observation key occurs once in the folded fixture.
CREATE TABLE public.vehicle_card_claims (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id),
  observation_id uuid REFERENCES public.classified_asks_live(observation_id),
  seller_type text, source_url text, title_status text);
ALTER TABLE public.vehicle_card_claims ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_claims ON public.vehicle_card_claims FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT FROM public.vehicles v WHERE v.id=vehicle_card_claims.vehicle_id
                 AND v.is_public AND v.deleted_at IS NULL));
GRANT SELECT ON public.vehicle_card_claims TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated;
\ir ../migrations/20261213132631_classified_ask_finds.sql

-- Only 1, 2 and 3 have a visible private declaration for the exact ad.
-- Car 3 is outside 72 h. A dealer also qualifies on price alone.
WITH samples AS (
  SELECT i, CASE WHEN i=3 THEN 120 WHEN i=19 THEN 721 ELSE i END age,
    CASE WHEN i=16 THEN 'https://example.invalid/itm/16' ELSE 'https://www.ebay.com/itm/'||i END url,
    jsonb_build_object('thin',false,'n',10,'at_or_below',1,'year_from',1980,
      'year_to',1980,'p25',150,'p50',170,'p75',220,'as_of',now()) j
  FROM generate_series(1,20) i
)
UPDATE public.classified_asks_live a SET
  source_platform=CASE WHEN i=15 THEN 'craigslist' ELSE 'ebay_motors' END,
  seen_at=now()-age*interval '1 hour', listed_at=now()-age*interval '1 hour',
  live_until=CASE WHEN i=20 THEN now()-interval '1 hour' ELSE live_until END,
  witnessed_at=now(), sold_positioned=i IN (1,4), asked_positioned=true, position_share=0.1,
  card=card||jsonb_build_object('source',CASE WHEN i=9 THEN 'other' ELSE 'ebay_motors' END,
    'observation_id',CASE WHEN i=12 THEN md5('1')::uuid ELSE observation_id END,
    'event_id',CASE WHEN i=11 THEN md5('1')::uuid ELSE event_id END,
    'vehicle_id',CASE WHEN i=10 THEN md5('1')::uuid ELSE vehicle_id END,
    'url',url,'image','https://fixture.invalid/photo','price_kind','buy_it_now',
    'asking_price',current_price,'year',year,'witnessed_at',now(),'live_until',live_until,
    'position',jsonb_build_object('basis','asked','family','Truck','family_id',family_id,'sold',j,'asked',j))
FROM samples WHERE vehicle_id=md5(i::text)::uuid;
INSERT INTO public.vehicle_card_claims
SELECT vehicle_id,CASE WHEN i=7 THEN md5('1')::uuid ELSE observation_id END,
       CASE i WHEN 4 THEN 'dealer' WHEN 13 THEN 'likely_private' WHEN 14 THEN NULL ELSE 'private seller' END,
       (card->>'url')||CASE i WHEN 8 THEN '1' WHEN 17 THEN '?old' ELSE '' END,'clean'
FROM public.classified_asks_live JOIN generate_series(1,20) i ON vehicle_id=md5(i::text)::uuid
WHERE i<>18;
-- The remaining asks have no declarations. Cache the population so the
-- access counters below isolate selection and card hydration.
INSERT INTO public.classified_asks_live
  (vehicle_id,event_id,source_platform,seen_at,listed_at,live_until,card)
SELECT md5(i::text)::uuid,md5((-i)::text)::uuid,'ebay_motors',now(),now(),now()+interval '1 day',
  jsonb_build_object('vehicle_id',md5(i::text)::uuid,'padding',repeat('x',1000))
FROM generate_series(101,6100) i;
ANALYZE public.classified_asks_live;
ANALYZE public.vehicle_card_claims;
INSERT INTO public.platform_config VALUES ('classified_asks_live_fold_state',now());
INSERT INTO public.classified_ask_board_population
SELECT 720,now(),(b->>'newest_at')::timestamptz,(b->>'newest_seen_at')::timestamptz,b->'population'
FROM (SELECT public.classified_ask_board_population_of(720) b OFFSET 0) p;

CREATE TEMP VIEW calls WITH (security_invoker=true) AS
SELECT public.classified_ask_finds(false,true,p_hours=>720,p_limit=>40)-omit AS phone,
       public.classified_ask_finds(false,true,p_hours=>72,p_limit=>60)-omit AS browser,
       public.classified_ask_finds(false,true,p_hours=>24)-omit AS short_window,
       public.classified_ask_finds(false,true,p_hours=>720,p_sources=>ARRAY['craigslist'])-omit AS other,
       public.classified_ask_finds(false,true,p_hours=>720,p_limit=>1,p_offset=>1,p_sort=>'price')-omit AS by_price,
       public.classified_ask_finds(false,true,p_hours=>720,p_before_listed_at=>listed_at,
         p_before_id=>event_id,p_new_since=>listed_at-interval '30 minutes')-omit AS next_page,
       public.classified_ask_finds(true,true,p_hours=>72)-omit AS combined,
       public.classified_ask_finds(true,false,p_hours=>72)-omit AS leads,
       public.classified_ask_board(p_hours=>720,p_cabinet=>1::smallint)-omit AS top_case
FROM public.classified_asks_live, (SELECT ARRAY['as_of','since','population_as_of'] omit) x
WHERE vehicle_id=md5('1')::uuid;
GRANT SELECT ON calls TO anon,authenticated;
SELECT oid AS target,proowner AS owner_id,proacl::text AS acl,md5(pg_get_functiondef(oid)) AS original
FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='classified_ask_finds' \gset
SET ROLE anon;
SELECT to_jsonb(c) AS visitor FROM calls c \gset
RESET ROLE;
SET ROLE authenticated;
SELECT to_jsonb(c) AS member FROM calls c \gset
RESET ROLE;

\ir ../migrations/20261213143307_classified_private_seller_scope.sql
\ir ../migrations/20261213143307_classified_private_seller_scope.sql
SELECT pg_temp.ok('same identity, grants, stability, invoker and custom plan',
  proowner=:owner_id AND proacl::text=:'acl' AND NOT prosecdef AND provolatile='s'
  AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'])
FROM pg_proc WHERE oid=:target;
SELECT pg_stat_force_next_flush();
SELECT seq_scan AS scans,idx_tup_fetch AS fetches FROM pg_stat_all_tables
WHERE relid='public.classified_asks_live'::regclass \gset
SET ROLE anon;
SELECT pg_temp.ok('three exact claims selected before paging',b->>'matching'='3'
  AND b#>>'{rows,0,vehicle_id}'=md5('1')::uuid::text
  AND b#>>'{rows,1,vehicle_id}'=md5('2')::uuid::text AND b#>'{rows,1,listing_mileage}'='null'::jsonb
  AND b#>>'{rows,2,vehicle_id}'=md5('3')::uuid::text)
FROM (SELECT public.classified_ask_finds(false,true,p_hours=>720,p_limit=>40) b OFFSET 0) s;
RESET ROLE;
SELECT pg_stat_force_next_flush();
SELECT pg_temp.ok('ask lookups bounded by declared IDs and page size',
  seq_scan=:scans AND idx_tup_fetch-:fetches BETWEEN 3 AND 23)
FROM pg_stat_all_tables WHERE relid='public.classified_asks_live'::regclass;
SET ROLE anon;
SELECT pg_temp.ok('unchanged anonymous pages, price leads, disclosures and clocks',
  to_jsonb(c)=:'visitor'::jsonb AND browser->>'matching'='2' AND other->>'matching'='0'
  AND next_page->>'new_since'='1' AND next_page#>>'{rows,0,vehicle_id}'=md5('2')::uuid::text
  AND leads->>'matching'='2' AND leads#>>'{rows,1,seller_type}'='dealer'
  AND combined->>'matching'='1' AND combined#>>'{rows,0,seller_type}'='private seller')
FROM calls c;
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.ok('unchanged signed-in results',to_jsonb(c)=:'member'::jsonb) FROM calls c;
RESET ROLE;
DROP VIEW pg_temp.calls;
UPDATE public.vehicles SET is_public=false WHERE id IN (SELECT vehicle_id FROM public.vehicle_card_claims);
SET ROLE anon;
SELECT pg_temp.ok('empty visible set returns no sellers',
  public.classified_ask_finds(false,true,p_hours=>720)->'rows'='[]'::jsonb);
RESET ROLE;

\ir ../rollbacks/20261213143307_classified_private_seller_scope_down.sql
\ir ../rollbacks/20261213143307_classified_private_seller_scope_down.sql
SELECT pg_temp.ok('exact rollback and grants', md5(pg_get_functiondef(oid))=:'original'
  AND proacl::text=:'acl' AND proowner=:owner_id) FROM pg_proc WHERE oid=:target;
\ir ../rollbacks/20261213132631_classified_ask_finds_down.sql
