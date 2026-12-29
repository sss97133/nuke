-- Disposable contract. Exercise the existing offer and sale readers first.
\set ON_ERROR_STOP on
\ir test_classified_ask_receipt_time.sql
\ir ../migrations/20261228180628_classified_ask_receipt_time.sql

CREATE TEMP TABLE saved_prior_item AS
 SELECT oid,pg_get_functiondef(oid) def,to_jsonb(p)-'prosrc' settings
 FROM pg_proc p WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE TEMP TABLE previous_item_sales AS SELECT * FROM fixture_read;

CREATE OR REPLACE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT *, NULL::uuid merged_from_vehicle_id, NULL::text sale_outcome, NULL::numeric high_bid,
           NULL::boolean price_basis_conflict, NULL::text price_verification, NULL::timestamptz extracted_at,
           NULL::text extraction_method, NULL::timestamptz updated_at FROM house_events
 UNION ALL
 SELECT e.*, (r->>'merged_from_vehicle_id')::uuid, r->>'sale_outcome', (r->>'high_bid')::numeric,
            (r->>'price_basis_conflict')::boolean, r->>'price_verification', (r->>'extracted_at')::timestamptz, r->>'extraction_method', (r->>'updated_at')::timestamptz
 FROM jsonb_array_elements(fixture()->'events') x(r)
 CROSS JOIN LATERAL jsonb_populate_record(NULL::house_events,r) e;

CREATE OR REPLACE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT * FROM jsonb_to_recordset(fixture()->'observations')
 AS o(id uuid,vehicle_id uuid,kind text,content_text text,source_url text,extraction_method text,
      observed_at timestamptz,is_superseded boolean,structured_data jsonb,confidence_score numeric,
      ingested_at timestamptz,raw_source_ref text,extraction_metadata jsonb,source_id uuid,
      source_identifier text,subject_type text,subject_id uuid,superseded_by uuid,source_snapshot_id uuid,
      citation_excerpt text,superseded_at timestamptz);

CREATE FUNCTION previous_item_fixture() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
 doc jsonb:=opening_fixture(false);
 car jsonb:=doc->'vehicle';
 board jsonb:=doc->'board';
 item jsonb:=doc#>'{events,0}';
 receipt jsonb:=doc#>'{observations,0}';
 ended_time text:='2026-02-04T16:27:09.147Z';
 after_key text:='912345678902';
 after_id uuid:=md5('second item')::uuid;
 after_url text:='https://www.ebay.com/itm/'||after_key;
 other jsonb;
