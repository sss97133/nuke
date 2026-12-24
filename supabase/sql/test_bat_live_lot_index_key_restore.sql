\set ON_ERROR_STOP on
-- Contract for 20261224191500 on the exact body production ran on 2026-12-24. What the body lands, before and after,
-- is compared on captured frames in test_bat_live_relisted_lot_fold.sql.
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL
 THEN RAISE EXCEPTION 'Needs an empty contract database'; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET check_function_bodies = off;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,deleted_at timestamptz);
CREATE TABLE public.vehicle_events AS
  SELECT md5(g::text)::uuid vehicle_id,'bat'::text source_platform,'https://bringatrailer.com/listing/lot-'||g source_url
  FROM generate_series(1,12000) g;
CREATE INDEX idx_vehicle_events_bat_lot_slug
  ON public.vehicle_events(lower(substring(source_url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
  WHERE source_platform='bat';
ANALYZE public.vehicle_events;
\ir fixtures/ingest_bat_live_events_live_20261224.sql
CREATE TEMP TABLE saved AS SELECT oid,prosrc,proacl,proconfig FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;

-- Whether the lookup inside the installed body is answered by the slug index. No scan type is forced.
CREATE FUNCTION pg_temp.lookup_uses_slug_index() RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE plan json; query text; BEGIN
  SELECT split_part(split_part(prosrc,'INTO fold_vehicle,lot_vehicles',2),';',1) INTO STRICT query
    FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  EXECUTE 'EXPLAIN (FORMAT JSON, GENERIC_PLAN TRUE) SELECT (array_agg(DISTINCT e.vehicle_id))[1],count(DISTINCT e.vehicle_id)'
    ||replace(query,'f->>''source_url''','$1') INTO plan;
  RETURN strpos(plan::text,'idx_vehicle_events_bat_lot_slug')>0;
END $$;
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc)='c003134636941fe1a95b8753b9e14c3c' FROM saved),'the fixture is the live body';
  ASSERT NOT pg_temp.lookup_uses_slug_index(),'the live body cannot seek the slug index';
END $$;

\ir ../migrations/20261224191500_bat_live_lot_index_key_restore.sql
\ir ../migrations/20261224191500_bat_live_lot_index_key_restore.sql
DO $$ BEGIN
  ASSERT (SELECT md5(p.prosrc)='2984020e4ddb4d72864a405d53c43bda' AND p.proacl=s.proacl AND p.proconfig=s.proconfig
    AND NOT p.prosecdef AND p.prosrc=replace(s.prosrc,'bringatrailer.com/listing/','bringatrailer\.com/listing/')
    FROM saved s JOIN pg_proc p USING(oid)),'only the two patterns change';
  ASSERT pg_temp.lookup_uses_slug_index(),'the lookup uses the slug index';
END $$;

\ir ../rollbacks/20261224191500_bat_live_lot_index_key_restore_down.sql
\ir ../rollbacks/20261224191500_bat_live_lot_index_key_restore_down.sql
DO $$ BEGIN
  ASSERT (SELECT p.prosrc=s.prosrc AND p.proacl=s.proacl AND p.proconfig=s.proconfig FROM saved s JOIN pg_proc p USING(oid)),
    'the undo returns the exact previous body';
END $$;

-- A body neither file knows is refused by both and left as it is.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'invalid live admission size','another agent edited this');
END $$;
CREATE TEMP TABLE edited AS SELECT prosrc FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
\set ON_ERROR_STOP off
\ir ../migrations/20261224191500_bat_live_lot_index_key_restore.sql
SELECT :'LAST_ERROR_MESSAGE' LIKE '%not the body read on 2026-12-24%' AS up_refused \gset
\ir ../rollbacks/20261224191500_bat_live_lot_index_key_restore_down.sql
SELECT :'LAST_ERROR_MESSAGE' LIKE '%differs from the Dec 24 change%' AS down_refused \gset
\set ON_ERROR_STOP on
SELECT set_config('contract.refused',:'up_refused'||:'down_refused',false) AS refused \gset
DO $$ BEGIN
  ASSERT current_setting('contract.refused')='tt','both files refuse an unknown body';
  ASSERT (SELECT p.prosrc=e.prosrc AND p.prosrc LIKE '%another agent edited this%' FROM edited e, pg_proc p
    WHERE p.oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'an unknown body is left alone';
END $$;
SELECT 'bat live lot index key restore contract passed' AS result;
