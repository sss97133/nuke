-- Isolated PostgreSQL 17 only. scripts/ci/run-db-contracts.sh test_market_pace_members.sql
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL OR to_regclass('public.mv_family_sales') IS NOT NULL THEN
    RAISE EXCEPTION 'Use an empty disposable database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET TIME ZONE 'UTC';
SET plpgsql.check_asserts = on;

-- Use the actual pace reader and snapshot path. The identity and media
-- fixtures expose only the columns needed to exercise the eligibility gates.
CREATE TABLE public.treemap_refreshes(refreshed_at timestamptz, populations jsonb);
INSERT INTO public.treemap_refreshes VALUES (current_date::timestamptz, '{"measured_houses":["B","A","C"]}');
CREATE FUNCTION public.market_measured_houses() RETURNS text[] LANGUAGE sql AS $$ SELECT ARRAY['B','A','C'] $$;
CREATE MATERIALIZED VIEW public.mv_market_settling_days AS SELECT current_date::timestamptz fold_built_at,current_date-1 d,true settling;
CREATE TABLE public.test_cars (
  id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.test_cars(id), listing_kind text DEFAULT 'vehicle', status text DEFAULT 'active'
);
CREATE TABLE public.test_photos (
  id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.test_cars(id), thumbnail_url text, medium_url text, image_url text,
  is_primary boolean DEFAULT true, is_sensitive boolean DEFAULT false, is_external boolean DEFAULT true,
  user_id uuid, is_video boolean DEFAULT false, eligible boolean DEFAULT true, created_at timestamptz DEFAULT current_date::timestamptz
);
CREATE VIEW public.vehicles AS SELECT * FROM public.test_cars;
CREATE TABLE public.test_untrusted(vehicle_id uuid PRIMARY KEY REFERENCES public.test_cars(id), held boolean);
CREATE FUNCTION public.vehicle_sale_price_untrusted_read(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT FROM public.test_untrusted WHERE vehicle_id=$1 AND held)
$$;

CREATE VIEW public.vehicle_images AS SELECT * FROM public.test_photos;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images)
RETURNS boolean LANGUAGE sql STABLE AS $$SELECT ($1).eligible$$;

CREATE TABLE public.test_sales AS
SELECT md5(i::text)::uuid vehicle_id,brand,family_key,1980+i AS year,'Type '||i AS model,
       h AS source,current_date-2-age AS sale_date,amount::bigint usd
FROM (VALUES
  (1,'Make','F','A',0,500), (2,'Make','F','B',0,500), (3,'Make','G','A',0,200),
  (4,'Other','J','B',0,100), (5,'Make','F','A',1,20), (6,'Make','F','A',30,320),
  (7,'Make','F','A',-1,900), (8,'Make','F','Private',0,9999), (9,'Make','G','A',11,30),
  (10,'Other','J','B',365,48), (11,'Other','J','B',420,357), (12,'Make','F','B',426,450),
  (13,'Make','F','B',427,33), (14,'Make','F','B',500,99),
  (15,'Make','F','B',395,199), (16,'Make','F','A',394,98)
) t(i,brand,family_key,h,age,amount);
CREATE MATERIALIZED VIEW public.mv_family_sales AS SELECT * FROM public.test_sales;
CREATE UNIQUE INDEX mv_family_sales_vehicle ON public.mv_family_sales(vehicle_id);
-- The venue resolver moves the fourth record from B to A.
CREATE VIEW public.v_family_sales_by_venue AS
  SELECT vehicle_id,brand,family_key,year,model,CASE WHEN vehicle_id=md5('4')::uuid THEN 'A' ELSE source END AS source,
         sale_date,usd FROM public.mv_family_sales;
INSERT INTO public.test_cars(id) SELECT vehicle_id FROM public.mv_family_sales;
INSERT INTO public.test_photos(vehicle_id,image_url,thumbnail_url,medium_url)
 SELECT md5('1')::uuid,'https://img.example/1','https://img.example/t1','https://img.example/m1';
INSERT INTO public.test_photos(vehicle_id,image_url,eligible)
 VALUES (md5('2')::uuid,'https://img.example/2',false),(md5('3')::uuid,'https://private@img.example/3',true);

\ir ../migrations/20261213025935_market_pace_sample.sql
\ir ../migrations/20261213050022_market_pace_unrounded.sql
\ir ../migrations/20261213072532_market_pace_house_change.sql
\ir ../migrations/20261213083400_market_pace_by_day.sql
-- Import only the snapshot table and reader patch, as in test_market_pace_by_venue.
\set setup `sed -n '/^CREATE TABLE IF NOT EXISTS public.market_pace_series_snapshot (/,/^);/p; /^DO .*patch.*$/,/^.*patch.*;$/p' supabase/migrations/20261213103700_market_pace_series_snapshot.sql`
:setup
\ir ../migrations/20261213171500_market_pace_by_venue.sql
COMMIT;
\ir ../migrations/20261215121000_market_pace_members.sql
\ir ../migrations/20261215121000_market_pace_members.sql

