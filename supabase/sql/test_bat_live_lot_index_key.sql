\set ON_ERROR_STOP on
-- Isolate the relist decision from the network and the testimony writer.
-- The captured-frame end-to-end case is test_bat_live_relisted_lot_fold.sql.
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL
 THEN RAISE EXCEPTION 'Needs an empty contract database'; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicles AS
  SELECT md5(i::text)::uuid id,CASE WHEN i=8 THEN now() END deleted_at FROM generate_series(1,8) i;
ALTER TABLE public.vehicles ADD PRIMARY KEY(id);
CREATE TABLE public.vehicle_events AS
  SELECT md5(k::text)::uuid vehicle_id,p source_platform,'https://'||suffix source_url FROM (VALUES
    (1,'bat','bringatrailer.com/listing/Car-1/contact'),
    (1,'bat','bringatrailer.com/listing/car-1/?refresh'),
    (2,'bat','bringatrailerXcom/listing/car-1/'),
    (3,'bat','bringatrailer.com/listing/other/'),
    (3,'bat','bringatrailer.com/listing/both/'),
    (4,'bat','bringatrailer.com/listing/both/'),
    (7,'other','bringatrailer.com/listing/car-1'),
    (8,'bat','bringatrailer.com/listing/car-1')
  ) v(k,p,suffix)
  UNION ALL
  SELECT md5('6')::uuid,'bat','https://bringatrailer.com/listing/distractor-'||g FROM generate_series(1,12000) g;
CREATE INDEX idx_vehicle_events_bat_lot_slug
  ON public.vehicle_events(lower(substring(source_url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
  WHERE source_platform='bat';
ANALYZE public.vehicle_events;
ANALYZE public.vehicles;

CREATE FUNCTION public.ingest_bat_live_events(p_frames jsonb,p_heartbeats jsonb DEFAULT '[]'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER
SET search_path=pg_catalog,public,extensions SET plan_cache_mode=force_generic_plan AS $fn$
DECLARE
  f jsonb:=p_frames->0;
  m record;
  fold_vehicle uuid;
  lot_vehicles int;
BEGIN
  SELECT md5('5')::uuid vehicle_id INTO m;
  SELECT (array_agg(DISTINCT e.vehicle_id))[1],count(DISTINCT e.vehicle_id) INTO fold_vehicle,lot_vehicles
          FROM public.vehicle_events e JOIN public.vehicles cv ON cv.id=e.vehicle_id AND cv.deleted_at IS NULL
          WHERE e.source_platform='bat'
            AND lower(substring(e.source_url FROM 'bringatrailer.com/listing/([^/?#]+)'))
              =lower(substring(f->>'source_url' FROM 'bringatrailer.com/listing/([^/?#]+)'));
        IF lot_vehicles IS DISTINCT FROM 1 THEN fold_vehicle:=m.vehicle_id; END IF;
  RETURN jsonb_build_array(fold_vehicle,lot_vehicles);
END
$fn$;
REVOKE ALL ON FUNCTION public.ingest_bat_live_events(jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ingest_bat_live_events(jsonb,jsonb) TO service_role;
CREATE FUNCTION public.check_relisted_lot(s text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.ingest_bat_live_events(jsonb_build_array(jsonb_build_object('source_url', 'https://'||s)), '[]');
$$;
CREATE TEMP TABLE saved AS
 SELECT oid,prosrc,proacl,proconfig FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
DO $$ BEGIN
 ASSERT check_relisted_lot('bringatrailer.com/listing/car-1')=jsonb_build_array(md5('5')::uuid,2),
   'the old wildcard counted a spelling outside the lot key';
END $$;
\ir ../migrations/20261222222352_bat_live_lot_index_key.sql
\ir ../migrations/20261222222352_bat_live_lot_index_key.sql

DO $verify$
DECLARE
  p record;
  saved_body record;
  plan json;
  query text;
BEGIN
  SELECT * INTO STRICT saved_body FROM saved;
  SELECT * INTO STRICT p FROM pg_proc WHERE oid=saved_body.oid;
  ASSERT NOT p.prosecdef AND p.proacl=saved_body.proacl AND p.proconfig=saved_body.proconfig;
  ASSERT p.prosrc=replace(saved_body.prosrc,'bringatrailer.com/listing/','bringatrailer\.com/listing/');
  ASSERT check_relisted_lot('bringatrailer.com/listing/car-1#last')=jsonb_build_array(md5('1')::uuid,1);
  ASSERT check_relisted_lot('bringatrailer.com/listing/CAR-1/')=jsonb_build_array(md5('1')::uuid,1);
  ASSERT check_relisted_lot('bringatrailer.com/listing/other')=jsonb_build_array(md5('3')::uuid,1);
  ASSERT check_relisted_lot('bringatrailer.com/listing/both')=jsonb_build_array(md5('5')::uuid,2);
  ASSERT check_relisted_lot('bringatrailer.com/listing/unknown')=jsonb_build_array(md5('5')::uuid,0);
  ASSERT check_relisted_lot('bringatrailerXcom/listing/car-1')=jsonb_build_array(md5('5')::uuid,0);
  -- Inspect the query embedded in the installed resolver, including its
  -- actual comparison and platform predicate. Do not force index scans.
  query:=split_part(split_part(p.prosrc,'INTO fold_vehicle,lot_vehicles',2),';',1);
  query:=replace(query,'f->>''source_url''','$1');
  EXECUTE 'EXPLAIN (FORMAT JSON, GENERIC_PLAN TRUE) SELECT (array_agg(DISTINCT e.vehicle_id))[1],count(DISTINCT e.vehicle_id)'||query INTO plan;
  ASSERT strpos(plan::text,'idx_vehicle_events_bat_lot_slug')>0,'lot filter must use existing slug index';
END
$verify$;
