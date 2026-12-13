-- Empty local PostgreSQL 17 only. Both organization IDs and the listing
-- source keys are the existing public adapters. All stock and quotes are synthetic.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicle_events') IS NOT NULL
     OR to_regprocedure('public.organization_source_inventory_read(uuid)') IS NOT NULL
  THEN RAISE EXCEPTION 'Requires empty local PG17 fixture'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
END $guard$;

CREATE SCHEMA fixture;
CREATE FUNCTION fixture.scenario() RETURNS text LANGUAGE sql STABLE
RETURN coalesce(current_setting('fixture.scenario',true),'');
CREATE FUNCTION public.resolve_platform_slug(text) RETURNS text LANGUAGE sql STABLE
RETURN CASE WHEN fixture.scenario()='alias changed' THEN 'other'
  WHEN $1='Streetside Classics' THEN 'streetside-classics' ELSE 'gateway-classic-cars' END;
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql STABLE
RETURN fixture.scenario()<>'private observation';

CREATE VIEW public.organizations WITH (security_invoker=true) AS
SELECT id, slug, CASE WHEN fixture.scenario()='site changed' THEN 'https://other.invalid' ELSE site END website,
  fixture.scenario()<>'private org' is_public, fixture.scenario()<>'inactive' is_active,
  'active' status,'dealer' business_type
FROM (VALUES ('cdb28fbb-0d1c-43e9-af06-81bbac2f301c'::uuid,'gateway-classic-cars','https://www.gatewayclassiccars.com'),
             ('a2e9d8a9-ce2c-4f56-a30f-ba606325e6e6','streetside-classics','https://www.streetsideclassics.com'),
             (md5('other')::uuid,'duplicate','https://www.gatewayclassiccars.com')) o(id,slug,site);
CREATE VIEW public.vehicles WITH (security_invoker=true) AS
SELECT md5('car')::uuid id, 1966 AS year, 'Ford' AS make, fixture.scenario()<>'private car' is_public,
  CASE WHEN fixture.scenario()='deleted' THEN now() END deleted_at,
  CASE WHEN fixture.scenario()='merged' THEN md5('other')::uuid END merged_into_vehicle_id,
  'active' status, 'vehicle' listing_kind;
CREATE VIEW public.organization_vehicles WITH (security_invoker=true) AS
SELECT md5('car')::uuid vehicle_id, fixture.scenario() IN ('hidden','other hidden') hidden_from_public,
  fixture.scenario() IN ('rejected','other rejected') user_rejected,
  CASE WHEN fixture.scenario() IN ('other hidden','other rejected') THEN md5('shop')::uuid
       ELSE 'cdb28fbb-0d1c-43e9-af06-81bbac2f301c'::uuid END organization_id;
CREATE VIEW fixture.sites AS
SELECT * FROM (VALUES
 ('www.gatewayclassiccars.com','aa:123','https://www.gatewayclassiccars.com/vehicles/aa/123/1966-ford',
  'f599d16a-1382-452d-92d6-ddcbee1d2c3e'::uuid,'gateway_jsonld_v1'),
 ('Streetside Classics','123-aa','https://www.streetsideclassics.com/vehicles/123-aa/1966-ford',
  'd8e52419-5a7f-4a86-910a-8593077441aa','dealer_microdata_v2'),
 ('ebay_motors','123456789','https://www.ebay.com/itm/123456789',md5('other')::uuid,'ebay_browse_api_v1')
) s(channel,stock,url,source_id,parser);
CREATE VIEW public.vehicle_events WITH (security_invoker=true) AS
SELECT md5(s.channel||n)::uuid id, now() created_at, md5(CASE WHEN n=1 THEN 'car' ELSE 'other' END)::uuid vehicle_id,
  CASE WHEN t='fake host' THEN replace(url,'.com/','.com.invalid/') ELSE url END source_url,
  CASE WHEN t='alias collision' AND n=2 THEN 'gatewayclassiccars' ELSE channel END source_platform,
  CASE WHEN t='other stock' THEN 'aa:456' ELSE stock END source_listing_id,
  jsonb_build_object('source','ingest','source_observed_at', CASE WHEN t='bad time' THEN '2026-99-99T12:00:00Z'
    ELSE '2025-01-03T12:00:00Z' END) || CASE WHEN t='withdrawn' THEN '{"withdrawn_at":"2025-01-04"}'::jsonb
    ELSE '{}'::jsonb END metadata,
  CASE WHEN t='other org' THEN md5('other')::uuid END source_organization_id,
  CASE WHEN t='duplicate' THEN md5('canonical')::uuid END duplicate_of_event_id,
  CASE WHEN t='mismatch' THEN 'mismatch' END identity_check,
  CASE WHEN t='suspect' THEN ARRAY['identity'] END source_suspect, 'listing' event_type, 'unknown' event_status
