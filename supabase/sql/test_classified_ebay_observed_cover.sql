-- Only in the disposable PG17 harness. Reuse the complete upstream reader and its synthetic fixtures.
\set ON_ERROR_STOP on
\ir test_classified_verified_marketplace_portrait.sql
\ir ../migrations/20261227212339_classified_verified_marketplace_portrait.sql

ALTER TABLE public.vehicles ADD vin text, ADD year int, ADD make text;
ALTER TABLE public.fixture_ads ADD extraction_method text, ADD metadata jsonb;
CREATE OR REPLACE VIEW public.vehicle_events AS SELECT * FROM public.fixture_ads;
ALTER TABLE public.vehicle_observations RENAME TO fixture_observations;
ALTER TABLE public.fixture_observations ADD extraction_method text, ADD extraction_metadata jsonb;
CREATE VIEW public.vehicle_observations WITH (security_invoker=true) AS SELECT * FROM public.fixture_observations;
GRANT SELECT ON public.vehicle_observations TO anon, authenticated;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public)
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT NOT public.vehicle_image_privacy_withheld(($1).id) AND ($1).is_duplicate IS NOT TRUE
    AND ($1).is_superseded IS NOT TRUE AND coalesce(($1).vision_gate_status,'') IN ('','pending','approved')
    AND coalesce(($1).image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
$$;

\set item 'https://www.ebay.com/itm/123456789012'
\set original 'https://www.ebay.com/itm/111111111111'
\set first 'https://i.ebayimg.com/images/g/test-A_1~/s-l1600.jpg'
\set other 'https://i.ebayimg.com/images/g/second/s-l1600.jpg'
SELECT md5('capture')::uuid AS snap,md5('first')::uuid AS pic,md5('1')::uuid AS car \gset
UPDATE public.vehicles SET vin='A9TEST1980',year=1980,make='Brand',listing_url=:'original',primary_image_url=:'other'
WHERE id=:'car';
UPDATE public.classified_asks_live SET source_platform='ebay_motors',
  card=(card-'vehicle_photo')||jsonb_build_object('source','ebay_motors','url',:'item','observation_id',observation_id,
    'make','Brand','price_kind','buy_it_now','image',NULL)
WHERE vehicle_id=:'car';
UPDATE public.fixture_ads SET source_platform='ebay_motors',source_listing_id='123456789012',source_url=:'item',
  extraction_method='extract-ebay-motors:browse-sweep',
  metadata=jsonb_build_object('source','ebay-browse-api','observation_id',:'car','snapshot_id',:'snap',
    'item_id','v1|123456789012|0','price_kind','buy_it_now','image_count',2)
WHERE vehicle_id=:'car';
UPDATE public.fixture_observations SET kind='listing',source_url=:'item',extraction_method='ebay_browse_api_v1',
  structured_data=structured_data||'{"year":1980,"make":"Brand","vin":"a9test1980"}',
  extraction_metadata=jsonb_build_object('raw',jsonb_build_object('snapshot_id',:'snap','item_id','v1|123456789012|0',
    'price',jsonb_build_object('kind','buy_it_now','amount',6500,'currency','USD'),
    'buying_options',jsonb_build_array('FIXED_PRICE','BEST_OFFER'),'image_urls',jsonb_build_array(:'first',:'other')))
WHERE id=:'car';
INSERT INTO public.fixture_photos(id,vehicle_id,image_url,source_url,is_primary,source,is_external)
VALUES (:'pic',:'car',:'first',:'original',false,'ebay_motors',true),
       (md5('later')::uuid,:'car',:'other',:'original',true,'ebay_motors',true);

SELECT oid AS identity, proacl::text AS permissions FROM pg_proc WHERE proname='classified_ask_finds' \gset
SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows' AS was \gset
RESET ROLE;
\ir ../migrations/20261227225839_classified_ebay_observed_cover.sql
\ir ../migrations/20261227225839_classified_ebay_observed_cover.sql
SELECT pg_temp.ok('changed the shared stable invoker in place',
  oid=:identity AND proacl::text=:'permissions' AND NOT prosecdef AND provolatile='s')
FROM pg_proc WHERE proname='classified_ask_finds';
SET ROLE anon;
SELECT pg_temp.ok('only the first observed photo becomes the ad cover, without changing order or any other field',
  page=jsonb_set(:'was'::jsonb,'{0,image}',to_jsonb(:'first'::text)) AND page->0->>'url'=:'item')
FROM (SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows' AS page) q;
SELECT pg_temp.ok('the scoped reader agrees',
  public.classified_ask_board_scoped('Brand',p_hours=>24)->'rows'->0->>'image'=:'first');
SET fixture.withheld=:'pic';
SELECT pg_temp.ok('privacy withdrawal leaves the later dealer frame out',pg_temp.first_ask()=:'was'::jsonb->0);
RESET fixture.withheld;
SET fixture.hidden='yes';
SELECT pg_temp.ok('the image must be readable by the caller',pg_temp.first_ask()=:'was'::jsonb->0);
RESET fixture.hidden;
RESET ROLE;

BEGIN;
-- Acquire the policy locks before GRANT updates pg_class. A concurrent analyze
-- can otherwise hold the table lock while waiting for the grant transaction.
ALTER POLICY ask_read ON public.classified_asks_live TO anon,authenticated;
ALTER POLICY visible_only ON public.fixture_observations TO anon,authenticated;
GRANT SELECT ON public.classified_ask_board_population, public.classified_asks_live, public.platform_config,
  public.vehicle_card_claims, public.fixture_observations, public.mv_family_year_prices,
  public.listing_exit_models, public.classified_ask_sources TO authenticated;
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok('signed in, same dated seller evidence',pg_temp.first_ask()->>'image'=:'first');
SET LOCAL fixture.withheld=:'pic';
SELECT pg_temp.ok('the gallery can withhold it for a signed-in caller',pg_temp.first_ask()->>'image' IS NULL);
ROLLBACK;

BEGIN;
UPDATE public.classified_asks_live SET card=card||jsonb_build_object('image',:'other') WHERE vehicle_id=:'car';
SELECT pg_temp.ok('an existing seller cover always wins',pg_temp.first_ask()->>'image'=:'other');
ROLLBACK;
BEGIN;
UPDATE public.fixture_photos SET image_url=:'first',source_url='https://www.ebay.com/itm/222222222222' WHERE is_primary;
SET LOCAL ROLE anon;
SELECT pg_temp.ok('two earlier appearances of one public URL give one observed cover',pg_temp.first_ask()->>'image'=:'first');
RESET ROLE;
UPDATE public.fixture_photos SET is_superseded=true WHERE is_primary;
SET LOCAL ROLE anon;
SET LOCAL fixture.withheld=:'pic';
SELECT pg_temp.ok('a superseded duplicate cannot reinstate a held URL',pg_temp.first_ask()->>'image' IS NULL);
ROLLBACK;
SELECT pg_temp.ok('the earlier appearance and cached card are unchanged',
  (SELECT bool_and(source_url=:'original') FROM public.fixture_photos) AND
  (SELECT card->>'image' IS NULL FROM public.classified_asks_live WHERE vehicle_id=:'car'));

-- Remove one fact per read. The reader keeps the keys on the card.
SELECT format($check$
  BEGIN;
  UPDATE public.%I SET %s WHERE %s;
  SET LOCAL ROLE anon;
  SELECT pg_temp.ok(%L, ask->>'url'=%L AND ask->>'vehicle_id' IS NOT DISTINCT FROM
                       (SELECT card->>'vehicle_id' FROM public.classified_asks_live WHERE vehicle_id=md5('1')::uuid)
                       AND ask->>'image' IS NULL AND NOT (ask ? 'vehicle_photo'))
  FROM (SELECT pg_temp.first_ask() AS ask) q;
  ROLLBACK;
$check$, relation, change, row_filter, relation||' '||change, :'item')
FROM (VALUES
 ('vehicles','id=md5(''1'')::uuid',ARRAY['is_public=false','deleted_at=now()','listing_kind=''non_vehicle_item''',
    'merged_into_vehicle_id=md5(''2'')::uuid','vin=NULL','vin=''other''','year=1979','make=''Other''']),
 ('fixture_ads','true',ARRAY['vehicle_id=md5(''2'')::uuid','event_type=''auction''','event_status=''removed''',
    'ended_at=now()','current_price=1','source_platform=''other''','source_url=source_url||''1''',
    'source_listing_id=''12''','extraction_method=NULL','metadata=metadata-''observation_id''',
    'metadata=metadata-''source''','metadata=metadata-''item_id''','metadata=metadata-''snapshot_id''',
    'metadata=metadata||jsonb_build_object(''price_snapshot_id'',md5(''new''))',
    'metadata=metadata||jsonb_build_object(''image_count'',1)']),
 ('fixture_observations','id=md5(''1'')::uuid',ARRAY['visible=false','is_superseded=true','kind=''sale''',
    'source_url=source_url||''1''','extraction_method=''ebay_browse_search_v1''','vehicle_id=md5(''2'')::uuid',
    'structured_data=structured_data-''vin''','structured_data=structured_data-''year''','structured_data=structured_data-''make''',
    'extraction_metadata=extraction_metadata#-''{raw,snapshot_id}''',
    'extraction_metadata=extraction_metadata#-''{raw,item_id}''',
    'extraction_metadata=extraction_metadata#-''{raw,image_urls,0}''',
    'extraction_metadata=jsonb_set(extraction_metadata,''{raw,image_urls}'',''{}'')',
    'extraction_metadata=jsonb_set(extraction_metadata,''{raw,price,amount}'',''4200'')',
    'extraction_metadata=jsonb_set(extraction_metadata,''{raw,price,currency}'',''"CAD"'')',
    'extraction_metadata=jsonb_set(extraction_metadata,''{raw,buying_options}'',''["FIXED_PRICE","AUCTION"]'')']),
 ('fixture_photos','id=md5(''first'')::uuid',ARRAY['vehicle_id=md5(''2'')::uuid','image_url=image_url||''?x''',
    'source=''other''','source_url=NULL','user_id=md5(''u'')::uuid','is_external=false','is_sensitive=true',
    'is_sensitive=NULL','is_document=true','doc_flag=true','is_duplicate=true','is_superseded=true','is_approved=false',
    'verification_status=''rejected''','approval_status=''rejected''','redaction_level=''full''',
    'vision_gate_status=''review_needed''','image_vehicle_match_status=''mismatch''']),
 ('classified_asks_live','vehicle_id=md5(''1'')::uuid',ARRAY[
    'card=card-''observation_id''','card=card-''event_id''','card=card-''vehicle_id''','card=card-''source''',
    'card=card-''price_kind''','card=card-''asking_price'''])
) cases(relation,row_filter,changes) CROSS JOIN unnest(changes) AS change \gexec
\ir ../rollbacks/20261227225839_classified_ebay_observed_cover_down.sql
\ir ../rollbacks/20261227225839_classified_ebay_observed_cover_down.sql
SELECT pg_temp.ok('restore exact prior reader and permissions',pg_temp.finds_md5()='47a6240cd8effbbc97d96139f8629bf6'
  AND oid=:identity AND proacl::text=:'permissions') FROM pg_proc WHERE proname='classified_ask_finds';
SET ROLE anon;
SELECT pg_temp.ok('rollback restores the original response',pg_temp.first_ask()=:'was'::jsonb->0);
RESET ROLE;
