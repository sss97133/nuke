-- Disposable PostgreSQL 17 contract: an ad's price has the currency the ad's own record states (20261231235940).
-- Every ad of the earlier contracts is read twice, without a stated currency and with one: only the unit and its label may differ.
\set ON_ERROR_STOP on
\ir test_classified_craigslist_card_source.sql
\ir ../migrations/20261230055324_classified_craigslist_card_source.sql

-- The stand-in's headline is a constant. Give it production's own lines for the price, its unit and its label.
DO $head$
DECLARE
  body text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  was text := $o$AS (SELECT '{}'::jsonb AS doc WHERE false)
  SELECT jsonb_build_object('vehicle_id',p_vehicle_id,
    'sections',jsonb_build_array(jsonb_build_object('kind','masthead',
      'priceLabel',CASE WHEN p.price_kind='ask' THEN 'Asking · currency unrecorded' END,
      'price',CASE WHEN p.price_kind='ask' THEN jsonb_build_object('value',p.price_amount,
         'observed_at',p.price_as_of,'unit','','trust',0.5,'source',jsonb_build_object(
            'url',p.source_url,'method','ask','label','CRAIGSLIST','kind','listing')) END,
      'listing',fixture()->'listing',
      'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled)))))
  INTO relist_doc FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p;
$o$;
  is_now text := $n$AS (SELECT '{}'::jsonb AS doc WHERE false),
prior_price AS (
  SELECT p.price_kind, p.price_amount, p.price_as_of, p.price_live, p.platform, p.source_url,
         lower(regexp_replace(coalesce(p.platform, ''), '[_\-\s]+', '', 'g')) IN
           ('craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite') AS classified
  FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p
  WHERE p.price_kind IN ('sold', 'bid', 'ask') AND p.price_amount > 0
  LIMIT 1
),
price AS (
  SELECT * FROM prior_price
),
price_unit AS MATERIALIZED (
  SELECT p.*,
    CASE WHEN p.price_kind = 'bid' AND p.price_live IS TRUE THEN (
      SELECT NULL::text
    ) WHEN p.classified THEN NULL ELSE 'USD' END AS price_unit
  FROM price p
),
price_claim AS (
  SELECT jsonb_build_object(
           'value', p.price_amount,
           'unit', coalesce(p.price_unit, ''),
           'source', jsonb_build_object('kind', 'listing', 'url', p.source_url,
                       'label', upper(regexp_replace(p.platform, '[-_]', ' ', 'g')), 'method', p.price_kind),
           'observed_at', p.price_as_of, 'trust', 0.5) AS claim,
         'Asking' || CASE WHEN p.price_unit IS NULL THEN ' · currency unrecorded' ELSE '' END AS label
  FROM price_unit p
)
  SELECT jsonb_build_object('vehicle_id',p_vehicle_id,
    'sections',jsonb_build_array(jsonb_build_object('kind','masthead',
      'priceLabel',(SELECT label FROM price_claim),'price',(SELECT claim FROM price_claim),
      'listing',fixture()->'listing',
      'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled)))))
  INTO relist_doc;
$n$;
BEGIN
  ASSERT cardinality(string_to_array(body, was)) = 2, 'the stand-in of test_classified_retained_asks.sql changed';
  EXECUTE replace(body, was, is_now);
END
$head$;

-- One ad at each point of its life: a Craigslist page as it is filed, visited again before and after the board has caught up, taken
-- down, and taken down after a lower price was saved; a search card and a Marketplace ad at the first price and at a lower one.
CREATE FUNCTION ad_case(which text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
  link text := 'https://www.craigslist.org/view/d/seller-post/Test1234';
  captured text := '2026-02-01T10:00:00.153Z';
  landed text := '2026-02-01T10:00:02.455017Z';
  visited text := '2026-02-02T10:54:02.455Z';
  saved text := '2026-02-12T10:00:00.500+00:00';
  taken_down text := '2026-02-15T10:00:00Z';
  ids jsonb := jsonb_build_object('car',md5('car')::uuid,'ad',md5('ad')::uuid,'first',md5('prior')::uuid,'page',md5('initial')::uuid);
  doc jsonb;
BEGIN
  CASE which
    WHEN 'card' THEN RETURN equal_card(true);
    WHEN 'card again' THEN RETURN equal_card(false);
    WHEN 'card lower' THEN RETURN card_fixture(false);
    WHEN 'marketplace' THEN RETURN opening_fixture(true);
    WHEN 'marketplace lower' THEN RETURN card_fixture(true);
    ELSE NULL;
  END CASE;
  doc := jsonb_build_object(
    'vehicle',jsonb_build_object('id',ids->'car','is_public',true,'is_for_sale',true,'sale_status','available','canonical_platform','craigslist',
      'listing_url',replace(link,'www.',''),'asking_price',6500,'listing_updated_at','2026-01-30T10:00:00Z'),
    'events',jsonb_build_array(jsonb_build_object('id',ids->'ad','vehicle_id',ids->'car','source_url',link,'source_platform','craigslist',
      'source_listing_id','8012345678','event_type','listing','event_status','active','current_price',6500,'created_at',landed,
      'metadata',jsonb_build_object('source','ingest','snapshot_id',ids->'page','observation_id',ids->'first','source_observed_at',captured))),
    'observations',jsonb_build_array(jsonb_build_object('id',ids->'first','vehicle_id',ids->'car','source_id',md5('publisher')::uuid,
      'kind','listing','subject_type','vehicle','source_url',link,'source_identifier','8012345678','observed_at',captured,
      'ingested_at','2026-02-01T10:00:01.779Z','extraction_method','html_parse','is_superseded',false,
      'structured_data',jsonb_build_object('listing_asking_price',6500),
      'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678','asking_price',6500,
        'source_capture',jsonb_build_object('observed_at',captured,'snapshot_id',ids->'page'))))),
    'board',jsonb_build_object('event_id',ids->'ad','vehicle_id',ids->'car','current_price',6500,'source_platform','craigslist',
      'observation_id',ids->'first','witnessed_at',landed,'seen_at',landed,'live_until',now()+interval '1 day'));
  IF which = 'page' THEN RETURN doc; END IF;
  IF which IN ('page again', 'page checked') THEN
    doc := jsonb_set(doc,'{events,0,metadata}',(doc#>'{events,0,metadata}')||jsonb_build_object('source_observed_at',visited,'last_checked_at',visited));
    RETURN jsonb_set(doc,'{board}',(doc->'board')||CASE which WHEN 'page checked' THEN jsonb_build_object('witnessed_at',visited,'folded_at',now())
      ELSE '{"witnessed_at":"2026-02-01T11:00:00Z","folded_at":"2026-02-01T11:08:00Z"}'::jsonb END);
  END IF;
  ASSERT which IN ('page gone', 'page gone lower'), which;
  doc := jsonb_set(doc - 'board','{events,0}',(doc#>'{events,0}')||jsonb_build_object('event_status','ended','ended_at',taken_down,
    'metadata',(doc#>'{events,0,metadata}')||jsonb_build_object('source_observed_at',taken_down,'last_checked_at',taken_down,
      'removal',jsonb_build_object('http_status',410,'basis','revisit','snapshot_id',md5('gone')::uuid,'observed_at',taken_down))));
  IF which = 'page gone' THEN RETURN doc; END IF;
  RETURN jsonb_set(doc,'{observations,1}',(doc#>'{observations,0}')||jsonb_build_object('id',md5('later')::uuid,'observed_at',saved,'ingested_at',now(),
    'structured_data',jsonb_build_object('listing_asking_price',5500),'source_snapshot_id',md5('snapshot')::uuid,'citation_excerpt','$5,500',
    'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678','asking_price',5500,'basis','retained_craigslist_ask_v1',
      'source_capture',jsonb_build_object('observed_at',saved,'snapshot_id',md5('snapshot')::uuid,'html_sha256',repeat('3',64))))));
END $$;

-- What the two readers answer for a car, as whoever asks.
CREATE FUNCTION reading(doc jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE car uuid := (doc#>>'{vehicle,id}')::uuid;
BEGIN
  PERFORM fixture_apply(doc);
  RETURN jsonb_build_object('fact',(SELECT to_jsonb(f) FROM vehicle_price_facts(ARRAY[car]) f),'head',vehicle_profile_read(car)#>'{sections,0}');
END $$;
-- The same answer without the unit, the label that speaks of it and the record that stated it.
CREATE FUNCTION unitless(answer jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN answer#>'{head,header_form,reports}' IS NULL THEN bare ELSE jsonb_set(bare,'{head,header_form,reports}',
    (SELECT jsonb_agg(r - ARRAY['unit','unit_event_id'] ORDER BY n) FROM jsonb_array_elements(answer#>'{head,header_form,reports}') WITH ORDINALITY x(r,n))) END
  FROM (SELECT answer #- '{head,priceLabel}' #- '{head,price,unit}' AS bare) b $$;
CREATE FUNCTION stating(doc jsonb, money text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_set(doc,'{events,0,currency_code}',to_jsonb(money)) $$;

CREATE TEMP TABLE as_it_was AS SELECT oid, pg_get_functiondef(oid) def, to_jsonb(p)-'prosrc' settings FROM pg_proc p
 WHERE oid IN ('vehicle_profile_read(uuid)'::regprocedure,'vehicle_price_facts(uuid[])'::regprocedure);
CREATE TEMP TABLE recorded_sales AS SELECT * FROM fixture_read;
CREATE TEMP TABLE read_before(which text PRIMARY KEY, silent jsonb, stated jsonb);
GRANT SELECT, INSERT ON read_before TO anon;

SET ROLE anon;
DO $before$
DECLARE which text;
BEGIN
  FOREACH which IN ARRAY ARRAY['page','page again','page checked','page gone','page gone lower','card','card again','card lower','marketplace','marketplace lower'] LOOP
    INSERT INTO read_before VALUES (which, reading(ad_case(which)), reading(stating(ad_case(which),'USD')));
  END LOOP;
  INSERT INTO read_before VALUES ('ebay', reading(opening_fixture(false)), NULL);
  ASSERT NOT EXISTS (SELECT FROM read_before b WHERE b.which<>'ebay' AND b.stated#>>'{head,price,unit}' <> ''), 'before, no ad has a currency';
  ASSERT NOT EXISTS (SELECT FROM read_before b WHERE b.which<>'ebay' AND unitless(b.stated) = unitless(b.silent)),
    'before, an ad that states its currency also loses its date, its link or its newer price';
END $before$;
RESET ROLE;

\ir ../migrations/20261231235940_an_ad_states_its_currency.sql
\ir ../migrations/20261231235940_an_ad_states_its_currency.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM as_it_was w JOIN pg_proc p USING(oid)
          WHERE to_jsonb(p)-'prosrc'=w.settings AND pg_get_functiondef(w.oid)<>w.def), 'only the two bodies change';
  ASSERT NOT EXISTS ((TABLE recorded_sales EXCEPT ALL TABLE fixture_read) UNION ALL (TABLE fixture_read EXCEPT ALL TABLE recorded_sales)), 'recorded sales';
END $$;

SET ROLE anon;
DO $after$
DECLARE
  b record;
  money text;
  doc jsonb;
  told jsonb;
  patch jsonb;
  ad_id text := md5('ad')::uuid::text;
  receipt jsonb;
  tried int := 0;
BEGIN
  FOR b IN SELECT * FROM read_before LOOP
    doc := CASE b.which WHEN 'ebay' THEN opening_fixture(false) ELSE ad_case(b.which) END;
    ASSERT reading(doc) = b.silent, 'reads as before: '||b.which;
    CONTINUE WHEN b.which IN ('ebay', 'page gone lower');
    ASSERT b.silent#>>'{head,price,unit}'='' AND b.silent#>>'{head,priceLabel}' LIKE '% · currency unrecorded', b.which;
    FOREACH money IN ARRAY ARRAY['USD','CAD'] LOOP
      -- The writers' own copy in metadata is no reason to pass the ad over either.
      FOREACH patch IN ARRAY ARRAY[stating(doc,money), jsonb_set(stating(doc,money),'{events,0,metadata,currency}',to_jsonb(money))] LOOP
        told := reading(patch);
        ASSERT unitless(told) = unitless(b.silent), format('%s in %s: something besides the unit changed', b.which, money);
        ASSERT told#>>'{head,price,unit}'=money
          AND told#>>'{head,priceLabel}'=replace(b.silent#>>'{head,priceLabel}',' · currency unrecorded',''), format('%s in %s', b.which, money);
        ASSERT b.which NOT LIKE 'page%' OR told#>'{head,header_form,reports,0}' @> jsonb_build_object('unit',money,'unit_event_id',ad_id),
          'the dated quote names the record that states its currency';
        tried := tried + 1;
      END LOOP;
    END LOOP;
  END LOOP;
  ASSERT tried = 36, tried::text;
  ASSERT (SELECT silent#>>'{head,price,unit}'='USD' FROM read_before r WHERE r.which='ebay'), 'eBay keeps its own rule';

  -- The ad was taken down after a lower price was saved. Its record speaks of the first price only.
  doc := ad_case('page gone lower');
  told := reading(stating(doc,'USD'));
  ASSERT unitless(told) = unitless(reading(doc)) AND told#>>'{head,price,value}'='5500' AND told#>>'{head,price,unit}'=''
    AND told#>>'{head,priceLabel}'='Last ask · currency unrecorded' AND NOT (told#>'{head,header_form,reports,0}' ? 'unit')
    AND told#>'{head,header_form,reports,1}' @> jsonb_build_object('amount',6500,'unit','USD','unit_event_id',ad_id), 'never borrow a unit across dates';

  -- A separate currency receipt of the same page counts as before. Where it and the record disagree, there is no currency.
  doc := ad_case('page');
  receipt := (doc#>'{observations,0}')||jsonb_build_object('id',md5('unit')::uuid,'extraction_method','craigslist_offer_currency_v1',
    'source_snapshot_id',md5('initial')::uuid,'citation_excerpt','"priceCurrency":"USD"','ingested_at',now(),
    'structured_data','{"price_currency":"USD","source_claims_only":true}'::jsonb,'extraction_metadata',jsonb_build_object('raw',jsonb_build_object(
      'post_id','8012345678','field','Product.offers.priceCurrency','price_observation_id',md5('prior')::uuid,'price',6500,'source_capture',
      jsonb_build_object('observed_at','2026-02-01T10:00:00.153000Z','snapshot_id',md5('initial')::uuid,'html_sha256',repeat('1',64)))));
  doc := jsonb_set(doc,'{observations,1}',receipt);
  FOREACH patch IN ARRAY ARRAY[doc, stating(doc,'USD')] LOOP
    told := reading(patch);
    ASSERT told#>>'{head,price,unit}'='USD' AND told#>>'{head,priceLabel}'='Asking'
      AND told#>>'{head,header_form,reports,0,unit_observation_id}'=receipt->>'id'
      AND NOT (told#>'{head,header_form,reports,0}' ? 'unit_event_id'), 'the receipt is named where there is one';
  END LOOP;
  told := reading(stating(doc,'CAD'));
  ASSERT told#>>'{head,price,unit}'='' AND told#>>'{head,priceLabel}'='Asking · currency unrecorded' AND told#>>'{head,price,value}'='6500'
    AND told#>>'{head,header_form,status}'='seen' AND NOT (told#>'{head,header_form,reports,0}' ?| ARRAY['unit','unit_observation_id','unit_event_id']),
    'two records that disagree give no currency';

  -- The headline alone. Without its first receipt the ad has no dated form, and the car's own price is shown.
  doc := stating(ad_case('page') - 'observations', 'USD');
  told := reading(doc);
  ASSERT told#>>'{head,price,value}'='6500' AND told#>>'{head,price,unit}'='USD' AND told#>>'{head,priceLabel}'='Asking'
    AND told#>'{head,header_form}'='null'::jsonb, 'the ad at exactly this amount';
  FOREACH patch IN ARRAY ARRAY[
    stating(doc,'usd'), jsonb_set(doc,'{events,0,current_price}','6400'), jsonb_set(doc,'{events,0,event_type}','"auction"'),
    jsonb_set(doc,'{events,0,source_platform}','"facebook_marketplace"'), jsonb_set(doc,'{events,0,source_platform}','null'),
    jsonb_set(doc,'{events,0,vehicle_id}',to_jsonb(md5('another car')::uuid)), jsonb_set(doc,'{events,0,identity_check}','"mismatch"'),
    jsonb_set(doc,'{events,0,duplicate_of_event_id}',to_jsonb(md5('first copy')::uuid)), jsonb_set(doc,'{events,0,source_suspect}','["vehicle_id"]'),
    jsonb_set(doc,'{events,0,price_basis_conflict}','true'),
    -- A newer ad at the same price states none.
    jsonb_set(doc,'{events,1}',(doc#>'{events,0}'||jsonb_build_object('id',md5('newer ad')::uuid,'created_at','2026-02-20T00:00:00Z')) - 'currency_code')
  ] LOOP
    told := reading(patch);
    ASSERT told#>>'{head,price,value}'='6500' AND told#>>'{head,price,unit}'='' AND told#>>'{head,priceLabel}'='Asking · currency unrecorded',
      'a unit from another record: '||(patch->'events')::text;
  END LOOP;
  FOREACH patch IN ARRAY ARRAY[
    jsonb_set(doc,'{events,1}',(doc#>'{events,0}'||jsonb_build_object('id',md5('older ad')::uuid,'created_at','2026-01-20T00:00:00Z')) - 'currency_code'),
    jsonb_set(doc,'{events,1}',(doc#>'{events,0}'||jsonb_build_object('id',md5('dearer ad')::uuid,'created_at','2026-02-20T00:00:00Z','current_price',7000)) - 'currency_code')
  ] LOOP
    ASSERT reading(patch)#>>'{head,price,unit}'='USD', 'the newest ad at this amount decides';
  END LOOP;
END $after$;
RESET ROLE;

-- A repeat visit that finds another price files it with the page it was read from (poll-listing-feeds/removal.ts): the same ad, a
-- second report, and one clock on the report, the ad and the visit. The live board follows a few minutes later.
CREATE FUNCTION visited(doc jsonb, amount int, clock text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_set(jsonb_set(jsonb_set(doc,'{vehicle,asking_price}',to_jsonb(amount)),
    '{events,0}',(doc#>'{events,0}')||jsonb_build_object('current_price',amount,'currency_code','USD','metadata',(doc#>'{events,0,metadata}')||
      jsonb_build_object('snapshot_id',page,'observation_id',report,'source_observed_at',clock,'last_checked_at',clock))),
    '{observations}',(doc->'observations')||jsonb_build_array((doc#>'{observations,0}')||jsonb_build_object('id',report,'observed_at',clock,
      'ingested_at',clock::timestamptz+interval '2 seconds','structured_data',jsonb_build_object('listing_asking_price',amount),
      'extraction_metadata',jsonb_build_object('raw',jsonb_build_object('post_id','8012345678','asking_price',amount,'asking_currency','USD',
        'source_capture',jsonb_build_object('observed_at',clock,'snapshot_id',page))))))
  FROM (SELECT md5('page '||clock)::uuid AS page, md5('report '||clock)::uuid AS report) x $$;
CREATE FUNCTION board_caught_up(doc jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_set(doc,'{board}',(doc->'board')||jsonb_build_object('current_price',doc#>'{events,0,current_price}',
    'observation_id',doc#>'{events,0,metadata,observation_id}','witnessed_at',doc#>'{events,0,metadata,source_observed_at}','folded_at',now())) $$;

SET ROLE anon;
DO $visits$
DECLARE
  first_visit text := '2026-02-08T10:54:02.455Z';
  second_visit text := '2026-02-14T09:12:40.007Z';
  lower jsonb := visited(ad_case('page'),5500,first_visit);
  back jsonb := visited(board_caught_up(visited(ad_case('page'),5500,first_visit)),6500,second_visit);
  told jsonb;
BEGIN
  told := reading(lower);
  ASSERT told#>'{head,price}' @> '{"value":5500,"unit":"USD"}' AND told#>>'{head,priceLabel}'='Asking' AND told#>'{head,header_form}'='null'::jsonb,
    'the new price shows at once, without a day until the board has it: '||(told->'head')::text;

  told := reading(board_caught_up(lower));
  ASSERT told#>'{head,price}' @> '{"value":5500,"unit":"USD"}' AND told#>>'{head,priceLabel}'='Asking'
    AND (told#>>'{head,price,observed_at}')::timestamptz=first_visit::timestamptz AND told#>>'{head,header_form,status}'='seen'
    AND (told#>>'{head,header_form,checked_at}')::timestamptz=first_visit::timestamptz
    AND told#>>'{head,price,source,id}'=md5('report '||first_visit)::uuid::text, 'the new price with the day of the visit: '||(told->'head')::text;
  ASSERT jsonb_array_length(told#>'{head,header_form,reports}')=2
    AND told#>'{head,header_form,reports,0}' @> jsonb_build_object('amount',5500,'unit','USD','unit_event_id',md5('ad')::uuid)
    AND told#>'{head,header_form,reports,1}' @> '{"amount":6500}' AND NOT (told#>'{head,header_form,reports,1}' ? 'unit'),
    'the earlier price keeps its own day, and no currency it never stated: '||(told#>'{head,header_form,reports}')::text;

  -- The seller goes back to the first amount. That is a new report, not the old one.
  told := reading(board_caught_up(back));
  ASSERT told#>'{head,price}' @> '{"value":6500,"unit":"USD"}' AND (told#>>'{head,price,observed_at}')::timestamptz=second_visit::timestamptz
    AND told#>>'{head,header_form,status}'='seen'
    AND (SELECT array_agg((r->>'amount')::int ORDER BY n)=ARRAY[6500,5500,6500] AND array_agg(r ? 'unit' ORDER BY n)=ARRAY[true,false,false]
         FROM jsonb_array_elements(told#>'{head,header_form,reports}') WITH ORDINALITY x(r,n)), 'a price that returns: '||(told->'head')::text;
END $visits$;
RESET ROLE;

\ir ../rollbacks/20261231235940_an_ad_states_its_currency_down.sql
\ir ../rollbacks/20261231235940_an_ad_states_its_currency_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*)=2 FROM as_it_was w JOIN pg_proc p USING(oid)
          WHERE to_jsonb(p)-'prosrc'=w.settings AND pg_get_functiondef(w.oid)=w.def), 'the undo restores both bodies';
END $$;
SELECT 'an ad states its currency: 9 ads in 2 currencies, 2 currency records, 11 records that do not speak for the price, 2 repriced visits' AS result;
