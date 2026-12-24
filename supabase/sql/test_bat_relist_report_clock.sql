-- Run only in empty disposable PostgreSQL 17. Reuse earlier public-reader
-- contracts, including the unrelated-vehicle, direct-result and prior-sale cases.
\ir test_bat_auction_url_probe.sql
\ir ../migrations/20261223231132_bat_auction_url_probe.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
-- Match the deployed reader. Avoid compiling the synthetic union views
-- for each subcase on clusters with JIT on by default.
SET jit=off;
-- Exercise the cached plan with different addresses, outcomes and units.
SET plan_cache_mode='force_generic_plan';
SET test.relist='ok';
SET test.money='USD';
SET test.closed='sold';
SET test.shift='1 second';
SET test.retired='no';

CREATE FUNCTION posted_at() RETURNS timestamptz LANGUAGE sql STABLE AS $$
  SELECT closed_at()+current_setting('test.shift')::interval
$$;
CREATE FUNCTION with_merge() RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.retired') IN ('yes','no_bid')
$$;
CREATE FUNCTION with_bid() RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT current_setting('test.retired')='yes'
$$;

ALTER VIEW vehicles RENAME TO before_merge;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT * FROM before_merge
 UNION ALL
 SELECT (jsonb_populate_record(v,jsonb_build_object(
   'id',md5('archived')::uuid,'status',CASE WHEN flaw('active_old') THEN 'active' ELSE 'merged' END,
   'deleted_at',CASE WHEN NOT flaw('no_delete') THEN closed_at()+
       CASE WHEN flaw('late_merge') THEN interval '1 minute' ELSE interval '-3 hours' END END,
   'merged_into_vehicle_id',md5(CASE WHEN flaw('indirect') THEN 'elsewhere' ELSE 'car' END)::uuid,
   'owner_id',CASE WHEN flaw('owner_old') THEN md5('someone')::uuid END,
   'vin',CASE WHEN flaw('archived_vin') THEN 'ARCHIVED' END,
   'is_public',NOT flaw('hidden_old'),
   'origin_metadata',CASE WHEN flaw('other_post') THEN v.origin_metadata||'{"external_id":"123456"}'::jsonb
                          ELSE v.origin_metadata END,
   'listing_url',CASE WHEN flaw('other_listing') THEN lot()||'/' ELSE lot() END,
   'year',CASE WHEN flaw('old_year') THEN 1980 ELSE v.year END,
   'high_bid',CASE WHEN flaw('old_higher') THEN 24001 ELSE 22000 END,
   'sale_price',CASE WHEN flaw('old_price') THEN 23400 END))).*
 FROM before_merge v WHERE v.id=md5('watch')::uuid AND with_merge() AND NOT flaw('absent_old');

