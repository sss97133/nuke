-- Empty disposable PG17 only. Source-shaped views contain synthetic values;
-- no testimony or prediction rows are written.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
    OR to_regclass('public.hammer_predictions') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable PG17 database';
 END IF;
END $$;
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon,authenticated,service_role;

CREATE VIEW public.vehicles AS SELECT * FROM (VALUES
 ('00000000-0000-4000-8000-000000000101'::uuid,true,NULL::timestamptz,'car','auction_live','bringatrailer','https://bringatrailer.com/listing/current',now()+interval '1 day'),
 ('00000000-0000-4000-8000-000000000102'::uuid,true,NULL::timestamptz,'car','auction_live','bringatrailer','https://bringatrailer.com/listing/no-fallback',now()+interval '1 day'),
 ('00000000-0000-4000-8000-000000000103'::uuid,false,NULL::timestamptz,'car','auction_live','bringatrailer','https://bringatrailer.com/listing/private',now()+interval '1 day'),
 ('00000000-0000-4000-8000-000000000104'::uuid,true,NULL::timestamptz,'car','auction_live','pcarmarket','https://pcarmarket.test/one',now()+interval '1 day'),
 ('00000000-0000-4000-8000-000000000105'::uuid,true,NULL::timestamptz,'car','auction_live','bringatrailer','https://bringatrailer.com/listing/stale-fallback',now()+interval '1 day')
) v(id,is_public,deleted_at,listing_kind,sale_status,platform_source,listing_url,auction_end_date);
CREATE VIEW public.live_board_houses AS SELECT * FROM (VALUES (true,'pcarmarket','pcarmarket[.]test')) h(enabled,house,host_pattern);
CREATE VIEW public.hammer_predictions AS SELECT * FROM (VALUES
 ('00000000-0000-4000-8000-000000000101'::uuid,32,18600,15000,23000,0.8::numeric,3100,now()-interval '30 minutes','{"grade":"B","analogs":[]}'::text),
 ('00000000-0000-4000-8000-000000000101'::uuid,33,40000,35000,45000,0.8::numeric,26250,now()-interval '5 minutes','{"grade":"B"}'::text),
 ('00000000-0000-4000-8000-000000000102'::uuid,33,50000,45000,55000,0.8::numeric,42000,now()-interval '5 minutes','{"source_event_id":"00000000-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/no-fallback","source_identity_basis":"canonical_event_url_match"}'::text),
 ('00000000-0000-4000-8000-000000000103'::uuid,32,10000,9000,11000,0.8::numeric,8000,now()-interval '30 minutes','{}'::text),
 ('00000000-0000-4000-8000-000000000104'::uuid,32,20000,18000,22000,0.8::numeric,16000,
  CASE WHEN current_setting('nuke_test.future32',true)='yes' THEN now()+interval '2 minutes' ELSE now()-interval '30 minutes' END,'{}'::text),
 ('00000000-0000-4000-8000-000000000105'::uuid,32,10000,9000,11000,0.8::numeric,7000,now()-interval '3 hours','{}'::text),
 ('00000000-0000-4000-8000-000000000105'::uuid,33,14000,12000,16000,0.8::numeric,8000,now()-interval '5 minutes','{}'::text)
) h(vehicle_id,model_version,predicted_hammer,predicted_low,predicted_high,confidence_score,current_bid,predicted_at,notes);

\ir fixtures/live_finish_estimates_original_function.sql
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %',label; END IF;
 RAISE NOTICE 'PASS %',label;
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.ok(text,boolean) TO anon,authenticated,service_role;

SELECT pg_temp.ok('original reader reproduces the contaminated model-33 choice',
 (SELECT EXISTS (SELECT FROM jsonb_array_elements(public.live_finish_estimates(NULL)->'rows') r
   WHERE r->>0='00000000-0000-4000-8000-000000000101' AND r->>10='33' AND r->>8='26250')));
\ir ../migrations/20261128201510_withhold_unscoped_finish33.sql
\ir ../migrations/20261128201510_withhold_unscoped_finish33.sql

SELECT pg_temp.ok('reader grants and definer boundary are unchanged',
 has_function_privilege('anon','public.live_finish_estimates(uuid[])','EXECUTE')
 AND has_function_privilege('authenticated','public.live_finish_estimates(uuid[])','EXECUTE')
 AND has_function_privilege('service_role','public.live_finish_estimates(uuid[])','EXECUTE')
 AND (SELECT prosecdef FROM pg_proc WHERE oid='public.live_finish_estimates(uuid[])'::regprocedure));
SET ROLE anon;
DO $$ DECLARE doc jsonb := public.live_finish_estimates(NULL); BEGIN
 PERFORM pg_temp.ok('model-32 fallback replaces the contaminated bid',
   EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r
     WHERE r->>0='00000000-0000-4000-8000-000000000101' AND r->>10='32' AND r->>8='3100' AND r->>1='18600'));
 PERFORM pg_temp.ok('no model-33 row is admitted without an episode-aware interface',
   NOT EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r WHERE r->>10='33')
   AND NOT EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r WHERE r->>0='00000000-0000-4000-8000-000000000102'));
 PERFORM pg_temp.ok('a fresh global heartbeat cannot revive a stale model-32 fallback',
   NOT EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r WHERE r->>0='00000000-0000-4000-8000-000000000105'));
 PERFORM pg_temp.ok('private vehicle remains withheld and another house keeps its model-32 row',
   NOT EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r WHERE r->>0='00000000-0000-4000-8000-000000000103')
   AND EXISTS (SELECT FROM jsonb_array_elements(doc->'rows') r WHERE r->>0='00000000-0000-4000-8000-000000000104' AND r->>10='32'));
 PERFORM pg_temp.ok('freshness and model describe the remaining writer',
   doc->>'fresh'='true' AND doc->>'model'='32' AND doc->'writers'->>'33' IS NOT NULL);
END $$;
SELECT set_config('nuke_test.future32','yes',false);
DO $$ DECLARE doc jsonb := public.live_finish_estimates(NULL); BEGIN
 PERFORM pg_temp.ok('a future model-32 heartbeat is not fresh',
   doc->>'fresh'='false' AND doc->'model'='null'::jsonb AND jsonb_array_length(doc->'rows')=0);
END $$;
RESET ROLE;
SELECT 'legacy model-33 containment PASS' AS result;
