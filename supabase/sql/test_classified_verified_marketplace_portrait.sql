-- Fresh PG17 only. Replay the shared reader and call it through both public board entry points.
\set ON_ERROR_STOP on
\ir test_classified_ask_finds_scope_estimate.sql

-- The upstream fixture has just vehicles.id. Model the public projection, including the
-- viewer-dependent privacy check, without making any other image attributes available.
ALTER TABLE public.vehicles ADD COLUMN is_public boolean, ADD COLUMN listing_url text,
  ADD COLUMN primary_image_url text, ADD COLUMN listing_kind text,
  ADD COLUMN deleted_at timestamptz, ADD COLUMN merged_into_vehicle_id uuid;
CREATE TABLE public.fixture_ads (
  id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), source_platform text, source_url text, source_listing_id text,
  event_type text, event_status text, ended_at timestamptz, current_price numeric);
CREATE TABLE public.fixture_photos (
  id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), image_url text, source_url text, storage_path text,
  is_primary boolean DEFAULT true, source text DEFAULT 'facebook_marketplace', user_id uuid,
  is_external boolean DEFAULT false, is_document boolean, doc_flag boolean, is_duplicate boolean,
  is_superseded boolean, is_sensitive boolean DEFAULT false, is_approved boolean DEFAULT true,
  verification_status text DEFAULT 'approved', approval_status text DEFAULT 'pending',
  redaction_level text DEFAULT 'none', vision_gate_status text DEFAULT 'pending', image_vehicle_match_status text);