ALTER VIEW vehicle_events RENAME TO before_comment;
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(e,jsonb_build_object(
   'sale_truth_role',CASE WHEN e.id=md5('prior')::uuid AND flaw('held_hammer') THEN 'hammer_unverified'
                           WHEN e.id=md5('prior')::uuid AND flaw('prior_ask') THEN 'ask' END,
   'metadata',e.metadata||jsonb_build_object('live_stream',jsonb_build_object(
       'terminal_observation_id',md5(CASE WHEN flaw('wrong_id') THEN 'unrelated' ELSE 'witness' END)::uuid,
       'terminal_received_at',CASE WHEN flaw('wrong_receipt') THEN '2024-06-01T20:00:06Z' ELSE '2024-06-01T20:00:05Z' END),
       'sale_time_basis',CASE WHEN flaw('dated_sale') THEN 'native_system_comment_timestamp'
                              WHEN flaw('unsupported_basis') THEN 'estimate' END),
   'merged_from_vehicle_id',CASE WHEN with_merge() AND e.id=md5('current')::uuid AND NOT flaw('only_auction')
                                 THEN md5('archived')::uuid END,
   'sold_at',CASE WHEN e.id=md5('current')::uuid AND (flaw('dated_sale') OR flaw('uncited_sale')) THEN posted_at()
                  WHEN e.id=md5('current')::uuid AND flaw('later_sale_time') THEN posted_at()+interval '1 second'
                  ELSE e.sold_at END))).*,NULL::text price_kind
 FROM before_comment e
 UNION ALL
 SELECT (jsonb_populate_record(e,jsonb_build_object(
   'id',md5(x.k)::uuid,'vehicle_id',CASE WHEN x.k='original' AND flaw('copy_car') THEN md5('other')::uuid ELSE md5('car')::uuid END,
   'source_platform','cars_and_bids','source_url','https://carsandbids.com/auctions/AbcdEfg1/1988-example',
   'source_listing_id',CASE WHEN x.k='original' THEN CASE WHEN flaw('copy_key') THEN 'abcdefg1' ELSE 'AbcdEfg1' END END,
   'event_status',CASE WHEN x.k='original' THEN 'reserve_not_met' WHEN flaw('copy_live') THEN 'active' ELSE 'unsold' END,
   'sale_outcome',CASE WHEN x.k='original' THEN 'bid_to' END,
   'final_price',CASE WHEN x.k='copy' THEN 15000 END,'high_bid',CASE WHEN x.k='original' THEN 15000 END,
   'current_price',CASE WHEN x.k='original' THEN 15000 END,
   'ended_at',CASE WHEN x.k='original' THEN closed_at()+CASE WHEN flaw('copy_future') THEN interval '1 minute' ELSE interval '-1 year' END END,
   'sold_at',CASE WHEN x.k='copy' THEN closed_at()-interval '1 year'+CASE WHEN flaw('copy_time') THEN interval '1 day' ELSE interval '0' END END,
   'duplicate_of_event_id',CASE WHEN x.k='copy' AND NOT flaw('no_link') THEN md5('original')::uuid END,
   'currency_code',CASE WHEN flaw('copy_unit') AND x.k='copy' THEN 'EUR' ELSE 'USD' END,
   'metadata',CASE WHEN x.k='copy' AND NOT flaw('copy_proof')
     THEN '{"episode_supersessions":[{"corrections":{"event_status":{"replacement":"unsold"}}}]}'::jsonb
     ELSE '{}'::jsonb END,
   'price_basis_conflict',flaw('copy_conflict')))).*,
   CASE WHEN x.k='copy' AND NOT flaw('copy_kind') THEN 'high_bid_unsold' END
 FROM before_comment e CROSS JOIN (VALUES ('copy'),('original')) x(k)
 WHERE e.id=md5('current')::uuid AND (current_setting('test.relist') LIKE 'copy_%' OR flaw('no_link'));

ALTER TABLE auction_events RENAME TO probe_lots;
ALTER VIEW recorded_lots RENAME TO before_old_bid;
CREATE VIEW auction_events WITH (security_invoker=true) AS
 SELECT a.*,lot() AS canonical_listing_url,closed_at()-interval '10 minutes' AS updated_at FROM before_old_bid a
 UNION ALL
 SELECT (jsonb_populate_record(a,jsonb_build_object(
    'id',md5('bid-'||g.n)::uuid,'vehicle_id',md5(CASE WHEN flaw('other_holder') THEN 'unrelated' ELSE 'archived' END)::uuid,
    'source_url',CASE WHEN flaw('other_spelling') THEN lot()||'/' ELSE lot() END,
    'auction_end_date',closed_at()+CASE WHEN flaw('newer_lot') THEN interval '1 second' ELSE interval '-5 minutes' END,
    'currency_code',CASE WHEN flaw('old_unit') THEN 'EUR' END,
    'outcome',CASE WHEN flaw('old_terminal') THEN 'reserve_not_met' ELSE 'live' END,
    'high_bid',CASE WHEN flaw('different_bid') THEN 23000 ELSE 22000 END,
    'winning_bid',CASE WHEN flaw('old_win') THEN 24000 END,
    'total_bids',CASE WHEN flaw('more_bids') THEN 11 ELSE 5 END,
    'price_basis_conflict',flaw('old_conflict'),
    'raw_data',CASE WHEN flaw('old_accepted') THEN '{"post_auction_sale":{"price":21000}}'::jsonb
                    WHEN flaw('old_retracted') THEN '{"withdrawn_at":"2024-06-02"}'::jsonb ELSE '{}'::jsonb END))).*,
    CASE WHEN flaw('other_canonical') THEN lot()||'-2' ELSE lot() END,
    closed_at()+CASE WHEN flaw('late_write') THEN interval '1 second' ELSE interval '-15 minutes' END
 FROM before_old_bid a CROSS JOIN generate_series(1,CASE WHEN flaw('extra_bid') THEN 2 ELSE 1 END) g(n)
 WHERE with_bid();
