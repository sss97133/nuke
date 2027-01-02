-- Reuse the direct-close fixture and its disposable-PG17 guard.
\ir test_bat_direct_terminal_header.sql
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
\ir ../migrations/20261223191212_bat_after_reserve_header.sql
\ir ../migrations/20261223191212_bat_after_reserve_header.sql

SET test.result='sold';
SET test.direct='ok';
SET ROLE anon;
DO $$ BEGIN
  ASSERT vehicle_profile_read(md5('car')::uuid)#>>'{sections,0,header_form,evidence,binding}'='bat_direct_terminal_v1';
END $$;
RESET ROLE;

CREATE FUNCTION accepted_at() RETURNS timestamptz LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN flaw('reversed') THEN closed_at()+interval '1 second'
              WHEN flaw('different_day') THEN timestamptz '2024-06-02 07:10Z'
              ELSE timestamptz '2024-06-02 02:21:26Z' END $$;
CREATE FUNCTION accept_receipt() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN flaw('same_receipt') THEN receipt_time()
              WHEN flaw('bad_accept_clock') THEN '2024-15-99T11:55:88Z'
              ELSE '2024-06-02T08:10:00Z' END $$;
-- These are synthetic inputs. Preserve the existing direct profile columns,
-- row filters and competing lots while reproducing the two sale clocks.
ALTER VIEW vehicles RENAME TO direct_vehicle;
CREATE VIEW vehicles WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(x,jsonb_build_object(
   'reserve_status',CASE WHEN flaw('met') THEN 'reserve_met' ELSE 'reserve_not_met' END,
   'auction_end_date',CASE WHEN flaw('bad_end') THEN 'not a time' ELSE '2024-06-01T20:00:00Z' END
 ))).* FROM direct_vehicle x;
ALTER VIEW vehicle_events RENAME TO direct_event;
CREATE VIEW vehicle_events WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(x,jsonb_build_object(
   'metadata',x.metadata||jsonb_build_object('source','extract-bat-core',
     'reserve_status',CASE WHEN flaw('wrong_reserve') THEN 'reserve_met' ELSE 'reserve_not_met' END,
     'sale_time_basis',CASE WHEN NOT flaw('snapshot') THEN 'native_system_comment_timestamp' END),
   'sold_at',CASE WHEN flaw('snapshot') OR flaw('day_only') THEN date_trunc('day',closed_at())
                  WHEN flaw('wrong_sale_time') THEN closed_at() ELSE accepted_at() END
 ))).* FROM direct_event x;
GRANT SELECT ON vehicles,vehicle_events TO anon;
CREATE OR REPLACE VIEW auction_events_canonical WITH (security_invoker=true) AS
 SELECT (jsonb_populate_record(x,jsonb_build_object(
   'raw_data',x.raw_data||jsonb_build_object('source_read',jsonb_build_object(
     'at',CASE WHEN flaw('wrong_capture') THEN receipt_time()
               WHEN flaw('snapshot') THEN '2024-06-02T08:10:05Z' ELSE accept_receipt() END,
     'basis',CASE WHEN flaw('snapshot') THEN 'cached_snapshot' ELSE 'direct_fetch' END))
 ))).* FROM auction_events x;