CREATE FUNCTION public.vehicle_image_privacy_withheld(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT $1::text IS NOT DISTINCT FROM current_setting('fixture.withheld',true)
$$;
ALTER TABLE public.fixture_photos ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_photo ON public.fixture_photos FOR SELECT TO anon, authenticated
  USING (current_setting('fixture.hidden',true) IS DISTINCT FROM 'yes');
CREATE VIEW public.vehicle_events AS SELECT * FROM public.fixture_ads;
CREATE VIEW public.vehicle_images_public WITH (security_invoker=true) AS SELECT * FROM public.fixture_photos;
GRANT SELECT ON public.vehicle_events, public.vehicle_images_public, public.fixture_photos, public.vehicles TO anon, authenticated;
\set object 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/'
\set listing 'https://www.facebook.com/marketplace/item/97133'
UPDATE public.classified_asks_live SET seen_at=now(), listed_at=now(), live_until=now()+interval '1 day',
  source_platform='facebook_marketplace', current_price=6500,
  card=card||jsonb_build_object('source','facebook_marketplace','url',:'listing','image',NULL,'asking_price',6500)
WHERE vehicle_id=md5('1')::uuid;
INSERT INTO public.fixture_ads
SELECT event_id,vehicle_id,source_platform,:'listing'||'/','97133','listing','active',NULL,current_price
FROM public.classified_asks_live WHERE vehicle_id=md5('1')::uuid;
INSERT INTO public.fixture_photos (id,vehicle_id,image_url,source_url,storage_path)
SELECT md5('portrait')::uuid,vehicle_id,:'object'||path,:'object'||path,path
FROM (SELECT vehicle_id,'vehicle-images/'||vehicle_id::text||'/facebook_marketplace/97133.jpg' AS path
      FROM public.fixture_ads) e;
UPDATE public.vehicles v SET is_public=true, listing_url=:'listing'||'/', primary_image_url=i.image_url
FROM public.fixture_photos i WHERE i.vehicle_id=v.id;
SELECT image_url AS expected FROM public.fixture_photos \gset
SELECT oid AS identity, proacl::text AS permissions FROM pg_proc WHERE proname='classified_ask_finds' \gset
CREATE FUNCTION pg_temp.first_ask() RETURNS jsonb STABLE LANGUAGE sql AS $$
  SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows'->0
$$;
SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows' AS was \gset
RESET ROLE;

\ir ../migrations/20261227212339_classified_verified_marketplace_portrait.sql
\ir ../migrations/20261227212339_classified_verified_marketplace_portrait.sql
SELECT pg_temp.ok('in place under the same caller privileges',
  oid=:identity AND proacl::text=:'permissions' AND NOT prosecdef AND provolatile='s')
FROM pg_proc WHERE proname='classified_ask_finds';
SET ROLE anon;
SELECT pg_temp.ok('one separate vehicle photo, all five rows and listing covers otherwise identical',
  page->0->>'vehicle_photo'=:'expected' AND page#-'{0,vehicle_photo}'=:'was'::jsonb)
FROM (SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows' AS page) r;
SELECT pg_temp.ok('the make-filtered board agrees',
  public.classified_ask_board_scoped('Brand',p_hours=>24)->'rows'->0->>'vehicle_photo'=:'expected');
SELECT md5('portrait')::uuid::text AS held \gset
SET fixture.withheld=:'held';
SELECT pg_temp.ok('a new privacy decision withdraws it on the next read',pg_temp.first_ask()=:'was'::jsonb->0);
RESET fixture.withheld;
SET fixture.hidden='yes';
SELECT pg_temp.ok('row security alone can withhold the photo',pg_temp.first_ask()=:'was'::jsonb->0);
RESET fixture.hidden;
RESET ROLE;
-- The parent contract only models anon. Exercise a second caller using its public-read fixtures.
BEGIN;
GRANT SELECT ON public.classified_ask_board_population, public.classified_asks_live, public.platform_config,
  public.vehicle_card_claims, public.vehicle_observations, public.mv_family_year_prices,
  public.listing_exit_models, public.classified_ask_sources TO authenticated;
ALTER POLICY ask_read ON public.classified_asks_live TO anon, authenticated;
SET LOCAL ROLE authenticated;
SELECT pg_temp.first_ask() AS signed_in \gset
SELECT pg_temp.ok('signed-in page reads the same public photo',:'signed_in'::jsonb->>'vehicle_photo'=:'expected');
SET LOCAL fixture.withheld=:'held';
SELECT pg_temp.ok('a signed-in viewer can still have a hold',pg_temp.first_ask()=(:'signed_in'::jsonb - 'vehicle_photo'));
ROLLBACK;

-- One changed fact at a time. A held portrait cannot take the ad or its actions away.
SELECT format($check$
  BEGIN;
  UPDATE public.%I SET %s WHERE %s;
  SET LOCAL ROLE anon;
  SELECT pg_temp.ok(%L, ask->>'vehicle_id'=md5('1')::uuid::text AND NOT (ask ? 'vehicle_photo'))
  FROM (SELECT pg_temp.first_ask() AS ask) r;
  ROLLBACK;
$check$, relation, change, row_filter, relation||' '||change)
FROM (VALUES
 ('vehicles', 'id=md5(''1'')::uuid', ARRAY[
   'deleted_at=now()', 'is_public=false', 'merged_into_vehicle_id=md5(''2'')::uuid',
   'listing_kind=''non_vehicle_item''', 'listing_url=listing_url||''1''','primary_image_url=NULL']),
 ('fixture_ads','true', ARRAY[
   'vehicle_id=md5(''2'')::uuid', 'source_listing_id=''911''', 'source_url=source_url||''1''',
   'event_type=''auction''', 'source_platform=''craigslist''', 'event_status=''sold''',
   'ended_at=now()', 'current_price=1']),
 ('fixture_photos','true',ARRAY[
   'is_primary=false','source=''other''','source_url=NULL','storage_path=storage_path||''1''',
   'user_id=md5(''u'')::uuid','is_external=true','is_document=true','doc_flag=true',
   'is_duplicate=true','is_superseded=true','is_sensitive=true','is_sensitive=NULL','is_approved=false',
   'approval_status=''rejected''','redaction_level=''full''','verification_status=''rejected''',
   'vision_gate_status=''review_needed''','vision_gate_status=''rejected_personal''',
   'vision_gate_status=''rejected_misattributed''','image_vehicle_match_status=''mismatch''',
   'image_vehicle_match_status=''unrelated''']),
 ('classified_asks_live','vehicle_id=md5(''1'')::uuid',ARRAY[
   'card=card||jsonb_build_object(''image'',''https://example.org/ad.jpg'')',
   'card=card||jsonb_build_object(''event_id'',md5(''x'')::uuid)',
   'card=card||jsonb_build_object(''asking_price'',1)',
   'card=card||jsonb_build_object(''source'',''craigslist'')',
   'card=card||jsonb_build_object(''url'',''https://www.facebook.com/marketplace/item/97133?other'')'])
) cases(relation,row_filter,changes) CROSS JOIN unnest(changes) AS change \gexec

BEGIN;
UPDATE public.fixture_photos SET storage_path=replace(storage_path,'97133.jpg','911.jpg'),
  image_url=replace(image_url,'97133.jpg','911.jpg'),source_url=replace(source_url,'97133.jpg','911.jpg');
UPDATE public.vehicles v SET primary_image_url=i.image_url FROM public.fixture_photos i WHERE v.id=i.vehicle_id;
SELECT pg_temp.ok('a valid object for another ad on the same vehicle is held',pg_temp.first_ask()=:'was'::jsonb->0);
ROLLBACK;
INSERT INTO public.fixture_photos (id,vehicle_id,image_url,source_url,storage_path)
SELECT md5('second')::uuid,vehicle_id,image_url,source_url,storage_path FROM public.fixture_photos;
UPDATE public.classified_asks_live SET card=card||jsonb_build_object('vehicle_photo',:'expected')
WHERE vehicle_id=md5('1')::uuid;
SELECT pg_temp.ok('ambiguous matches cannot replay a stale photo', pg_temp.first_ask()=:'was'::jsonb->0);
DELETE FROM public.fixture_photos;
SELECT pg_temp.ok('no current image cannot replay a stale photo', pg_temp.first_ask()=:'was'::jsonb->0);
\ir ../rollbacks/20261227212339_classified_verified_marketplace_portrait_down.sql
\ir ../rollbacks/20261227212339_classified_verified_marketplace_portrait_down.sql
SELECT pg_temp.ok('exact rollback',pg_temp.finds_md5()='b50774f7063fe9b1e4cc58a1348afe8b'
  AND oid=:identity AND proacl::text=:'permissions') FROM pg_proc WHERE proname='classified_ask_finds';
