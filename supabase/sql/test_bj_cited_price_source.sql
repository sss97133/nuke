-- Reuse the deployed SQL reader and its synthetic dealer, ask and bid checks.
-- Exercise only throwaway JSON projections, including a public invoker.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
 END IF;
END $$;
SET TIME ZONE 'UTC';
\ir test_native_listing_profile_evidence.sql
CREATE ROLE anon;
ALTER VIEW public.vehicles RENAME TO fixture_car_shape;
ALTER VIEW public.vehicle_events RENAME TO fixture_event_shape;

CREATE TABLE fixture_lots AS
WITH examples AS (
  SELECT label, md5(label)::uuid AS car, md5(label||'lot')::uuid AS episode,
    'https://barrett-jackson.com/show-2024/docket/vehicle/example-truck-12345' AS lot,
    CASE label WHEN 'missing' THEN NULL WHEN 'stale' THEN 'conceptcarz://event/1/Other'
      ELSE 'https://barrett-jackson.com/show-2023/docket/vehicle/earlier-car-45678' END AS old
  FROM unnest(ARRAY['dated','price','missing','stale','prior','later','day','amount','price_field',
    'receipt','url','snapshot','event','lot','vehicle','superseded','amount_changed','flagged','venue',
    'identity','currency','foreign','converted','unpriced','active','bid','private','deleted',
    'empty','object','other_basis','same_amount_later','later_price','withdrawn','another_platform']) label
), docs AS (
  SELECT *, jsonb_build_object('field','sale_date','corrected','2024-10-12','source',
    jsonb_build_object('basis',CASE WHEN label='other_basis' THEN 'other' ELSE 'retained_bj_lot_run_day_v1' END,
      'type','listing_page_snapshot','snapshot_id',md5('page')::uuid,
      'html_sha256',repeat('a',CASE WHEN label='snapshot' THEN 12 ELSE 64 END),
      'event_id',CASE WHEN label='receipt' THEN 'bad id' ELSE episode::text END,
      'lot_number','310.1','ref',CASE WHEN label='url' THEN old ELSE lot END,
      'run_day',CASE WHEN label='day' THEN '2024-10-13' ELSE '2024-10-12' END,
      'reported_amount',CASE WHEN label='amount' THEN 15000 ELSE 18000 END,
      'currency','USD','amount_basis','house_published')) AS change
  FROM examples
)
SELECT *,jsonb_build_object('sale_provenance_corrections',CASE label
  WHEN 'prior' THEN jsonb_build_array('{"field":"sale_date"}'::jsonb,change)
  WHEN 'later' THEN jsonb_build_array(change,'{"field":"sale_date","corrected":"2025-01-03"}'::jsonb)
  WHEN 'later_price' THEN jsonb_build_array(change,'{"field":"sale_price","corrected":"18000"}'::jsonb)
  WHEN 'price' THEN jsonb_build_array(change,change||'{"field":"sale_price","corrected":"18000"}'::jsonb)
  WHEN 'price_field' THEN jsonb_build_array(change||'{"field":"sale_price","corrected":"15000"}'::jsonb)
  WHEN 'withdrawn' THEN jsonb_build_array(change,'{"field":"sale_date","corrected":null}'::jsonb)
  WHEN 'empty' THEN '[]'::jsonb WHEN 'object' THEN '{}'::jsonb ELSE jsonb_build_array(change) END) AS journal
FROM docs;

CREATE VIEW public.vehicles AS
SELECT v.*, l.journal AS provenance_metadata,
  CASE WHEN label='foreign' THEN 'CAD' END AS sale_price_currency
FROM fixture_lots l CROSS JOIN LATERAL jsonb_populate_record(NULL::public.fixture_car_shape,jsonb_build_object(
  'id',car,'is_public',label<>'private','is_for_sale',label='active',
  'sale_status',CASE WHEN label='bid' THEN 'bid_to' ELSE 'sold' END,
  'auction_outcome',CASE WHEN label='bid' THEN 'reserve_not_met' ELSE 'sold' END,
  'canonical_platform',CASE WHEN label='another_platform' THEN 'bat' ELSE 'barrett-jackson' END,
  'canonical_outcome','sold','listing_url',old,
  'sale_price',CASE WHEN label='unpriced' THEN NULL ELSE 18000 END,
  'winning_bid',18000,'high_bid',18000,'sale_date','2024-10-12',
  'sale_price_usd',CASE WHEN label='converted' THEN 18000 END,
  'deleted_at',CASE WHEN label='deleted' THEN '2026-01-01' END)) v
WHERE v.is_public;

CREATE VIEW public.vehicle_events AS
SELECT e.*, CASE WHEN label='lot' THEN '310' ELSE '310.1' END AS lot_number,
  e.sold_at AS created_at