FROM fixture.sites s, fixture.scenario() t, generate_series(1,2) n
WHERE n=1 OR t='alias collision';
CREATE VIEW public.vehicle_observations WITH (security_invoker=true) AS
SELECT md5('car')::uuid vehicle_id, url source_url, CASE WHEN t='wrong source' THEN md5('other')::uuid ELSE source_id END source_id,
  '2025-01-03T12:00:00Z'::timestamptz - (CASE WHEN n=2 AND t='tied' THEN 0 ELSE n END)*interval '1 day' observed_at,
  'listing' kind, (n=0 AND t='superseded') is_superseded,
  CASE WHEN t='other parser' THEN 'ebay_browse_api_v1' ELSE parser END extraction_method,
  jsonb_build_object('price_currency',CASE WHEN t='other currency' THEN 'CAD' ELSE 'USD' END,
    'asking_price',CASE WHEN channel='Streetside Classics' OR (n=0 AND t='no head price') THEN NULL
      WHEN channel='ebay_motors' THEN 1 ELSE 16000+1000*n END, 'platform','streetside_classics',
    'stock_id',CASE WHEN t='bad receipt' THEN 'bb:234' ELSE stock END,'source_claims_only',true,
    'year',1966,'make','Ford','model','Mustang','private_note','NEVER RETURN') structured_data,
  jsonb_build_object('snapshot_id',md5('capture'||n)::uuid,'source_capture_sha256',repeat('a',64)) extraction_metadata,
  CASE WHEN t<>'unbound' THEN 'listing_page_snapshots:'||(md5('capture'||n)::uuid)::text END raw_source_ref,
  CASE WHEN t='submitted' THEN md5('account')::uuid END submitted_by_user_id
FROM fixture.sites, fixture.scenario() t, generate_series(0,8) n
WHERE t<>'caller blocked' OR current_user NOT IN ('anon','authenticated');

