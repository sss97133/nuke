-- Disposable PG17 only. Exercise the full public board including the two cover rules.
\set ON_ERROR_STOP on
\ir test_classified_ebay_observed_cover.sql
\ir ../migrations/20261227225839_classified_ebay_observed_cover.sql

ALTER TABLE public.fixture_ads ADD created_at timestamptz, ADD extracted_at timestamptz;
CREATE OR REPLACE VIEW public.vehicle_events AS SELECT * FROM public.fixture_ads;
\set offer 'https://www.facebook.com/marketplace/item/97133/'
SELECT date_trunc('milliseconds',now()) AS revisit,
       date_trunc('milliseconds',now())-interval '2 seconds' AS original,
       date_trunc('milliseconds',now())-interval '4 seconds' AS posted \gset
UPDATE public.vehicles SET listing_url='https://facebook.com/marketplace/item/97133' WHERE id=:'car';
UPDATE public.fixture_ads SET source_platform='facebook_marketplace',source_listing_id='97133',source_url=:'offer',
  extraction_method='ingest:classified',created_at=:'original',extracted_at=:'original',
  event_status='active',ended_at=NULL,
  metadata=jsonb_build_object('source','marketplace_listings','marketplace_listing_id',:'snap',
    'source_observed_at_is_posted_at',false,
    'source_observed_at',to_char(:'revisit'::timestamptz AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'source_sighted_at',to_char(:'revisit'::timestamptz AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'listing_posted_at',:'posted'::timestamptz)
WHERE vehicle_id=:'car';
UPDATE public.classified_asks_live SET seen_at=:'revisit',witnessed_at=:'revisit',listed_at=:'posted',
  source_platform='facebook_marketplace',
  card=card||jsonb_build_object('source','facebook_marketplace','url',:'offer','price_kind',NULL,
    'first_seen_at',:'revisit'::timestamptz,'witnessed_at',:'revisit'::timestamptz,
    'listed_at',:'posted'::timestamptz,'posted_at',:'posted'::timestamptz)
WHERE vehicle_id=:'car';
SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows' AS before_page \gset
SELECT pg_temp.ok('fixture opens on a revisit', pg_temp.first_ask()->>'url'=:'offer'
  AND pg_temp.first_ask()->'first_seen_at'=to_jsonb(:'revisit'::timestamptz));
RESET ROLE;
\ir ../migrations/20261228155842_classified_marketplace_first_seen.sql
\ir ../migrations/20261228155842_classified_marketplace_first_seen.sql
SELECT pg_temp.ok('same stable reader and grants',
  oid=:identity AND proacl::text=:'permissions' AND NOT prosecdef AND provolatile='s')
FROM pg_proc WHERE proname='classified_ask_finds';
SET ROLE anon;
SELECT pg_temp.ok('only the first sighting changes, including across page order',
  public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows'=
  jsonb_set(:'before_page'::jsonb,'{0,first_seen_at}',to_jsonb(:'original'::timestamptz)));
SELECT pg_temp.ok('scoped and main boards agree',
  public.classified_ask_board_scoped('Brand',p_hours=>24)->'rows'->0=pg_temp.first_ask());
RESET ROLE;
-- The parent contract only models anon. Exercise a second caller using its public-read fixtures.
BEGIN;
GRANT SELECT ON public.classified_ask_board_population, public.classified_asks_live, public.platform_config,
  public.vehicle_card_claims, public.fixture_observations, public.mv_family_year_prices,
  public.listing_exit_models, public.classified_ask_sources TO authenticated;
ALTER POLICY ask_read ON public.classified_asks_live TO anon,authenticated;
ALTER POLICY visible_only ON public.fixture_observations TO anon,authenticated;
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok('signed-in viewer keeps seller post and latest check',
  a->'first_seen_at'=to_jsonb(:'original'::timestamptz) AND a->'witnessed_at'=to_jsonb(:'revisit'::timestamptz)
  AND a->'posted_at'=to_jsonb(:'posted'::timestamptz)) FROM (SELECT pg_temp.first_ask() a) r;
ROLLBACK;

-- One broken link at a time. No inference from a backfill, another listing or an unrelated clock.
SELECT format($check$
  BEGIN;
  UPDATE public.%I SET %s WHERE %s;
  SET LOCAL ROLE anon;
  SELECT pg_temp.ok(%L, ask->>'vehicle_id'=%L AND ask->'first_seen_at' IS NOT DISTINCT FROM
    (SELECT card->'first_seen_at' FROM public.classified_asks_live WHERE vehicle_id=md5('1')::uuid))
    FROM (SELECT pg_temp.first_ask() AS ask) q;
  ROLLBACK;
$check$, relation, change, row_filter, relation||' '||change, :'car')
FROM (VALUES
 ('fixture_ads','vehicle_id=md5(''1'')::uuid',ARRAY[
    'extraction_method=''land_marketplace_listing_event''','event_status=''ended''','ended_at=now()',
    'extracted_at=NULL','created_at=now()','extracted_at=now()-interval ''1 hour'',created_at=now()-interval ''1 hour''',
    'event_type=''auction''','source_listing_id=''44444''','source_platform=''craigslist''','current_price=100',
    'metadata=metadata-''source_sighted_at''','metadata=metadata-''marketplace_listing_id''',
    'metadata=metadata-''source''','metadata=metadata-''source_observed_at''',
    'metadata=metadata||''{"source_observed_at_is_posted_at":true}''',
    'metadata=metadata||''{"listing_posted_at":"bogus"}''']),
 ('vehicles','id=md5(''1'')::uuid',ARRAY[
    'listing_url=NULL','listing_url=''https://facebook.com/marketplace/item/197133''',
    'merged_into_vehicle_id=md5(''2'')::uuid','deleted_at=now()','is_public=false','listing_kind=''non_vehicle_item''']),
 ('classified_asks_live','vehicle_id=md5(''1'')::uuid',ARRAY[
    'card=card-''event_id''','card=card-''url''','card=card-''source''','card=card-''asking_price''',
    'card=card-''witnessed_at''','card=card-''listed_at''','card=card-''first_seen_at''',
    'card=card||''{"first_seen_at":"bad","witnessed_at":"bad"}''',
    'card=card||''{"posted_at":"bad","listed_at":"bad"}'''])
) cases(relation,row_filter,changes) CROSS JOIN unnest(changes) AS change \gexec

\ir ../rollbacks/20261228155842_classified_marketplace_first_seen_down.sql
\ir ../rollbacks/20261228155842_classified_marketplace_first_seen_down.sql
SET ROLE anon;
SELECT pg_temp.ok('exact rollback, original stored clocks unchanged',
  pg_temp.finds_md5()='704c2ceb614bbec0e31b43c13edf9390' AND
  public.classified_ask_board(p_hours=>24,p_limit=>5)->'rows'=:'before_page'::jsonb);
RESET ROLE;
