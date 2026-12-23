-- Run only in empty disposable PostgreSQL 17. Start from the existing anonymous
-- contract including both addresses of the auction and all URL controls.
\ir test_bat_relist_url_probe.sql
\ir ../migrations/20261223194440_bat_relist_url_probe.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
SET test.relist='ok';
SET test.closed='reserve_not_met';
SET test.money='EUR';

-- Vary the currency witnesses independently of both synthetic vehicles.
ALTER VIEW vehicles RENAME TO recorded_cars;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT v.*,CASE WHEN flaw('stale_unit') AND v.id=md5('car')::uuid THEN 'EUR'
                 WHEN flaw('tracker_unit') AND v.id=md5('watch')::uuid THEN 'USD' END sale_price_currency
 FROM recorded_cars v;
ALTER TABLE vehicle_events RENAME TO recorded_variants;
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(e,jsonb_build_object('currency_code',
    CASE WHEN e.id=md5('prior')::uuid THEN CASE WHEN flaw('other_prior') THEN 'EUR'
         WHEN NOT flaw('no_prior') THEN 'USD' END
         WHEN flaw('event_unit') THEN 'USD'
         WHEN flaw('agrees') THEN current_setting('test.money') END))).*,
    CASE WHEN flaw('bid_unit') THEN 'CAD' WHEN flaw('agrees') THEN current_setting('test.money') END high_bid_currency
 FROM original_events e;
ALTER VIEW auction_events_canonical RENAME TO recorded_auctions;
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(a,jsonb_build_object('currency_code',
    CASE WHEN flaw('auction_unit') THEN 'USD' WHEN flaw('agrees') THEN current_setting('test.money') END))).*
 FROM recorded_auctions a;
ALTER VIEW vehicle_observations RENAME TO recorded_comments;
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(o,jsonb_build_object(
   'source_identifier',CASE WHEN flaw('long_id') THEN replace(o.source_identifier,'888888',repeat('8',20))
                            ELSE o.source_identifier END,
   'structured_data',jsonb_set(CASE WHEN flaw('long_id')
       THEN jsonb_set(o.structured_data,'{public_live_frame,data,comment,id}',to_jsonb(repeat('8',20)))
       ELSE o.structured_data END,
   '{public_live_frame,data,comment,content}',to_jsonb(replace(o.structured_data#>>'{public_live_frame,data,comment,content}',
     'USD $',CASE WHEN flaw('symbol') THEN 'EUR £' WHEN flaw('missing_code') THEN '€'
       WHEN flaw('unsupported') THEN 'CAD $'
       WHEN current_setting('test.money')='EUR' THEN 'EUR €'
       WHEN current_setting('test.money')='GBP' THEN 'GBP £' ELSE 'USD $' END)))))).*
 FROM recorded_comments o;
GRANT SELECT ON vehicles,vehicle_events,auction_events_canonical,vehicle_observations,original_events TO anon;

SET ROLE anon;
DO $$ BEGIN
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='original';
  ASSERT vehicle_profile_read(md5('watch')::uuid)#>>'{sections,0,priceLabel}'='original';
END $$;
RESET ROLE;
\ir ../migrations/20261223204918_bat_relisted_native_bid.sql
\ir ../migrations/20261223204918_bat_relisted_native_bid.sql
SET ROLE anon;
DO $contract$
DECLARE
  key text;
  sub text;
  code text;
  doc jsonb;
  h jsonb;
  denied int:=0;
BEGIN
  FOREACH code IN ARRAY ARRAY['USD','EUR','GBP'] LOOP
    PERFORM set_config('test.money',code,false);
    FOREACH key IN ARRAY ARRAY['ok','agrees'] LOOP
      PERFORM set_config('test.relist',key,false);
      FOREACH sub IN ARRAY ARRAY['car','watch'] LOOP
        doc:=vehicle_profile_read(md5(sub)::uuid)#>'{sections,0}';
        h:=doc->'header_form';
        ASSERT doc#>>'{price,value}'='24000' AND doc#>>'{price,unit}'=code
          AND doc#>>'{price,source,url}'=lot() AND doc#>>'{price,source,method}'='bid'
          AND doc->>'priceLabel'='High bid',code||key||sub||doc::text;
        ASSERT h#>>'{items,0,value,result_kind}'='reserve_not_met' AND h#>>'{items,0,value,currency}'=code;
        IF code='USD' THEN ASSERT h#>'{evidence,binding}' IS NULL;
        ELSE ASSERT h#>>'{evidence,binding}'='bat_relisted_native_bid_v1' AND h#>>'{evidence,comment_id}'='888888'; END IF;
        IF sub='car' THEN
          ASSERT h#>>'{prior_sale,unit}'='USD' AND h#>>'{prior_sale,value}'='19500'
            AND h#>>'{prior_sale,source,url}'='https://auction.example.test/old';
        ELSE ASSERT h->'prior_sale' IS NULL; END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  PERFORM set_config('test.money','EUR',false);
  FOREACH key IN ARRAY ARRAY['long_id','symbol','missing_code','unsupported','event_unit','auction_unit','bid_unit','tracker_unit',
    'wrong_amount','edited','unapproved','wrong_clock','before_close','bad_time','withdrawn_current','retired',
    'episode_other','conflict','tie','private_message','owner_car','merged_car','wrong_monitor'] LOOP
    PERFORM set_config('test.relist',key,false);
    FOREACH sub IN ARRAY ARRAY['car','watch'] LOOP
      doc:=vehicle_profile_read(md5(sub)::uuid)#>'{sections,0}';
      ASSERT doc->>'priceLabel'='original' AND doc->'header_form'='null'::jsonb,key||sub||doc::text;
      denied:=denied+1;
    END LOOP;
  END LOOP;
  -- The vehicle currency qualifies the old sale. A conflicting unit should
  -- block pairing with that sale even when the new bid itself was in USD.
  FOREACH code IN ARRAY ARRAY['USD','EUR','GBP'] LOOP
    PERFORM set_config('test.money',code,false);
    PERFORM set_config('test.relist','stale_unit',false);
    ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='original','stale prior unit / '||code;
    ASSERT vehicle_profile_read(md5('watch')::uuid)#>>'{sections,0,price,unit}'=code;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.money','EUR',false);
  FOREACH key IN ARRAY ARRAY['withdrawn_prior','other_prior','no_prior'] LOOP
    PERFORM set_config('test.relist',key,false);
    ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='original',key;
    ASSERT vehicle_profile_read(md5('watch')::uuid)#>>'{sections,0,price,unit}'='EUR',key;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.relist','ok',false);
  PERFORM set_config('test.closed','sold',false);
  FOREACH sub IN ARRAY ARRAY['car','watch'] LOOP
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original',sub;
    denied:=denied+1;
    PERFORM set_config('test.money','USD',false);
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='Last recorded sale',sub;
    PERFORM set_config('test.money','EUR',false);
  END LOOP;
  RAISE NOTICE 'Both addresses, three bid currencies, earlier USD sale, separate sold cases and % refusals',denied;
END $contract$;
RESET ROLE;
\ir ../rollbacks/20261223204918_bat_relisted_native_bid_down.sql
\ir ../rollbacks/20261223204918_bat_relisted_native_bid_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
END $$;