BEGIN;
-- Missing all-market answer must refuse synchronous rebuilds.
DO $$ BEGIN
  ASSERT public.market_pace_members(NULL,NULL,current_date-2,1,current_date::timestamptz,current_date-2)->>'reason'='no_series';
END $$;
INSERT INTO public.market_pace_series_snapshot(scope_key,payload,computed_at,attempted_at)
VALUES (chr(31),public.market_pace_series(NULL,NULL),current_date::timestamptz,current_date::timestamptz);

-- Refreshing a different date or changing legend order must not break a
-- finding if this exact day, measured houses and records have not changed.
DO $test$
DECLARE
  d date := current_date-2;
  t timestamptz := current_date;
  old jsonb := public.market_pace_members(NULL,NULL,d,1,t,d);
  cache jsonb := (SELECT payload FROM public.market_pace_series_snapshot);
BEGIN
  UPDATE public.market_pace_series_snapshot SET payload=cache||jsonb_build_object(
    'as_of',t+interval '1 minute','last_settled',d+1,'houses','["A","C","B"]'::jsonb);
  ASSERT public.market_pace_members(NULL,NULL,d,1,t,d)->>'state'='stale';
  ASSERT public.market_pace_members(NULL,NULL,d,1,t+interval '1 minute',d+1)->'revision'=old->'revision';
  UPDATE public.market_pace_series_snapshot SET payload=cache;
END $test$;
SET LOCAL ROLE anon;
DO $test$
DECLARE
  d date := current_date-2;
  j jsonb; page jsonb; cur jsonb; ids uuid[] := '{}'; i int;
BEGIN
  ASSERT NOT has_table_privilege('public.market_pace_series_snapshot','SELECT');
  ASSERT NOT has_table_privilege('public.vehicles','SELECT');
  j := public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d);
  ASSERT j @> '{"state":"ok","check":"exact","grain":"vehicle_record","n":4,"usd":1300,"next":null}';
  ASSERT j->>'from'=d::text AND j->>'through'=d::text AND j->>'last_settled'=d::text;
  ASSERT j->'scope'='{"brand":null,"family_key":null}'::jsonb AND length(j->>'revision')=64;
  ASSERT j#>>'{rows,0,vehicle_id}'=md5('1')::uuid::text;
  ASSERT j#>>'{rows,0,image_url}'='https://img.example/t1';
  ASSERT j#>'{rows,1,image_url}'='null'::jsonb AND j#>'{rows,2,image_url}'='null'::jsonb;
  ASSERT j#>>'{rows,3,source}'='A' AND j#>'{rows,3,image_url}'='null'::jsonb;
  ASSERT j#>>'{rows,0,model}'='Type 1' AND j#>>'{rows,0,brand}'='Make' AND j#>>'{rows,0,family_key}'='F';

  -- Visit every row across a tie and verify the cursor is scoped and bound
  -- to the last displayed public identity, independent of page size.
  FOR i IN 0..3 LOOP
    page := public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,NULL,false,cur,1);
    ASSERT page->'revision'=j->'revision' AND page#>'{rows,0}'=j->'rows'->i;
    ids := ids||(page#>>'{rows,0,vehicle_id}')::uuid;
    cur := page->'next';
    IF i<3 THEN
      ASSERT cur->>'vehicle_id'=ids[i+1]::text AND cur->'revision'=j->'revision';
      ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,'A',false,cur,1)->>'state'='stale';
      ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,NULL,false,cur||'{"usd":666}',1)->>'state'='stale';
    END IF;
  END LOOP;
  ASSERT cur='null'::jsonb AND cardinality(ARRAY(SELECT DISTINCT unnest(ids)))=4;

  -- Entered, left, rolling, prior-year, weekly and sparse historical rolling.
  ASSERT public.market_pace_members(NULL,NULL,d-30,1,current_date::timestamptz,d) @> '{"n":1,"usd":320}';
  ASSERT public.market_pace_members(NULL,NULL,d,30,current_date::timestamptz,d) @> '{"n":6,"usd":1350,"check":"exact"}';
  ASSERT public.market_pace_members(NULL,NULL,d-1,30,current_date::timestamptz,d) @> '{"n":3,"usd":370}';
  ASSERT public.market_pace_members(NULL,NULL,d-365,30,current_date::timestamptz,d) @> '{"n":2,"usd":146,"check":"exact"}';
  ASSERT public.market_pace_members(NULL,NULL,d-420,7,current_date::timestamptz,d) @> '{"n":2,"usd":807}';
  ASSERT public.market_pace_members(NULL,NULL,d-420,30,current_date::timestamptz,d) @> '{"n":3,"usd":840,"check":"rounded"}';
  ASSERT public.market_pace_members(NULL,NULL,d-420,30,current_date::timestamptz,d,'A',true)->>'reason'='no_point';
  ASSERT public.market_pace_members(NULL,NULL,d-420,1,current_date::timestamptz,d)->>'reason'='no_point';
  ASSERT public.market_pace_members(NULL,NULL,d-3,7,current_date::timestamptz,d)->>'reason'='no_point';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,'A') @> '{"n":3,"usd":800}';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,'A',true) @> '{"n":1,"usd":500}';
  ASSERT public.market_pace_members(NULL,NULL,d,30,current_date::timestamptz,d,'B',true) @> '{"n":5,"usd":850}';
  ASSERT public.market_pace_members(NULL,NULL,d-365,30,current_date::timestamptz,d,'B',true) @> '{"n":1,"usd":98}';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,'C') @> '{"n":0,"usd":0,"rows":[],"next":null}';
  ASSERT public.market_pace_members('Make',NULL,d,1,current_date::timestamptz,d) @> '{"n":3,"usd":1200}';
  ASSERT public.market_pace_members('Make','F',d,1,current_date::timestamptz,d) @> '{"n":2,"usd":1000}';
  ASSERT public.market_pace_members('Make','F',d,1,current_date::timestamptz,d,'B') @> '{"n":1,"usd":500}';

  -- Unknown or incompatible selectors, settling days and badly typed cursors.
  ASSERT public.market_pace_members(NULL,NULL,d+1,1,current_date::timestamptz,d)->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,2,current_date::timestamptz,d)->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,NULL,true)->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,'Private')->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,'F',d,1,current_date::timestamptz,d)->>'state'='unavailable';
  ASSERT public.market_pace_members('Make','missing',d,1,current_date::timestamptz,d)->>'state'='unavailable';
  ASSERT public.market_pace_members('Make'||chr(31),'F',d,1,current_date::timestamptz,d)->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_limit=>25)->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_cursor=>'[]')->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_cursor=>'{"usd":1}')->>'state'='unavailable';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz-interval '1 second',d)->>'state'='stale';
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d+1)->>'state'='stale';
END $test$;
RESET ROLE;

