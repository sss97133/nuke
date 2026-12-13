-- Run from test_native_listing_profile_evidence.sql in its fresh DM fixture.
-- Only synthetic source shapes. The call at the end follows the shared profile reader.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database required'; END IF; END $$;

CREATE VIEW public.vehicle_events AS
SELECT * FROM jsonb_to_recordset(current_setting('test.episodes',true)::jsonb)
AS r(id uuid, vehicle_id uuid, source_platform text, source_listing_id text, event_type text, event_status text,
     source_url text, metadata jsonb, current_price numeric, bid_count int, ended_at timestamptz, sold_at timestamptz,
     final_price numeric, currency_code text, duplicate_of_event_id uuid, price_kind text, identity_check text, source_suspect text[]);
CREATE VIEW public.classified_asks_live AS
SELECT * FROM jsonb_to_recordset(current_setting('test.offers',true)::jsonb)
AS r(vehicle_id uuid, event_id uuid, observation_id uuid, source_platform text, current_price numeric, card jsonb,
     witnessed_at timestamptz, live_until timestamptz, ends_at timestamptz);
CREATE VIEW public.vehicle_price_history AS
SELECT * FROM jsonb_to_recordset(current_setting('test.quotes',true)::jsonb)
AS r(vehicle_id uuid, source text, price_type text, proof_type text, proof_url text, value numeric, as_of timestamptz,
     logged_by uuid, is_outlier boolean, is_estimate boolean, is_approximate boolean, notes text);

CREATE TEMP TABLE saved_prices AS
  SELECT * FROM vehicle_price_facts(ARRAY(SELECT id FROM vehicles));
\ir ../migrations/20261213040653_ebay_same_item_price.sql
\ir ../migrations/20261213040653_ebay_same_item_price.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT * FROM saved_prices EXCEPT ALL SELECT * FROM vehicle_price_facts(ARRAY(SELECT id FROM vehicles))),
         'all fields on the existing dealer and unlisted rows remain unchanged';
END $$;

DO $check$
DECLARE
  car uuid := '10000000-0000-0000-0000-000000000001';
  oid0 uuid := '20000000-0000-0000-0000-000000000001';
  eid uuid := '30000000-0000-0000-0000-000000000001';
  url text := 'https://www.ebay.com/itm/123456789012';
  t text := '2026-01-03T19:11:23.121Z';
  v jsonb := jsonb_build_object('id',car,'is_public',true,'make','Example','year',1985,
    'sale_status','available','asking_price',20000,'is_for_sale',false,'listing_url',replace(url,'www.',''));
  o jsonb := jsonb_build_object('id',oid0,'vehicle_id',car,'kind','listing','observed_at','2026-01-01',
    'extraction_method','ebay_browse_api_v1','is_superseded',false,'source_url',url);
  m jsonb := jsonb_build_object('item_id','v1|123456789012|0','observation_id',oid0,'price_kind','buy_it_now',
    'buying_options',jsonb_build_array('FIXED_PRICE','BEST_OFFER'), 'price_snapshot_id','50000000-0000-0000-0000-000000000001',
    'price_original','{"currency":"USD","amount":17000,"converted":false}'::jsonb,
    'price_changed_at',t,'source_observed_at',t,'last_checked_at',t,'currency','USD');
  e jsonb := jsonb_build_object('id',eid,'vehicle_id',car,'source_url',url,'source_platform','ebay_motors',
    'source_listing_id','123456789012','event_type','listing','event_status','active',
    'current_price',17000,'currency_code','USD','metadata',m);
  q jsonb := jsonb_build_object('vehicle_id',car,'proof_url',url,'source','ebay_motors','price_type','asking',
    'proof_type','listing','is_estimate',false,'is_approximate',false,'is_outlier',false);
  before_q jsonb := q || '{"value":20000,"as_of":"2026-01-01"}';
  after_q jsonb := q || jsonb_build_object('value',17000,'as_of',t,
    'notes','ebay item 123456789012 search page 50000000-0000-0000-0000-000000000001');
  a jsonb := jsonb_build_object('vehicle_id',car,'event_id',eid,'observation_id',oid0,'source_platform','ebay_motors',
    'current_price',17000,'card',jsonb_build_object('price_kind','buy_it_now','url',url),
    'witnessed_at',t,'live_until',now()+interval '1 hour');
  patch jsonb;
  rec record;
  headline jsonb;
