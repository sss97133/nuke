-- Reuse the empty PG17 database and synthetic source views from the first
-- two reviews. Only the public key references and proof digests are real.
\set ON_ERROR_STOP on
\ir test_bj_short_serial_evidence.sql
\ir ../migrations/20261223053404_bj_short_serial_evidence.sql

INSERT INTO cases VALUES
 (4,'b31f560c-4dae-4120-88f6-5712c7c5826e','48afc59a-9db7-4003-b824-7aa4f2ec4013','85731e04-d675-48f0-bb60-cfc756cfac44',
  '0a3cf17199a2d5c6f2731b1242f36a8f7408f0b73c3c8fd59ffb6eef5d0500f8','e9e87a64862fbe968dad1fa45befb126eb2cb8ebf451406483e26ea35717fb53','canonical_request_failed'),
 (5,'da169a2e-b169-47c0-bf71-97e5cda15838','d0b1f4f7-e453-49c1-a562-77388601145b','04b22fa5-d4ba-4342-b69e-efd6cc696ac6',
  '94db431df2a6762a6094a3ef2ef5ce93e9813cc7203f66621426bd2c641d4387','ab70575f2a392444b064a1eb9959505c4679cd18be28aac4834131c7d7ee499c','canonical_request_failed');
CREATE TABLE links(n int,kept uuid,moved uuid,lot text,amount numeric,other_id uuid,venue text,other_hash text,
                   checked timestamptz,other_url text,doc_hash text);
INSERT INTO links VALUES
 (4,'51a16113-5945-4cb4-b1a6-7f636850191b','4f8a60fd-ac82-4177-91fb-966af70b2289','1134',106700,
  '9df606ba-bf54-4be7-a949-8ae871b05142','mecum','7dee42266f17ba68ccc930b36743430c53e238110c03492a25072008233f5a23',
  '2026-02-18 09:36:11.87+00','https://mecum.com/lots/1158153/1967-chevrolet-k10-pickup',
  '64f544f1c71cda0cc6d147cf74e624f17a40a18827300ffcdf3a1f56f6a96be7'),
 (5,'a271d71f-f59b-4337-9927-13f04a226b41','34c18581-ed25-47e3-8f9f-d590eca66159','1681',33000,
  '78672ba8-4c6b-4c52-80b7-94d2fb4d06a9','bat','6673d16cba569d4cc1bdb661b734775cf0e4a9809dd57721343566ecfe106404',
  '2026-02-06 05:12:10.62517+00','https://bringatrailer.com/listing/1980-chevrolet-k10-pickup/',
  '765163012e9a4fc8dbcfb77a5f0877ae0aac943654cff9d883ef00b6a63e0a6c');
CREATE VIEW pairs AS SELECT * FROM facts JOIN links USING(n);
CREATE VIEW public.vehicle_events AS SELECT * FROM jsonb_to_recordset(current_setting('test.events',true)::jsonb)
 AS r(id uuid,vehicle_id uuid,source_platform text,source_url text,merged_from_vehicle_id uuid,duplicate_of_event_id uuid,
      lot_number text,final_price numeric,currency_code text,event_status text,sale_outcome text,sale_truth_role text,
      source_suspect text[],identity_check text);
INSERT INTO public.retained_listing_property_work(source_observation_id,property_id,vehicle_id,last_error,status,attempts,next_attempt_at)
SELECT s,r.id,v,err,'failed',3,CASE n
   WHEN 4 THEN timestamptz '2026-11-13 13:46:59.091782+00'
   WHEN 5 THEN timestamptz '2026-11-13 13:42:18.137074+00'
 END FROM pairs CROSS JOIN public.observation_properties r WHERE r.property_key='exterior_color';