ALTER VIEW auction_events_canonical RENAME TO before_lot;
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(a,jsonb_build_object('merged_from_vehicle_id',
    CASE WHEN with_merge() AND NOT flaw('only_event') THEN md5(CASE WHEN flaw('mixed_merge') THEN 'other' ELSE 'archived' END)::uuid END))).*
 FROM before_lot a;

ALTER VIEW vehicle_observations RENAME TO before_post;
CREATE VIEW vehicle_observations WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(o,jsonb_build_object('observed_at',posted_at(),
    'structured_data',jsonb_set(o.structured_data,'{public_live_frame,data,comment,timestamp}',
       to_jsonb(extract(epoch FROM posted_at())::bigint+CASE WHEN flaw('wrong_clock') THEN 1 ELSE 0 END))
      || jsonb_build_object('previous_scheduled_end',
             CASE WHEN flaw('missing_end') THEN NULL WHEN flaw('wrong_end') THEN '2024-06-01T19:58:00Z'
                  WHEN flaw('bad_end') THEN '2024-02-31T20:00:00Z' WHEN flaw('no_zone') THEN '2024-06-01T20:00:00'
                  ELSE '2024-06-01T20:00:00+00:00' END)))).*
 FROM before_post o;
GRANT SELECT ON vehicles,vehicle_events,auction_events,auction_events_canonical,vehicle_observations TO anon;

SET ROLE anon;
DO $$ BEGIN
  ASSERT vehicle_profile_read(md5('watch')::uuid)#>>'{sections,0,priceLabel}'='original';
END $$;
RESET ROLE;
\ir ../migrations/20261223233240_bat_relist_report_clock.sql
\ir ../migrations/20261223233240_bat_relist_report_clock.sql

