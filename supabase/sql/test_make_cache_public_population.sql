-- Disposable PG17, run from the repo root. Test the real make reader,
-- existing permissions and daily refresh against synthetic views.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION public.assert_true(boolean,text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF $1 IS NOT TRUE THEN RAISE EXCEPTION '%',$2; END IF; END $$;

CREATE VIEW public.vehicles AS
 SELECT md5(i::text)::uuid id, 'Sample' make, 'M' model, 2000+i AS year,
   'auction' platform_source, i<>4 is_for_sale, CASE WHEN i<>10 THEN i*1000 END sale_price,
   CASE WHEN i=9 THEN 10000 END sale_price_usd, i<>5 is_public,
   CASE WHEN i=6 THEN now() END deleted_at, CASE WHEN i=7 THEN 'non_vehicle_item' END listing_kind,
   now()-i*interval '1 hour' sale_date, NULL::text primary_image_url, 100 mileage, 0 heat_score,
   1000 asking_price, NULL::integer current_value, 'x' discovery_source, now()-i*interval '1 hour' created_at
 FROM generate_series(1,10) i;
CREATE VIEW public.vehicle_events AS SELECT md5(i::text)::uuid vehicle_id, 'verified' price_verification
 FROM generate_series(1,9) i WHERE i<>8;
CREATE VIEW public.vehicle_valuation_feed AS SELECT id vehicle_id, 0 nuke_estimate FROM public.vehicles;
-- Untrusted, dirty, changed price and missing verdict respectively on 1..4.
-- 8 lacks a verification, 9 is trusted and 10 has no price.
CREATE VIEW public.vehicle_sale_price_trust AS
 SELECT md5(i::text)::uuid vehicle_id, CASE WHEN i=3 THEN -1 ELSE i*1000 END sale_price, i=1 untrusted
 FROM unnest(ARRAY[1,2,3,9]) i;
CREATE VIEW public.vehicle_sale_price_trust_dirty AS SELECT md5('2')::uuid vehicle_id;
CREATE FUNCTION public.vehicle_sale_price_untrusted(uuid,int) RETURNS boolean LANGUAGE sql STABLE
 AS 'SELECT $2 IN (1000,2000,3000,4000,8000)';
GRANT SELECT ON public.vehicles, public.vehicle_events, public.vehicle_valuation_feed TO anon;

-- Reuse the original table, grants and routines without scheduling the job.
\set original `sed -n '/^create table if not exists public.popup_make_stats/,/^do \$cron\$/p' supabase/migrations/20261202180000_popup_make_stats_fold.sql | sed '$d'`
:original
\ir ../migrations/20261221184200_popup_make_live_population.sql
\ir ../migrations/20261221212200_make_cache_public_population_backfill.sql
\ir ../migrations/20261221212200_make_cache_public_population_backfill.sql
SELECT assert_true(
 has_function_privilege('service_role','popup_make_stats_refresh(int,int,int)','EXECUTE') AND
 NOT has_function_privilege('anon','popup_make_stats_refresh(int,int,int)','EXECUTE') AND
 NOT has_function_privilege('authenticated','popup_make_stats_refresh(int,int,int)','EXECUTE'),
 'only the service may invoke the refresh');

BEGIN;
-- Move the release instant to two hours ago in this transaction. Keep
-- exercising the first day window even when CI runs well after the release.
DO $$ BEGIN
 EXECUTE replace(pg_get_functiondef('popup_make_stats_refresh(int,int,int)'::regprocedure),
    '2026-12-21 19:30:00+00', to_char((now()-interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS')||'+00');
END $$;
SET LOCAL ROLE anon;
SELECT popup_make_intel('Sample') AS fallback \gset
RESET ROLE;
INSERT INTO public.popup_make_stats (make, vehicle_count, total, computed_at)
 VALUES ('Sample',7,9,now()-interval '3 hours'), ('Fresh',8,8,now()-interval '1 hour'),
        ('Older',10,10,now()-interval '30 hours'), ('New',3,NULL,NULL);
SELECT assert_true(popup_make_stats_refresh(1)=1,'one make per requested batch');
SELECT assert_true((SELECT total=0 AND computed_at=now() FROM popup_make_stats WHERE make='New'),'uncached first');
SELECT assert_true(popup_make_stats_refresh(1)=1,'oldest batch');
SELECT assert_true((SELECT total=0 AND computed_at=now() FROM popup_make_stats WHERE make='Older'),'oldest next');
SET LOCAL ROLE anon;
SELECT assert_true((popup_make_intel('Sample')->>'total')::int=9,'old fold stays available until its turn');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT assert_true(popup_make_stats_refresh()=1,'only the recent pre-release fold is still due');
RESET ROLE;
SELECT assert_true(popup_make_stats_refresh()=0,'all current makes skip');
SELECT assert_true((SELECT total=8 AND computed_at=now()-interval '1 hour' FROM popup_make_stats WHERE make='Fresh'),
  'preserve current computation');
SET LOCAL ROLE anon;
SELECT popup_make_intel('Sample') AS cached \gset
SELECT assert_true((:'cached'::jsonb-'price_scatter')=(:'fallback'::jsonb-'price_scatter')
  AND (:'cached'::jsonb->'price_scatter') @> (:'fallback'::jsonb->'price_scatter')
  AND (:'fallback'::jsonb->'price_scatter') @> (:'cached'::jsonb->'price_scatter'),
  'anonymous fold and live path agree including randomized points');
SELECT assert_true((:'cached'::jsonb->>'total')::int=7 AND (:'cached'::jsonb->>'for_sale')::int=6
  AND (:'cached'::jsonb#>>'{top_models,0,avg_price}')::int=9000
  AND (:'cached'::jsonb#>>'{sources,0,cnt}')::int=7
  AND jsonb_array_length(:'cached'::jsonb->'recent_sales')=2
  AND jsonb_array_length(:'cached'::jsonb->'price_scatter')=2,
  'public vehicles and trusted prices only');
ROLLBACK;

BEGIN;
-- On the following day only the ordinary 24-hour window should matter.
DO $$ BEGIN
 EXECUTE replace(pg_get_functiondef('popup_make_stats_refresh(int,int,int)'::regprocedure),
    '2026-12-21 19:30:00+00', to_char((now()-interval '36 hours') AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS')||'+00');
END $$;
INSERT INTO public.popup_make_stats(make, vehicle_count, total, computed_at)
  VALUES ('Sample',7,7,now()-interval '3 hours'), ('Another',10,10,now()-interval '25 hours');
SELECT assert_true(popup_make_stats_refresh(2)=1, 'daily refresh after cutoff');
SELECT assert_true((SELECT computed_at=now()-interval '3 hours' FROM popup_make_stats WHERE make='Sample'),
  'current make stays untouched');
SELECT assert_true(popup_make_stats_refresh(2)=0, 'early exit after daily batch');
ROLLBACK;
