-- Run the installed PL/pgSQL branch on local projections. No user data.
\ir ../../migrations/20261228220506_profile_active_relist.sql
SELECT pg_temp.ok('profile keeps its caller and settings', pg_temp.at('vehicle_profile_read','f0b13014')
  AND state=pg_temp.profile_meta()) FROM kept WHERE label='profile meta';
SELECT pg_temp.state() AS relist_installed \gset
\ir ../../migrations/20261228220506_profile_active_relist.sql
SELECT pg_temp.ok('relist replay is a no-op', :'relist_installed'=pg_temp.state());
BEGIN;
CREATE TEMP VIEW sample AS SELECT
  current_setting('fixture.relist') AS variant, md5('car')::uuid AS car,
  CASE WHEN current_setting('fixture.relist') LIKE 'cross-%' THEN 'https://other.example/lot/past'
       ELSE 'https://bringatrailer.com/listing/previous' END AS prior,
  'https://bringatrailer.com/listing/new'::text AS active,
  now()-interval '2 months' AS closed_at, now()+interval '1 day' AS ends_at;
CREATE TEMP VIEW vehicles AS SELECT car id, variant<>'private' is_public,NULL::timestamptz deleted_at,
  NULL::uuid merged_into_vehicle_id,'vehicle'::text listing_kind,'bringatrailer'::text platform_source,
  CASE WHEN variant='summary-ended' THEN 'ended' ELSE 'auction_live' END sale_status,
  'reserve_not_met'::text auction_outcome,prior||'/' listing_url,CASE WHEN variant IN ('cross-new','moved-unproved') THEN 10000 ELSE 18000 END high_bid,
  CASE WHEN variant='intact' THEN closed_at::text ELSE ends_at::text END auction_end_date FROM sample;
CREATE TEMP VIEW auction_events_canonical AS
 SELECT md5('prior')::uuid id,car vehicle_id,CASE WHEN variant LIKE 'cross-%' THEN 'former_house' ELSE 'bat' END source,prior source_url,'reserve_not_met'::text outcome,
        closed_at auction_end_date,NULL::numeric winning_bid,18000::numeric high_bid,
        false price_basis_conflict,CASE WHEN variant<>'cross-null' THEN 'USD' END currency_code FROM sample
 UNION ALL
 SELECT md5('auction')::uuid,car,'bat',active,CASE WHEN variant='closed' THEN 'sold' ELSE 'live' END,
        ends_at,NULL,CASE WHEN variant='mismatch' THEN 11000 ELSE 10000 END,false,NULL FROM sample;
CREATE TEMP VIEW vehicle_events AS
 SELECT md5('former')::uuid id,car vehicle_id,CASE WHEN variant LIKE 'cross-%' THEN 'former_house' ELSE 'bat' END source_platform,'auction'::text event_type,
   prior source_url,closed_at ended_at,CASE WHEN variant LIKE 'cross-%' THEN 'reserve_not_met' ELSE 'ended' END event_status,NULL::uuid duplicate_of_event_id,
   CASE WHEN variant<>'cross-null' THEN 'bid_to' END sale_outcome,
   CASE WHEN variant IN ('cross-marker','marker-unproved') THEN now()-interval '10 days' END sold_at,NULL::numeric final_price,18000::numeric current_price,
   variant='conflicting' price_basis_conflict,CASE WHEN variant<>'cross-null' THEN 'USD' END currency_code FROM sample
 UNION ALL
 SELECT md5('episode')::uuid,car,'bat','auction',active,ends_at,'active',NULL,NULL,NULL,NULL,10000,false,NULL
   FROM sample WHERE variant<>'no-relist'
 UNION ALL
 SELECT md5('extra')::uuid,car,'bat','auction',active||'-2',ends_at,'active',NULL,NULL,NULL,NULL,10000,false,NULL
   FROM sample WHERE variant='two-episodes';
CREATE FUNCTION pg_temp.market_pulse_live() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s record; row_data jsonb;
BEGIN
  SELECT * INTO STRICT s FROM sample;
  IF s.variant IN ('qualified','typed','intact','private','sale','conflicting','no-relist','wrong-id','other-url')
    THEN RAISE EXCEPTION 'unrelated profile called the board (%)', s.variant; END IF;
  row_data := jsonb_build_array(s.car,1975,'A','B',10000,s.ends_at,now(),NULL,NULL,false,s.active||'/');
  RETURN jsonb_build_object(
    'auctions', CASE s.variant WHEN 'missing' THEN '[]'::jsonb WHEN 'ambiguous' THEN jsonb_build_array(row_data,row_data)
                ELSE jsonb_build_array(row_data) END,
    'bid_units', jsonb_build_object(s.active,CASE WHEN s.variant<>'unknown-unit' THEN 'EUR' END),
    'identity_links', CASE WHEN s.variant IN ('native','wrong-native') THEN '{}'::jsonb ELSE
      jsonb_build_object(s.active,jsonb_build_object('applied',s.variant NOT IN ('refusal','marker-unproved','moved-unproved'),'canonical_vehicle_id',s.car,
        'episode_id',md5(CASE WHEN s.variant='wrong-episode' THEN 'other' ELSE 'episode' END)::uuid,
        'auction_event_id',md5('auction')::uuid)) END,
    'native_state', CASE WHEN s.variant IN ('native','wrong-native') THEN
      jsonb_build_object(s.car,jsonb_build_object('auction_event_id',md5('auction')::uuid,'source_listing_claims',
        jsonb_build_object('basis','admitted_relisted_lot_binding','source_url',CASE WHEN s.variant='native' THEN s.active ELSE s.prior END)))
      ELSE '{}'::jsonb END);