CREATE FUNCTION pg_temp.check_relist_address(sub text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER AS $contract$
DECLARE
  key text;
  shift text;
  old text;
  outcome text;
  code text;
  doc jsonb;
  h jsonb;
  denied integer:=0;
  allowed integer:=0;
BEGIN
  ASSERT current_user='anon' AND sub IN ('car','watch');
  FOREACH outcome IN ARRAY ARRAY['sold','reserve_not_met'] LOOP
    PERFORM set_config('test.closed',outcome,false);
    FOREACH code IN ARRAY ARRAY['USD','EUR','GBP'] LOOP
      CONTINUE WHEN outcome='sold' AND code<>'USD';
      PERFORM set_config('test.money',code,false);
      FOREACH old IN ARRAY ARRAY['no','no_bid','yes'] LOOP
        CONTINUE WHEN old<>'no' AND outcome<>'sold';
        PERFORM set_config('test.retired',old,false);
        FOREACH shift IN ARRAY ARRAY['0 seconds','1 second','2 seconds','59 seconds'] LOOP
          PERFORM set_config('test.shift',shift,false);
          PERFORM set_config('test.relist','ok',false);
          doc:=vehicle_profile_read(md5(sub)::uuid)#>'{sections,0}';
          h:=doc->'header_form';
          ASSERT doc#>>'{price,value}'='24000' AND doc#>>'{price,unit}'=code
              AND doc#>>'{price,source,url}'=lot() AND doc#>>'{price,source,method}'=CASE WHEN won() THEN 'sold' ELSE 'bid' END
              AND (doc#>>'{price,observed_at}')::timestamptz=posted_at(),
              sub||'/'||outcome||'/'||code||'/'||old||'/'||shift||' '||doc::text;
          ASSERT h#>>'{items,0,value,result_kind}'=outcome AND h#>>'{items,0,value,currency}'=code
              AND (h#>>'{items,0,value,at}')::timestamptz=posted_at()
              AND h#>>'{evidence,vehicle_id}'=md5('car')::uuid::text
              AND h#>>'{evidence,tracker_id}'=md5('watch')::uuid::text;
          ASSERT h#>>'{evidence,binding}'='bat_relisted_comment_v1'
            AND h#>>'{evidence,comment_id}'='888888' AND (h#>>'{evidence,ended_at}')::timestamptz=closed_at();
          IF sub='car' AND NOT won() THEN ASSERT h#>>'{prior_sale,value}'='19500' AND h#>>'{prior_sale,unit}'='USD';
          ELSE ASSERT h->'prior_sale' IS NULL; END IF;
          allowed:=allowed+1;
        END LOOP;
      END LOOP;
    END LOOP;
  END LOOP;

  PERFORM set_config('test.money','USD',false);
  PERFORM set_config('test.closed','sold',false);
  PERFORM set_config('test.retired','no',false);
  PERFORM set_config('test.shift','2 seconds',false);
  PERFORM set_config('test.relist','copy_good',false);
  ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='Last recorded sale',sub||' earlier duplicate';
  allowed:=allowed+1;
  FOREACH key IN ARRAY ARRAY['copy_car','copy_key','copy_live','copy_time','copy_future','no_link','copy_unit',
                             'copy_proof','copy_conflict','copy_kind'] LOOP
    PERFORM set_config('test.relist',key,false);
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original',sub||' / copy / '||key;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.relist','dated_sale',false);
  ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='Last recorded sale';
  allowed:=allowed+1;
  PERFORM set_config('test.relist','ok',false);
  FOREACH shift IN ARRAY ARRAY['60 seconds','-1 second','2.1 seconds'] LOOP
    PERFORM set_config('test.shift',shift,false);
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original',shift;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.shift','2 seconds',false);
  FOREACH key IN ARRAY ARRAY['missing_end','wrong_end','bad_end','no_zone','wrong_clock','wrong_receipt','wrong_id',
      'unsupported_basis','uncited_sale','later_sale_time','edited','unapproved','retired','bad_time','tie',
      'episode_other','episode_watch','wrong_monitor','changed_native','owner_car','private_message',
      'basis','long_id','subsequent','withdrawn_current','second_result','owner_watch','replacement'] LOOP
    PERFORM set_config('test.relist',key,false);
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original',sub||' / '||key;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.retired','yes',false);
  FOREACH key IN ARRAY ARRAY['only_event','only_auction','mixed_merge','absent_old','indirect','active_old','no_delete',
      'late_merge','owner_old','archived_vin','hidden_old','other_post','other_listing','old_year','old_price',
      'old_higher','other_holder','other_spelling','newer_lot','old_unit','old_terminal','different_bid',
      'old_win','more_bids','old_conflict','old_accepted','old_retracted','other_canonical','late_write','extra_bid',
      'wrong_id','wrong_receipt','missing_end','withdrawn_current'] LOOP
    PERFORM set_config('test.relist',key,false);
    ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original',sub||' / retired / '||key;
    denied:=denied+1;
  END LOOP;
  PERFORM set_config('test.relist','ok',false);
  PERFORM set_config('test.closed','reserve_not_met',false);
  ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original';
  denied:=denied+1;
  PERFORM set_config('test.retired','no',false);
  PERFORM set_config('test.closed','sold',false);
  PERFORM set_config('test.shift','0 seconds',false);
  PERFORM set_config('test.relist','unsupported_basis',false);
  ASSERT vehicle_profile_read(md5(sub)::uuid)#>>'{sections,0,priceLabel}'='original';
  denied:=denied+1;
  ASSERT allowed=26 AND denied=77;
  RAISE NOTICE 'Relisted results at % with separate posting and end clocks. % accepted, % protected',sub,allowed,denied;
END $contract$;
SET ROLE anon;
SELECT pg_temp.check_relist_address('car');
SELECT pg_temp.check_relist_address('watch');
DO $history$
DECLARE
  code text;
  h jsonb;
BEGIN
  PERFORM set_config('test.retired','no',false);
  PERFORM set_config('test.closed','reserve_not_met',false);
  PERFORM set_config('test.shift','2 seconds',false);
  PERFORM set_config('test.relist','held_hammer',false);
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,header_form,prior_sale,sale_truth_role}'='hammer_unverified';
  PERFORM set_config('test.relist','prior_ask',false);
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,priceLabel}'='original';
  PERFORM set_config('test.shift','0 seconds',false);
  PERFORM set_config('test.relist','missing_end',false);
  FOREACH code IN ARRAY ARRAY['USD','EUR'] LOOP
    PERFORM set_config('test.money',code,false);
    h:=vehicle_profile_read(md5('watch')::uuid)#>'{sections,0,header_form}';
    ASSERT h#>>'{items,0,value,result_kind}'='reserve_not_met';
    IF code='USD' THEN ASSERT h#>'{evidence,binding}' IS NULL;
    ELSE ASSERT h#>>'{evidence,binding}'='bat_relisted_native_bid_v1';
    END IF;
  END LOOP;
END $history$;
RESET ROLE;
\ir ../rollbacks/20261223233240_bat_relist_report_clock_down.sql
\ir ../rollbacks/20261223233240_bat_relist_report_clock_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
END $$;
RESET jit;
RESET plan_cache_mode;