DO $test$
DECLARE
  d date := current_date-2;
  cur jsonb := public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_limit=>1)->'next';
  stale jsonb := '{"state":"stale","reason":"changed"}';
BEGIN
  -- A changed price, or even a change of identity at the same price, prevents
  -- a stale continuation. No cursor, withheld member, or title leaks.
  UPDATE public.test_sales SET usd=201 WHERE vehicle_id=md5('3')::uuid;
  REFRESH MATERIALIZED VIEW public.mv_family_sales;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)=stale;
  UPDATE public.test_sales SET usd=200,vehicle_id=md5('30')::uuid WHERE vehicle_id=md5('3')::uuid;
  INSERT INTO public.test_cars(id) VALUES (md5('30')::uuid);
  REFRESH MATERIALIZED VIEW public.mv_family_sales;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_cursor=>cur)=stale;
  cur := public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_limit=>1)->'next';
  -- A new hold since assembly invalidates both detail and continuation.
  INSERT INTO public.test_untrusted VALUES (md5('1')::uuid,true);
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)=stale;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_cursor=>cur)=stale;
  UPDATE public.test_untrusted SET held=false;
  UPDATE public.test_cars SET is_public=false WHERE id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d,p_cursor=>cur)=stale;
  UPDATE public.test_cars SET is_public=true,deleted_at=current_date::timestamptz WHERE id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)=stale;
  UPDATE public.test_cars SET deleted_at=NULL,listing_kind='non_vehicle_item' WHERE id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)=stale;
  UPDATE public.test_cars SET listing_kind='vehicle',merged_into_vehicle_id=md5('2')::uuid WHERE id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)=stale;
  UPDATE public.test_cars SET merged_into_vehicle_id=NULL WHERE id=md5('1')::uuid;
  UPDATE public.test_photos SET is_sensitive=true WHERE vehicle_id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)#>'{rows,0,image_url}'='null'::jsonb;
  UPDATE public.test_photos SET is_sensitive=false,user_id=gen_random_uuid() WHERE vehicle_id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)#>'{rows,0,image_url}'='null'::jsonb;
  UPDATE public.test_photos SET user_id=NULL,thumbnail_url='https://name:secret@img.example/1' WHERE vehicle_id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)#>>'{rows,0,image_url}'='https://img.example/m1';
  UPDATE public.test_photos SET thumbnail_url='',medium_url='https://img.example/m1?token=abc' WHERE vehicle_id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)#>>'{rows,0,image_url}'='https://img.example/1';
  UPDATE public.test_photos SET image_url=NULL,thumbnail_url='https://img.example/t1' WHERE vehicle_id=md5('1')::uuid;
  ASSERT public.market_pace_members(NULL,NULL,d,1,current_date::timestamptz,d)#>'{rows,0,image_url}'='null'::jsonb;
END $test$;

SET LOCAL ROLE authenticated;
DO $$ BEGIN
  ASSERT public.market_pace_members(NULL,NULL,current_date-2,1,current_date::timestamptz,current_date-2)->>'state'='ok';
END $$;
RESET ROLE;
ROLLBACK;
\ir ../rollbacks/20261215121000_market_pace_members_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.mv_family_sales_pace_date') IS NULL;
  ASSERT NOT EXISTS (SELECT FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='market_pace_members');
END $$;