CREATE OR REPLACE VIEW vehicle_observations WITH (security_invoker=true) AS
 WITH frames AS (
   SELECT name,name='witness' accepted, name='html' page,
     CASE name WHEN 'witness' THEN accepted_at()
       WHEN 'html' THEN CASE WHEN flaw('stale_page') THEN accepted_at() ELSE timestamptz '2024-06-02 08:10:08Z' END
       ELSE closed_at()+interval '2 seconds' END posted,
     CASE WHEN name='witness' AND NOT flaw('same_comment') THEN 888888 ELSE 777777 END cid
   FROM (VALUES ('miss'),('witness'),('html'),('extra')) t(name)
   WHERE (name<>'extra' OR flaw('extra')) AND NOT flaw('missing_'||name)
 )
 SELECT md5(name)::uuid id,md5('car')::uuid vehicle_id,posted observed_at,'sale_result'::text kind,
  CASE WHEN flaw('other_url') AND page THEN lot()||'-4' ELSE lot() END source_url,
  '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid source_id,
  CASE WHEN page THEN 'html_match' ELSE 'bat_public_live_v1' END extraction_method,
  flaw('retired_'||name) is_superseded,CASE WHEN flaw('replaced_'||name) THEN md5('new')::uuid END superseded_by,
  repeat('a',64) content_hash,
  CASE WHEN NOT page THEN 'public-live:55555:comment-added:comment:'||cid||':'||repeat('a',64) END source_identifier,
  jsonb_build_object('binding','bat_auctions_page','native_post_id',55555,'source_url_match',true)
    ||CASE WHEN flaw('tracked') THEN '{"binding_resolved_by":"lot_slug"}'::jsonb ELSE '{}'::jsonb END vehicle_match_signals,
  CASE WHEN page THEN
    jsonb_build_object('sale_price',CASE WHEN flaw('page_sale') THEN 23000 ELSE 24000 END,
      'high_bid',CASE WHEN flaw('page_bid') THEN 23500 ELSE 23000 END)
      ||CASE WHEN flaw('page_unit') THEN '{"currency":"CAD"}'::jsonb
             WHEN flaw('bad_number') THEN '{"high_bid":"23000"}'::jsonb
             WHEN flaw('bad_digit') THEN '{"high_bid":23000.1}'::jsonb ELSE '{}'::jsonb END
  ELSE
    jsonb_build_object('native_post_id',55555,'clock_basis','native_comment_timestamp',
     'transport',CASE WHEN accepted THEN 'direct_html' ELSE 'public_pusher' END,
     'received_at',CASE WHEN accepted THEN accept_receipt() WHEN flaw('wrong_first') THEN accept_receipt() ELSE receipt_time() END,
     'public_live_frame',jsonb_build_object('event','comment-added','data',jsonb_build_object('post_id',55555,
       'comment',jsonb_build_object('post',CASE WHEN flaw('post_'||name) THEN 55556 ELSE 55555 END,'id',cid,
        'type',CASE WHEN accepted AND NOT flaw('wrong_type') THEN 'bat-rnm-accepted' ELSE 'bat-bid-reserve' END,
        'approved',CASE WHEN flaw('hidden_'||name) THEN 0 ELSE 1 END,'wasEdited',flaw('edited_'||name),
        'timestamp',CASE WHEN flaw('wrong_clock') THEN 0 ELSE extract(epoch FROM posted)::bigint END,
        'content',CASE WHEN accepted AND flaw('changed_sale') THEN 'Sold on 06/01/2024 for $24,010 to example'
          WHEN accepted AND flaw('changed_day') THEN 'Sold on 06/02/2024 for $24,000 to example'
          WHEN accepted THEN 'Sold on 06/01/2024 for $24,000 to example'
          WHEN flaw('no_unit') THEN 'Reserve not met on 06/01/24 at $23,000'
          WHEN flaw('changed_bid') THEN 'Reserve not met on 06/01/24 at USD $22,000'
          WHEN flaw('unpadded') THEN 'Reserve not met on 6/1/24 at USD $23,000'
          WHEN flaw('wrong_unpadded') THEN 'Reserve not met on 6/2/24 at USD $23,000'
          ELSE 'Reserve not met on 06/01/24 at USD $23,000' END))))
  END || CASE WHEN flaw('withdrawn_'||name) THEN '{"withdrawn_at":"2024-08-03"}'::jsonb ELSE '{}'::jsonb END structured_data
 FROM frames;

