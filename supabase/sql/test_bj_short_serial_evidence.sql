-- Run only in the empty, isolated PG17 database required by the base test.
-- Reuse its synthetic cars, views, rollback controls and two earlier keys.
\set ON_ERROR_STOP on
\ir test_bj_verified_merge_claims.sql
\ir ../migrations/20261223022500_bj_verified_merge_claims.sql

-- Use a reviewed key with a fictional document and serial. The real reader
-- must reject both, even when every other condition matches the fixture.
INSERT INTO cases VALUES
 (3,'0252c6cb-dfa8-479d-bad1-1aff44e97cea','f7580916-6d25-42fb-b3bf-51051a2e8d7b','bf6f0083-03fc-4911-9c98-c6afafa4eb05',
  '7f20aa962e9a3869fec9ce47d0d407c7a52a940ebaf194fb31a66811885e6d3e',
  '228b0bb90a1dcb9529eec3aeee0930e56a610d3e6cc22bf4e29a8c8c8f8ccb8b','canonical_request_failed');
INSERT INTO public.retained_listing_property_work(source_observation_id,property_id,vehicle_id,last_error,status,attempts,next_attempt_at)
SELECT s,r.id,v,err,'failed',3,'2026-11-13T13:45:00Z' FROM facts CROSS JOIN public.observation_properties r WHERE n=3;

CREATE FUNCTION test_serial_case(patch jsonb DEFAULT '{}'::jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE reviewed facts;
BEGIN
 SELECT * INTO STRICT reviewed FROM facts WHERE n=3;
 PERFORM test_case(patch-'data'-'survivor'-'retired');
 PERFORM set_config('test.observations',(SELECT jsonb_agg(CASE WHEN item->>'id'=reviewed.s::text
    THEN jsonb_set(item,'{structured_data}',((item->'structured_data')-'vin') || coalesce(patch->'data','{}'))
    ELSE item END)::text FROM jsonb_array_elements(current_setting('test.observations')::jsonb) a(item)),false);
 PERFORM set_config('test.vehicles',(SELECT jsonb_agg(CASE item->>'id'
    WHEN reviewed.v::text THEN item||'{"vin":"DEMO1234"}'::jsonb||coalesce(patch->'survivor','{}')
    WHEN reviewed.old_id::text THEN item||'{"vin":null}'::jsonb||coalesce(patch->'retired','{}')
    ELSE item END)::text FROM jsonb_array_elements(current_setting('test.vehicles')::jsonb) a(item)),false);
END $$;
SELECT test_serial_case();
\ir ../migrations/20261223053404_bj_short_serial_evidence.sql
\ir ../migrations/20261223053404_bj_short_serial_evidence.sql

DO $test$
DECLARE
 target constant regprocedure := 'public.retained_native_listing_source(public.vehicle_observations)'::regprocedure;
 definition text := pg_get_functiondef(target);
 document_sha text;
 serial_sha text := encode(sha256(convert_to('DEMO1234','UTF8')),'hex');
BEGIN
 ASSERT md5((SELECT prosrc FROM pg_proc WHERE oid=target))='90faa9c87dc23c7f02d0ed9abc776582';
 ASSERT (SELECT count(*) FROM public.vehicle_observations p JOIN facts f ON f.s=p.id
         WHERE f.n<3 AND public.retained_native_listing_source(p))=2;
 ASSERT NOT EXISTS (SELECT FROM public.vehicle_observations p JOIN facts f ON f.s=p.id
                    WHERE f.n=3 AND public.retained_native_listing_source(p));
 ASSERT NOT EXISTS (SELECT FROM public.retained_listing_property_work WHERE status='pending');
 ASSERT NOT EXISTS (SELECT FROM public.retained_listing_property_replay
                    WHERE previous_scan_receipt ? 'bj_short_retry_20261223');

 -- Exercise the positive path in a separate function using only synthetic
 -- digests. Leave the installed function and its pinned keys untouched.
 SELECT encode(sha256(convert_to(p.structured_data::text,'UTF8')),'hex') INTO STRICT document_sha
 FROM public.vehicle_observations p JOIN facts f ON f.s=p.id WHERE f.n=3;
 definition:=replace(definition,'FUNCTION public.retained_native_listing_source(',
                                'FUNCTION public.test_synthetic_serial_source(');
 ASSERT position('FUNCTION public.test_synthetic_serial_source(' IN definition)>0;
 definition:=replace(definition,'035d305f79508728ffd6cb726db88c72ea8c369d546933949e56068f65561ac5',serial_sha);
 definition:=replace(definition,'e0fe814266534c192ba29501bd17bbbff5915a03670556ba1eafaed97cc81f62',document_sha);
 EXECUTE definition;
 ASSERT pg_get_functiondef(target)<>definition AND md5((SELECT prosrc FROM pg_proc WHERE oid=target))='90faa9c87dc23c7f02d0ed9abc776582';
END
$test$;

DO $test$
DECLARE patch jsonb;
BEGIN
 ASSERT (SELECT public.test_synthetic_serial_source(p)
         FROM public.vehicle_observations p JOIN facts f ON p.id=f.s WHERE n=3);
 FOR patch IN SELECT * FROM jsonb_array_elements($changes$[
   {"survivor":{"vin":null}},{"survivor":{"vin":"DEMO1235"}},
   {"retired":{"vin":"DEMO1235"}},{"retired":{"listing_url":null}},
   {"survivor":{"owner_id":"00000000-0000-4000-8000-000000000001"}},
   {"data":{"vin":"DEMO1234"}},{"data":{"vin":null}},{"data":{"color":"Red"}},
   {"observation":{"content_hash":"changed"}},{"page":{"html_sha256":"changed"}},
   {"stamp":{"vehicle_matched":false}},{"stamp":{"withdrawn_at":"2026-11-11"}},
   {"merge":{"unmerged_at":"2026-11-14T00:00:00Z"}},{"merge":{"status":"proposed"}}
 ]$changes$::jsonb) LOOP
   PERFORM test_serial_case(patch);
   ASSERT NOT EXISTS (SELECT FROM public.vehicle_observations p JOIN facts f ON f.s=p.id
                      WHERE f.n=3 AND public.test_synthetic_serial_source(p)),patch::text;
 END LOOP;
 PERFORM test_serial_case();
END
$test$;
\ir ../rollbacks/20261223053404_bj_short_serial_evidence_down.sql
\ir ../rollbacks/20261223053404_bj_short_serial_evidence_down.sql
DO $$ BEGIN
 ASSERT md5((SELECT prosrc FROM pg_proc
     WHERE oid='public.retained_native_listing_source(public.vehicle_observations)'::regprocedure))='a956a63380fc7722e4171005e8243fcf';
 ASSERT (SELECT count(*) FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p))=2;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work WHERE status='done')=2;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work WHERE status='failed' AND attempts=3)=7;
END $$;