CREATE FUNCTION public.organization_source_inventory_read(p_organization_id uuid,p_native_id text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$ SELECT CASE WHEN p_organization_id=md5('auction')::uuid THEN
 jsonb_build_object('source','mccormicks','key',p_native_id) END $$;
CREATE FUNCTION public.organization_source_inventory_read(p_organization_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$ SELECT public.organization_source_inventory_read(p_organization_id,NULL::text); $$;
CREATE FUNCTION fixture.read_history() RETURNS jsonb LANGUAGE sql STABLE
AS $$ SELECT public.organization_source_inventory_read('cdb28fbb-0d1c-43e9-af06-81bbac2f301c'::uuid) $$;
-- Disposable test privileges only. No observation_sources or snapshot table exists.
GRANT USAGE ON SCHEMA fixture TO anon,authenticated;
GRANT SELECT ON fixture.sites, public.organizations, public.vehicles, public.organization_vehicles,
  public.vehicle_events, public.vehicle_observations TO anon,authenticated;
REVOKE ALL ON FUNCTION public.organization_source_inventory_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.organization_source_inventory_read(uuid) TO anon,authenticated;
CREATE TEMP TABLE before_reader AS
SELECT oid,proacl,prosecdef,proowner,prosrc FROM pg_proc WHERE oid='public.organization_source_inventory_read(uuid)'::regprocedure;
\ir ../migrations/20261213140745_direct_dealer_history.sql
DO $check$
BEGIN
  ASSERT (SELECT NOT p.prosecdef AND p.proacl=b.proacl AND p.proowner=b.proowner FROM pg_proc p JOIN before_reader b USING(oid));
END $check$;
SET ROLE anon;
DO $check$
DECLARE x jsonb:=fixture.read_history(); flag text;
BEGIN
  ASSERT x->>'contract'='direct_dealer_history_v1' AND jsonb_array_length(x->'listings')=1;
  -- All three publishers share a parent and timestamps. Only two of its
  -- six most recent observations belong to this exact appearance.
  ASSERT x#>>'{listings,0,stock}'='aa:123' AND jsonb_array_length(x#>'{listings,0,readings}')=2, x;
  ASSERT x#>>'{listings,0,readings,0,ask_usd}'='16000' AND x#>>'{listings,0,readings,1,ask_usd}'='17000';
  ASSERT x::text !~ 'NEVER RETURN|ebay|seller|account|private_note|source_capture|snapshot|permission';
  ASSERT public.organization_source_inventory_read(md5('auction')::uuid)->>'source'='mccormicks';
  ASSERT public.organization_source_inventory_read(md5('auction')::uuid,'42')->>'key'='42';
  ASSERT public.organization_source_inventory_read(md5('other')::uuid) IS NULL;
  x:=public.organization_source_inventory_read('a2e9d8a9-ce2c-4f56-a30f-ba606325e6e6');
  ASSERT x->>'source'='streetside-classics' AND x#>'{listings,0,readings,0,ask_usd}'='null'::jsonb;
  FOREACH flag IN ARRAY ARRAY['private org','site changed','alias changed','inactive','private car','deleted','merged',
    'hidden','rejected','duplicate','other stock','alias collision','fake host','bad time','withdrawn','other org',
    'mismatch','suspect','superseded','other parser','private observation','wrong source','bad receipt',
    'unbound','submitted','caller blocked','tied'] LOOP
    PERFORM set_config('fixture.scenario',flag,false);
    ASSERT fixture.read_history() IS NULL, flag;
  END LOOP;
  FOREACH flag IN ARRAY ARRAY['other hidden','other rejected'] LOOP
    PERFORM set_config('fixture.scenario',flag,false);
    ASSERT fixture.read_history()->>'source'='gateway-classic-cars', flag;
  END LOOP;
  PERFORM set_config('fixture.scenario','hidden',false);
  ASSERT public.organization_source_inventory_read('a2e9d8a9-ce2c-4f56-a30f-ba606325e6e6')->>'source'='streetside-classics';
  PERFORM set_config('fixture.scenario','other currency',false);
  ASSERT fixture.read_history()#>'{listings,0,readings,0,ask_usd}'='null'::jsonb;
  PERFORM set_config('fixture.scenario','no head price',false);
  ASSERT fixture.read_history()#>'{listings,0,readings,0,ask_usd}'='null'::jsonb;
END $check$;
RESET ROLE;
SET ROLE authenticated;
DO $check$
BEGIN
  PERFORM set_config('fixture.scenario','',false);
  ASSERT fixture.read_history()->>'source'='gateway-classic-cars';
  PERFORM set_config('fixture.scenario','private observation',false);
  ASSERT fixture.read_history() IS NULL;
END $check$;
RESET ROLE;
\ir revert_direct_dealer_history.sql
DO $check$
BEGIN
  ASSERT (SELECT p.prosecdef=b.prosecdef AND p.proacl=b.proacl AND p.proowner=b.proowner
    AND regexp_replace(p.prosrc,'[[:space:]]','','g')=regexp_replace(b.prosrc,'[[:space:]]','','g')
    FROM pg_proc p JOIN before_reader b USING(oid));
END $check$;