END $$;

DO $$
DECLARE body text:=(SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
BEGIN
  body:=split_part(split_part(body,'-- active_relist_v1.',2),'-- end_active_relist_v1.',1);
  PERFORM pg_temp.ok('exercise the installed relist decision', position('public.market_pulse_live()' IN body)>0);
  EXECUTE $sql$
    CREATE FUNCTION pg_temp.review(p_vehicle_id uuid,relist_doc jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
    DECLARE relist_head jsonb:=relist_doc#>'{sections,0}'; relist_candidate record; relist_change jsonb;
    BEGIN
      -- $sql$||replace(body,'public.','pg_temp.')||$sql$
      RETURN relist_doc;
    END $f$
  $sql$;
END $$;
DO $$
DECLARE label text; s record; doc jsonb; p jsonb; h jsonb; got jsonb;
BEGIN
  FOREACH label IN ARRAY ARRAY[
    'live','summary-ended','native','unknown-unit','cross-old','cross-new','cross-null','cross-marker',
    'missing','ambiguous','refusal','wrong-episode','wrong-native','mismatch','closed','two-episodes','moved-unproved',
    'marker-unproved','conflicting','typed','qualified','sale','private','intact','no-relist','wrong-id','other-url'
  ] LOOP
    PERFORM set_config('fixture.relist',label,true);
    SELECT * INTO STRICT s FROM sample;
    p:=jsonb_build_object('value',CASE WHEN label IN ('cross-new','moved-unproved') THEN 10000 ELSE 18000 END,'unit','USD','observed_at',CASE WHEN label='summary-ended' THEN s.ends_at END,
      'source',jsonb_build_object('kind','listing','method',CASE WHEN label='sale' THEN 'sold' ELSE 'bid' END,
      'url',CASE WHEN label='other-url' THEN s.active ELSE s.prior END));
    IF label='qualified' THEN p:=p||'{"qualification":{"role":"reported_agreement"}}'; END IF;
    h:=jsonb_build_object('kind','masthead','make','Original','price',p,
      'priceLabel',CASE WHEN label='summary-ended' THEN 'High bid' WHEN label='cross-null' THEN 'Current bid · currency unrecorded' ELSE 'Current bid' END,
      'header_form',CASE WHEN label='typed' THEN '{}'::jsonb END);
    doc:=jsonb_build_object('vehicle_id',s.car,'sections',jsonb_build_array(h,'timeline'));
    got:=pg_temp.review(CASE WHEN label='wrong-id' THEN md5('another')::uuid ELSE s.car END,doc);
    PERFORM pg_temp.ok(label||' preserves other fields',
      (got#-'{sections,0,price}'#-'{sections,0,priceLabel}')=(doc#-'{sections,0,price}'#-'{sections,0,priceLabel}'));
    h:=got#>'{sections,0}';
    IF label IN ('live','summary-ended','native','unknown-unit','cross-old','cross-new','cross-null','cross-marker') THEN
      PERFORM pg_temp.ok(label||' same current price, unit, source and clock as the open lot',
        h#>>'{price,value}'='10000' AND h#>>'{price,source,label}'='BAT' AND h#>>'{price,source,url}'=s.active||'/' AND h#>'{price,observed_at}'='null'::jsonb
        AND h#>>'{price,unit}'=CASE WHEN label='unknown-unit' THEN '' ELSE 'EUR' END
        AND h->>'priceLabel'=CASE WHEN label='unknown-unit' THEN 'Current bid · currency unrecorded' ELSE 'Current bid' END);
    ELSIF label IN ('missing','ambiguous','refusal','wrong-episode','wrong-native','mismatch','closed','two-episodes','moved-unproved') THEN
      PERFORM pg_temp.ok(label||' only the dated earlier result',
        h#>>'{price,value}'='18000' AND h->>'priceLabel'='High bid' AND h#>>'{price,unit}'='USD'
        AND h#>'{price,observed_at}'=to_jsonb(date_trunc('day',s.closed_at)) AND h#>>'{price,source,url}'=s.prior);
    ELSIF label='marker-unproved' THEN
      PERFORM pg_temp.ok('no price when a sale marker conflicts and the current lot is unconfirmed',
        h->>'price' IS NULL AND h->>'priceLabel' IS NULL);
    ELSE
      PERFORM pg_temp.ok(label||' unchanged profile',got=doc);
    END IF;
  END LOOP;
END $$;
ROLLBACK;
\ir profile_lot_day_contract.sql
\ir ../../rollbacks/20261228220506_profile_active_relist_down.sql
\ir ../../rollbacks/20261228220506_profile_active_relist_down.sql
SELECT pg_temp.ok('relist rollback restores the original body and attributes', pg_temp.at('vehicle_profile_read','1d141745')
 AND state=pg_temp.profile_meta()) FROM kept WHERE label='profile meta';