BEGIN
 car:=car||jsonb_build_object('canonical_platform','ebay-motors');
 receipt:=receipt||jsonb_build_object('extraction_method','ebay_browse_api_v1');
 receipt:=jsonb_set(receipt,'{extraction_metadata,raw}',(receipt#>'{extraction_metadata,raw}')-ARRAY['search_page','price_original','capture']);
 item:=item||jsonb_build_object('extraction_method',null,'event_status','ended','updated_at',ended_time,'ended_at',ended_time,
   'identity_check','match','metadata',((item->'metadata')-'page')||jsonb_build_object(
     'source','ebay-browse-api','source_observed_at',ended_time,'last_checked_at',ended_time,
     'removal',jsonb_build_object('basis','revisit','observed_at',ended_time,'http_status',200)));
 other:=jsonb_build_object('id',after_id,'vehicle_id',car->'id','event_type','listing','source_platform','ebay_motors',
   'source_url',after_url,'source_listing_id',after_key,'created_at','2026-02-06T09:05:07Z','event_status','active','current_price',8200);
 board:=board||jsonb_build_object('event_id',after_id,'current_price',8200,
   'card',(board->'card')||jsonb_build_object('url',after_url,'event_id',after_id,'asking_price',8200));
 RETURN doc||jsonb_build_object('vehicle',car,'board',board,'events',jsonb_build_array(item,other),
   'observations',jsonb_build_array(receipt));
END $$;

SET ROLE anon;
DO $$ BEGIN
 PERFORM fixture_apply(previous_item_fixture());
 ASSERT (SELECT price_amount=7400 AND price_kind='ask' AND outcome='for_sale'
         FROM vehicle_price_facts(ARRAY[md5('car:card')::uuid])), 'before, the first item still looks for sale';
END $$;
RESET ROLE;

\ir ../migrations/20261228202314_classified_ebay_prior_offer.sql
\ir ../migrations/20261228202314_classified_ebay_prior_offer.sql
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def<>pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_prior_item USING(oid)), 'same settings and grants';
 ASSERT NOT EXISTS ((TABLE previous_item_sales EXCEPT ALL TABLE fixture_read)
                    UNION ALL (TABLE fixture_read EXCEPT ALL TABLE previous_item_sales)), 'sale controls';
END $$;

SET ROLE anon;
DO $tests$
DECLARE
 car uuid:=md5('car:card')::uuid;
 doc jsonb:=previous_item_fixture();
 patch jsonb;
 v record;
 head jsonb;
BEGIN
 FOR patch IN SELECT unnest(ARRAY[
   doc,doc-'board',jsonb_set(doc,'{events,0,metadata,removal,http_status}','404'),
   jsonb_set(doc,'{events,0,identity_check}','null'),
   jsonb_set(doc,'{events,1,current_price}','7400'),
   jsonb_set(doc,'{events,1,created_at}','"2026-02-03T11:00:00Z"')])
 LOOP
  PERFORM fixture_apply(patch);
  SELECT * INTO STRICT v FROM vehicle_price_facts(ARRAY[car]);
  ASSERT v.price_kind IS NULL AND v.price_amount IS NULL AND v.price_as_of IS NULL
    AND v.outcome='unknown' AND v.ask_amount=7400 AND v.ask_as_of IS NULL
    AND v.source_url=doc#>>'{vehicle,listing_url}' AND v.platform='ebay-motors',
    'keep the prior amount and item, suppress its headline without assigning a sale or a later price';
  head:=vehicle_profile_read(car)#>'{sections,0}';
  ASSERT head IS NOT NULL AND head#>>'{price,value}' IS NULL, 'profile must not revive the offer';
 END LOOP;

 -- Repeated observations of the same item are possible. Only accept an
 -- earlier matching search quote. An independent later sighting wins.
 patch:=jsonb_set(doc,'{observations,1}',(doc#>'{observations,0}')||jsonb_build_object(
   'id',md5('earlier')::uuid,'extraction_method','ebay_browse_search_v1','observed_at','2026-02-01T22:17:43Z'));
 PERFORM fixture_apply(patch);
 ASSERT (SELECT price_kind IS NULL AND ask_amount=7400 FROM vehicle_price_facts(ARRAY[car])), 'earlier search receipt';
 PERFORM fixture_apply(jsonb_set(patch,'{observations,1,observed_at}','"2026-02-05T05:30:00Z"'));
 ASSERT (SELECT price_kind='ask' FROM vehicle_price_facts(ARRAY[car])), 'later sighting';
 PERFORM fixture_apply(jsonb_set(patch,'{observations,1,extraction_metadata,raw,price,amount}','7900'));
 ASSERT (SELECT price_kind='ask' FROM vehicle_price_facts(ARRAY[car])), 'conflicting earlier search amount';
 patch:=jsonb_set(doc,'{events,0,metadata,source}','"ebay-firecrawl"');
 PERFORM fixture_apply(jsonb_set(patch,'{observations,0,extraction_method}','"ebay_firecrawl_v1"'));
 ASSERT (SELECT price_kind IS NULL AND ask_amount=7400 FROM vehicle_price_facts(ARRAY[car])), 'same explicitly ended page item';
 patch:=jsonb_set(doc,'{observations,0,subject_id}',to_jsonb(car));
 PERFORM fixture_apply(jsonb_set(patch,'{events,0,metadata,page}',
   '{"price_original":{"amount":7400,"currency":"USD","converted":false}}'::jsonb));
 ASSERT (SELECT price_kind IS NULL AND ask_amount=7400 FROM vehicle_price_facts(ARRAY[car])), 'matching vehicle and original amount';
 PERFORM fixture_apply(jsonb_set(doc,'{vehicle,nuke_estimate}','6050'));
 ASSERT (SELECT price_kind='estimate' AND price_amount=6050 AND estimate_amount=6050 AND ask_amount=7400
         FROM vehicle_price_facts(ARRAY[car])), 'independent estimate keeps its meaning';

 FOR patch IN SELECT unnest(ARRAY[
   doc-'observations',doc-'history',doc#-'{events,1}',doc#-'{events,0,metadata,removal}',
   jsonb_set(doc,'{vehicle,is_for_sale}','true'),jsonb_set(doc,'{vehicle,owner_id}',to_jsonb(md5('owner')::uuid)),
   jsonb_set(doc,'{vehicle,merged_into_vehicle_id}',to_jsonb(md5('keeper')::uuid)),
   jsonb_set(doc,'{vehicle,asking_price}','7300'),jsonb_set(doc,'{vehicle,listing_updated_at}','"2026-02-08"'),
   jsonb_set(doc,'{vehicle,created_at}','"2025-01-01"'),jsonb_set(doc,'{vehicle,listing_kind}','"non_vehicle_item"'),
   jsonb_set(doc,'{events,0,source_listing_id}','"912345678908"'),jsonb_set(doc,'{events,0,event_status}','"active"'),
   jsonb_set(doc,'{events,0,ended_at}','null'),jsonb_set(doc,'{events,0,ended_at}',to_jsonb(now()+interval '1 day')),
   jsonb_set(doc,'{events,0,updated_at}','"2026-02-20T11:00:00Z"'),
   jsonb_set(doc,'{events,0,metadata,source_observed_at}','"2026-02-06T08:13:46.000Z"'),
   jsonb_set(doc,'{events,0,metadata,removal,basis}','"elapsed"'),
   jsonb_set(doc,'{events,0,metadata,removal,http_status}','403'),jsonb_set(doc,'{events,0,metadata,removal,http_status}','"200"'),
   jsonb_set(doc,'{events,0,metadata,removal,observed_at}','"2026-02-49"'),
   jsonb_set(doc,'{events,0,metadata,last_checked_at}','"2026-02-20T11:00:00Z"'),
   jsonb_set(doc,'{events,0,metadata,source_read_at}','"2026-02-20T11:00:00Z"'),
   jsonb_set(doc,'{events,0,metadata,source}','"ebay-firecrawl"'),
   jsonb_set(doc,'{events,0,metadata,price_changed_at}','"2026-02-03"'),
   jsonb_set(doc,'{events,0,metadata,item_id}','"v1|912345678902|0"'),
   jsonb_set(doc,'{events,0,metadata,observation_id}','"not-an-id"'),
   jsonb_set(doc,'{events,0,metadata,snapshot_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{events,0,metadata,buying_options}','["AUCTION"]'),
   jsonb_set(doc,'{events,0,identity_check}','"mismatch"'),jsonb_set(doc,'{events,0,price_basis_conflict}','true'),
   jsonb_set(doc,'{events,0,source_suspect}','["identity"]'),jsonb_set(doc,'{events,0,bid_count}','1'),
   jsonb_set(doc,'{events,0,sold_at}','"2026-02-04"'),jsonb_set(doc,'{events,0,currency_code}','"CAD"'),
   jsonb_set(doc,'{events,0,duplicate_of_event_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{events,1,source_listing_id}',doc#>'{events,0,source_listing_id}'),
   jsonb_set(doc,'{events,1,vehicle_id}',to_jsonb(md5('other')::uuid)),
   jsonb_set(doc,'{events,2}',(doc#>'{events,0}')||jsonb_build_object('id',md5('copy')::uuid,'event_status','active')),
   jsonb_set(doc,'{events,2}',(doc#>'{events,0}')||jsonb_build_object('id',md5('copy')::uuid,
     'source_url',doc#>'{vehicle,listing_url}','vehicle_id',md5('another car')::uuid)),
   jsonb_set(doc,'{board,card,url}',doc#>'{vehicle,listing_url}'),jsonb_set(doc,'{board,event_id}',doc#>'{events,0,id}'),
   jsonb_set(doc,'{observations,0,source_id}',to_jsonb(md5('wrong publisher')::uuid)),
   jsonb_set(doc,'{observations,0,subject_type}','"organization"'),
   jsonb_set(doc,'{observations,0,subject_id}',to_jsonb(md5('other car')::uuid)),
   jsonb_set(doc,'{observations,0,superseded_at}','"2026-02-05"'),
   jsonb_set(doc,'{events,0,metadata,page}','{"price_original":{"amount":7400,"currency":"CAD","converted":true}}'::jsonb),
   jsonb_set(doc,'{events,0,metadata,page}','{"price_original":{"amount":8200,"currency":"USD","converted":false}}'::jsonb),
   jsonb_set(doc,'{observations,0,is_superseded}','true'),
   jsonb_set(doc,'{observations,0,source_identifier}','"912345678909"'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,price,amount}','"7400"'),
   jsonb_set(doc,'{observations,0,extraction_metadata,raw,price,currency}','"CAD"'),
   jsonb_set(doc,'{observations,0,ingested_at}','"2026-02-10"'),
   jsonb_set(doc,'{history,0,is_approximate}','true'),jsonb_set(doc,'{history,0,value}','7399'),
   jsonb_set(doc,'{history,0,as_of}','"2026-02-01"'),jsonb_set(doc,'{history,0,proof_url}',doc#>'{events,1,source_url}'),
   jsonb_set(doc,'{history,1}',(doc#>'{history,0}')||jsonb_build_object('as_of','2026-02-10T02:23:15Z')),
   jsonb_set(doc,'{history,1}',(doc#>'{history,0}')||jsonb_build_object('proof_url',doc#>'{vehicle,listing_url}','value',7900))])
 LOOP
  PERFORM fixture_apply(patch);
  ASSERT (SELECT price_kind='ask' AND outcome='for_sale' AND price_amount=(patch#>>'{vehicle,asking_price}')::numeric
          FROM vehicle_price_facts(ARRAY[car])), 'incomplete or contradictory closure evidence';
 END LOOP;
END $tests$;
RESET ROLE;
\ir ../rollbacks/20261228202314_classified_ebay_prior_offer_down.sql
\ir ../rollbacks/20261228202314_classified_ebay_prior_offer_down.sql
DO $$ BEGIN
 ASSERT (SELECT settings=to_jsonb(p)-'prosrc' AND def=pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN saved_prior_item USING(oid)), 'same reader, settings and grants after undo';
END $$;