FROM fixture_lots l CROSS JOIN LATERAL jsonb_populate_record(NULL::public.fixture_event_shape,jsonb_build_object(
  'id',episode,'vehicle_id',CASE WHEN label='vehicle' THEN md5('other')::uuid ELSE car END,
  'event_status',CASE WHEN label='event' THEN 'ended' ELSE 'sold' END,
  'source_platform',CASE WHEN label='venue' THEN 'other' ELSE 'barrettjackson' END,
  'source_url',lot,'sold_at','2024-10-10T00:00:00Z',
  'duplicate_of_event_id',CASE WHEN label='superseded' THEN md5('primary')::uuid END,
  'identity_check',CASE WHEN label='identity' THEN 'held' END,
  'source_suspect',CASE WHEN label='flagged' THEN ARRAY['vehicle_id'] END,
  'final_price',CASE WHEN label='amount_changed' THEN 12500 ELSE 18000 END,
  'currency_code',CASE WHEN label='currency' THEN 'EUR' ELSE 'USD' END)) e
UNION ALL
SELECT e.*,'311',e.sold_at FROM fixture_lots l CROSS JOIN LATERAL
  jsonb_populate_record(NULL::public.fixture_event_shape,jsonb_build_object(
    'id',md5('another')::uuid,'vehicle_id',car,'source_url',old,'source_platform','barrettjackson',
    'sold_at','2025-03-04T00:00:00Z','event_status','sold','final_price',18000)) e
WHERE label='same_amount_later';

-- Same event source as the public profile with the current invoker setting.
CREATE FUNCTION public.vehicle_sold_event_source(p_vehicle_id uuid, p_amount numeric)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=public,pg_temp AS $source$
  SELECT jsonb_build_object(
           'url', e.source_url,
           'label', CASE lower(e.source_platform) WHEN 'bat' THEN 'Bring a Trailer' WHEN 'cars_and_bids' THEN 'Cars & Bids'
                      ELSE initcap(replace(e.source_platform, '_', ' ')) END,
           'sold_at', e.sold_at)
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND nullif(btrim(e.source_url), '') IS NOT NULL AND e.source_url ~* '^https://'
    AND lower(coalesce(e.source_platform, '')) NOT IN ('user-submission', 'user_submission', 'manual', '')
    AND coalesce(e.final_price, e.current_price) = p_amount
  ORDER BY e.sold_at DESC NULLS LAST, e.created_at DESC
  LIMIT 1
$source$;

GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON public.vehicles,public.vehicle_events,public.fixture_lots,
  public.fixture_car_shape,public.fixture_event_shape,
  public.vehicle_observations,public.vehicle_price_history,public.classified_asks_live TO anon;
REVOKE ALL ON FUNCTION public.vehicle_price_facts(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_price_facts(uuid[]) TO anon;
COMMENT ON FUNCTION public.vehicle_price_facts(uuid[]) IS 'Unchanged price API';
CREATE TEMP TABLE saved_properties AS
  SELECT to_jsonb(p)-'prosrc' AS attributes FROM pg_proc p
  WHERE oid='public.vehicle_price_facts(uuid[])'::regprocedure;
CREATE VIEW fixture_read WITH (security_invoker=true) AS SELECT label,lot,old,to_jsonb(r) AS fact
FROM public.vehicle_price_facts(ARRAY(SELECT car FROM fixture_lots)) r
JOIN fixture_lots ON car=r.vehicle_id;
GRANT SELECT ON fixture_read TO anon;
SET ROLE anon;
CREATE TEMP TABLE before_change AS SELECT * FROM fixture_read;
RESET ROLE;

\ir ../migrations/20261223084835_bj_cited_price_source.sql
\ir ../migrations/20261223084835_bj_cited_price_source.sql
DO $$ BEGIN
  ASSERT (SELECT attributes=(to_jsonb(p)-'prosrc') AND obj_description(p.oid,'pg_proc')='Unchanged price API'
    FROM pg_proc p,saved_properties WHERE p.oid='public.vehicle_price_facts(uuid[])'::regprocedure);
END $$;
SET ROLE anon;
DO $$
DECLARE
  ids uuid[] := ARRAY(SELECT car FROM fixture_lots);
  n int;
BEGIN
  ASSERT (SELECT count(*)=cardinality(ids)-2 FROM before_change);
  ASSERT NOT EXISTS (SELECT FROM fixture_read WHERE label IN ('private','deleted'));
  ASSERT NOT EXISTS (SELECT FROM public.vehicle_price_facts(NULL::uuid[]));
  ASSERT NOT EXISTS (SELECT FROM public.vehicle_price_facts('{}'::uuid[]));
  ASSERT (SELECT count(*)=cardinality(ids)-2 FROM public.vehicle_price_facts(ids||ids));
  ASSERT NOT EXISTS (
    SELECT FROM before_change b FULL JOIN fixture_read a USING(label)
    WHERE a.fact IS DISTINCT FROM CASE WHEN b.label IN ('dated','price','missing','stale','prior')
      THEN b.fact||jsonb_build_object('source_url',b.lot) ELSE b.fact END);
  SELECT count(*) INTO n FROM before_change b JOIN fixture_read a USING(label)
    WHERE b.fact IS DISTINCT FROM a.fact AND a.fact->>'price_kind'='sold'
      AND a.fact->>'source_url'=a.lot AND a.fact->>'sold_on'='2024-10-12';
  ASSERT n=5;
  ASSERT (SELECT fact->>'price_kind'='bid' FROM fixture_read WHERE label='bid');
END $$;
RESET ROLE;
SELECT 'cited sale URLs, filtered subjects, price fields and reader properties passed' AS result;