CREATE FUNCTION test_k10_case(patch jsonb DEFAULT '{}'::jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE cars jsonb; pages jsonb; appearances jsonb;
BEGIN
 PERFORM test_case(patch-'survivor'-'retired');
 SELECT jsonb_agg(CASE WHEN f.n IS NULL THEN item
   WHEN item->>'id'=f.v::text THEN item||jsonb_build_object('listing_url',f.other_url,'discovery_url',rtrim(f.other_url,'/'))
      ||coalesce(patch->'survivor','{}')
   ELSE item||jsonb_build_object('vin',null,'listing_url',null,'discovery_url',replace(f.url,'https://','https://www.'))
      ||coalesce(patch->'retired','{}') END)
 INTO cars FROM jsonb_array_elements(current_setting('test.vehicles')::jsonb) a(item)
 LEFT JOIN pairs f ON item->>'id' IN (f.v::text,f.old_id::text);
 SELECT jsonb_agg(jsonb_build_object('id',other_id,'listing_url',other_url,'platform',venue,'html_sha256',other_hash,
   'success',true,'http_status',200,'fetched_at',checked,'created_at',checked,
   'html_storage_path',venue||'/2026/02/01/'||other_id::text||'.html',
   'metadata',(CASE WHEN venue='bat' THEN jsonb_build_object('vehicle_id',v,'vehicle_matched',true) ELSE '{}'::jsonb END)
   ||coalesce(patch->'other_stamp','{}'))||coalesce(patch->'other','{}'))
 INTO pages FROM pairs;
 SELECT jsonb_agg(jsonb_build_object('id',CASE WHEN prior THEN moved ELSE kept END,'vehicle_id',v,
   'source_url',CASE WHEN prior THEN replace(url,'https://','https://www.') ELSE url END,
   'source_platform','barrettjackson','lot_number',lot,'final_price',amount,'currency_code','USD',
   'merged_from_vehicle_id',CASE WHEN prior THEN old_id END,'duplicate_of_event_id',CASE WHEN prior THEN kept END,
   'event_status','sold','sale_outcome','sold','sale_truth_role',CASE WHEN prior THEN 'duplicate' END)
   ||coalesce(patch->(CASE WHEN prior THEN 'moved' ELSE 'kept' END),'{}'))
 INTO appearances FROM pairs CROSS JOIN (VALUES(true),(false)) side(prior);
 PERFORM set_config('test.vehicles',cars::text,false);
 PERFORM set_config('test.snapshots',(current_setting('test.snapshots')::jsonb||pages)::text,false);
 PERFORM set_config('test.events',appearances::text,false);
END $$;
SELECT test_k10_case();
\ir ../migrations/20261223134417_bj_linked_k10_sources.sql
\ir ../migrations/20261223134417_bj_linked_k10_sources.sql

-- The real qualifier must refuse both fictional documents. Use a copy
-- with the two synthetic digests to exercise the other checks in isolation.
DO $test$
DECLARE target constant regprocedure := 'public.retained_native_listing_source(public.vehicle_observations)'::regprocedure;
 definition text := pg_get_functiondef(target);
 t record;
BEGIN
 ASSERT md5((SELECT prosrc FROM pg_proc WHERE oid=target))='ab2cdc099ebb2152bed5ab27f938da47';
 ASSERT (SELECT count(*) FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p))=2;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work w JOIN pairs f ON w.source_observation_id=f.s
         WHERE w.status='failed' AND w.attempts=3)=2;
 ASSERT NOT (SELECT previous_scan_receipt ? 'bj_k10_retry_20261223' FROM public.retained_listing_property_replay);
 definition:=replace(definition,'FUNCTION public.retained_native_listing_source(',
                                'FUNCTION public.test_k10_source(');
 ASSERT position('FUNCTION public.test_k10_source(' IN definition)>0;
 FOR t IN SELECT doc_hash,encode(sha256(convert_to(p.structured_data::text,'UTF8')),'hex') AS synthetic
          FROM pairs f JOIN public.vehicle_observations p ON p.id=f.s LOOP
   definition:=replace(definition,t.doc_hash,t.synthetic);
 END LOOP;
 EXECUTE definition;
 ASSERT pg_get_functiondef(target)<>definition AND md5((SELECT prosrc FROM pg_proc WHERE oid=target))='ab2cdc099ebb2152bed5ab27f938da47';
END
$test$;

DO $test$
DECLARE patch jsonb;
BEGIN
 ASSERT (SELECT count(*) FROM public.vehicle_observations p JOIN pairs f ON f.s=p.id WHERE public.test_k10_source(p))=2;
 FOR patch IN SELECT * FROM jsonb_array_elements($changes$[
   {"survivor":{"vin":null}},{"survivor":{"vin":"TESTABCDE112"}},{"survivor":{"is_public":false}},
   {"retired":{"vin":"TESTABCDE111"}},{"survivor":{"listing_url":null}},{"survivor":{"discovery_url":"other"}},
   {"retired":{"discovery_url":"other"}},{"retired":{"listing_url":"other"}},
   {"retired":{"owner_id":"00000000-0000-4000-8000-000000000001"}},
   {"data":{"color":"Red"}},{"observation":{"content_hash":"changed"}},
   {"stamp":{"vehicle_matched":false}},{"stamp":{"withdrawn_at":"2026-11-11"}},
   {"merge":{"unmerged_at":"2026-11-14T00:00:00Z"}},{"merge":{"status":"proposed"}},
   {"kept":{"source_suspect":["unrelated"]}},{"moved":{"identity_check":"different"}},
   {"moved":{"vehicle_id":null}},{"moved":{"merged_from_vehicle_id":null}},{"kept":{"sale_truth_role":"duplicate"}},
   {"kept":{"source_platform":"bat"}},{"kept":{"lot_number":"123"}},{"moved":{"duplicate_of_event_id":null}},
   {"kept":{"final_price":1000}},{"moved":{"currency_code":"CAD"}},{"moved":{"sale_outcome":"bid_to"}},
   {"moved":{"source_url":"other"}},{"kept":{"source_url":"other"}},{"other":{"listing_url":"other"}},
   {"other":{"success":false}},{"other":{"http_status":410}},{"other":{"html_storage_path":null}},
   {"other":{"html_sha256":"different"}},{"other":{"fetched_at":"2026-02-01"}},
   {"other_stamp":{"vehicle_matched":false}},{"other_stamp":{"redacted":true}},
   {"other_stamp":{"vehicle_id":"00000000-0000-4000-8000-000000000001"}}
 ]$changes$::jsonb) LOOP
   PERFORM test_k10_case(patch);
   ASSERT NOT EXISTS(SELECT FROM public.vehicle_observations p JOIN pairs f ON f.s=p.id WHERE public.test_k10_source(p)),
     'K10 evidence accepted after change '||patch::text;
 END LOOP;
 PERFORM test_k10_case();
END
$test$;
\ir ../rollbacks/20261223134417_bj_linked_k10_sources_down.sql
\ir ../rollbacks/20261223134417_bj_linked_k10_sources_down.sql
DO $$ BEGIN
 ASSERT md5((SELECT prosrc FROM pg_proc
     WHERE oid='public.retained_native_listing_source(public.vehicle_observations)'::regprocedure))='90faa9c87dc23c7f02d0ed9abc776582';
 ASSERT (SELECT count(*) FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p))=2;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work WHERE status='done')=2;
 ASSERT (SELECT count(*) FROM public.retained_listing_property_work WHERE status='failed' AND attempts=3)=9;
END $$;