BEGIN
  PERFORM set_config('test.vehicles', jsonb_build_array(v)::text, false);
  PERFORM set_config('test.vehicle_observations', jsonb_build_array(o)::text, false);
  PERFORM set_config('test.episodes', jsonb_build_array(e)::text, false);
  PERFORM set_config('test.offers', jsonb_build_array(a)::text, false);
  PERFORM set_config('test.quotes', jsonb_build_array(before_q,after_q)::text, false);
  SELECT * INTO STRICT rec FROM vehicle_price_facts(array[car]);
  ASSERT rec.price_kind='ask' AND rec.price_amount=17000 AND rec.price_as_of=t::timestamptz AND rec.ask_amount=17000
     AND rec.source_url=url AND rec.platform='ebay_motors' AND rec.outcome='for_sale', 'same item gets its changed quote';
  headline := vehicle_profile_read(car)#>'{sections,0,price}';
  ASSERT headline->>'value'='17000' AND (headline->>'observed_at')::timestamptz=t::timestamptz
     AND headline#>>'{source,url}'=url, 'price, clock and source reach the profile together';

  PERFORM set_config('test.episodes',jsonb_build_array(e||jsonb_build_object('metadata',m||
    '{"last_checked_via":"ebay_browse_getItem","source_observed_at":"2026-01-05T00:00:00.000Z",
     "last_checked_at":"2026-01-05T00:00:00.000Z"}'))::text,false);
  PERFORM set_config('test.offers',jsonb_build_array(a||'{"witnessed_at":"2026-01-05T00:00:00.000Z"}')::text,false);
  ASSERT (SELECT price_amount=17000 AND price_as_of=t::timestamptz FROM vehicle_price_facts(array[car])),
         'unchanged revisit preserves dated change';
  PERFORM set_config('test.offers',jsonb_build_array(a)::text,false);
  FOR patch IN SELECT value FROM jsonb_array_elements('[{"identity_check":"mismatch"},{"source_suspect":["conflict"]}]') LOOP
    PERFORM set_config('test.episodes',jsonb_build_array(e||patch)::text,false);
    ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(array[car])), 'identity conflict';
  END LOOP;
  FOR patch IN SELECT value FROM jsonb_array_elements('[{"buying_options":["FIXED_PRICE","AUCTION"]},
    {"price_kind":"current_bid"},{"price_original":{"amount":17000,"currency":"CAD","converted":true}},
    {"observation_id":"oops"},{"item_id":"v1|123456789012|2"},{"price_snapshot_id":null},
    {"price_changed_at":"2026-01-02T00:00:00.000Z"}]') LOOP
    PERFORM set_config('test.episodes',jsonb_build_array(e||jsonb_build_object('metadata',m||patch))::text,false);
    ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(array[car])), 'wrong quote proof, bid, variant or currency';
  END LOOP;
  PERFORM set_config('test.episodes',jsonb_build_array(e,e||jsonb_build_object('vehicle_id',eid))::text,false);
  ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(array[car])), 'conflicting parent';
  PERFORM set_config('test.episodes',jsonb_build_array(e)::text,false);
  FOR patch IN SELECT value FROM jsonb_array_elements('[{"current_price":16000},{"ends_at":"2025-01-01"},
    {"live_until":"2026-01-01"},{"event_id":null},{"witnessed_at":"2025-01-01"}]') LOOP
    PERFORM set_config('test.offers',jsonb_build_array(a||patch)::text,false);
    ASSERT (SELECT price_kind IS DISTINCT FROM 'ask' AND ask_amount=17000 AND outcome='unknown'
       FROM vehicle_price_facts(array[car])), 'expired or conflicting board must not revive the initial ask';
  END LOOP;
  PERFORM set_config('test.offers',jsonb_build_array(a)::text,false);
  PERFORM set_config('test.quotes',jsonb_build_array(after_q)::text,false);
  ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(array[car])), 'untraced original scalar';
  PERFORM set_config('test.quotes',jsonb_build_array(before_q,after_q)::text,false);
  PERFORM set_config('test.vehicle_observations',jsonb_build_array(o||'{"is_superseded":true}')::text,false);
  ASSERT (SELECT ask_amount=20000 FROM vehicle_price_facts(array[car])), 'withdrawn listing';
  PERFORM set_config('test.vehicle_observations',jsonb_build_array(o)::text,false);
  FOR patch IN SELECT value FROM jsonb_array_elements('[{"listing_url":"https://www.ebay.com/itm/123456789013"},
    {"listing_updated_at":"2026-02-01"},{"is_public":false},{"sale_status":"sold"},{"sale_status":"auction_live","high_bid":19000}]') LOOP
    PERFORM set_config('test.vehicles',jsonb_build_array(v||patch)::text,false);
    ASSERT NOT EXISTS (SELECT FROM vehicle_price_facts(array[car]) WHERE ask_amount = 17000), 'no other episode or overwritten status';
  END LOOP;
  ASSERT (SELECT price_kind='bid' AND price_amount=19000 FROM vehicle_price_facts(array[car])), 'bid still wins';
END $check$;