\ir ../migrations/20270102140500_bat_unpadded_reserve_day.sql
\ir ../migrations/20270102140500_bat_unpadded_reserve_day.sql
SET ROLE anon;
DO $test$
DECLARE key text; h jsonb; f jsonb; negatives int:=0;
BEGIN
  FOREACH key IN ARRAY ARRAY['ok','snapshot','unpadded'] LOOP
    PERFORM set_config('test.direct',key,false);
    h:=vehicle_profile_read(md5('car')::uuid)#>'{sections,0}';
    f:=h->'header_form';
    ASSERT h#>>'{price,value}'='24000' AND h#>>'{price,unit}'='USD'
      AND h#>>'{price,source,method}'='sold' AND h#>>'{price,source,label}'='Bring a Trailer'
      AND h->>'priceLabel'='Last recorded sale' AND (h#>>'{price,observed_at}')::timestamptz=accepted_at(),key||h::text;
    ASSERT f#>>'{evidence,binding}'='bat_after_reserve_v1' AND f#>>'{evidence,observation_id}'=md5('witness')::uuid::text
      AND f#>>'{evidence,comment_id}'='888888' AND f#>>'{evidence,source_checked_at}'=accept_receipt()
      AND f#>>'{evidence,page_observation_id}'=md5('html')::uuid::text
      AND f#>>'{reserve_result,amount}'='23000' AND f#>>'{reserve_result,reported}'='reserve_not_met'
      AND f#>>'{reserve_result,comment_id}'='777777' AND f#>>'{reserve_result,source_checked_at}'=receipt_time()
      AND f#>>'{reserve_result,observation_id}'=md5('miss')::uuid::text
      AND (f#>>'{reserve_result,at}')::timestamptz=closed_at()+interval '2 seconds'
      AND jsonb_array_length(f->'items')=1 AND f#>>'{items,0,value,result_kind}'='reported_sale'
      AND f#>>'{items,0,value,on}'='2024-06-01' AND f#>>'{items,0,value,amount}'='24000',key||h::text;
    ASSERT h::text NOT LIKE '%to example%';
  END LOOP;
  FOREACH key IN ARRAY ARRAY['private','owned','deleted','merged','listed','rejected','unit','changed_native','count',
    'basis','outcome','wrong_id','subsequent','second_result','episode_other','episode_later','withdrawn_event',
    'private_message','active_listing','reserved','different','met','bad_end','wrong_reserve','wrong_first',
    'reversed','different_day','wrong_clock','bad_time','same_receipt','bad_accept_clock','wrong_capture',
    'wrong_sale_time','day_only','other_url','stale_page','extra','missing_miss','missing_witness','missing_html',
    'retired_miss','retired_witness','retired_html','replaced_miss','replaced_witness','replaced_html',
    'withdrawn_witness','withdrawn_miss','withdrawn_html','tracked','page_sale','page_bid','page_unit',
    'wrong_unpadded','bad_number','bad_digit','changed_bid','changed_sale','changed_day','no_unit','wrong_type',
    'edited_witness','edited_miss','post_witness','post_miss','hidden_miss','hidden_witness','same_comment'] LOOP
    PERFORM set_config('test.direct',key,false);
    h:=vehicle_profile_read(md5('car')::uuid)#>'{sections,0}';
    ASSERT h#>'{header_form,evidence}' IS NULL AND h#>>'{price,source,label}'='BAT'
      AND h->>'priceLabel'='Last recorded sale',key||h::text;
    negatives:=negatives+1;
  END LOOP;
  RAISE NOTICE 'Three acceptances and % conflicting states checked as anon',negatives;
END
$test$;
RESET ROLE;
\ir ../rollbacks/20270102140500_bat_unpadded_reserve_day_down.sql
\ir ../rollbacks/20270102140500_bat_unpadded_reserve_day_down.sql
\ir ../rollbacks/20261223191212_bat_after_reserve_header_down.sql
\ir ../rollbacks/20261223191212_bat_after_reserve_header_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
  ASSERT NOT (SELECT prosecdef FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
END $$;
