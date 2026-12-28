-- Run with psql in a new disposable local database, never on a service database.
-- Minimal private dependencies, no production data or storage access.
\set ON_ERROR_STOP 1
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_database() NOT LIKE 'test_villa_%'
    OR to_regnamespace('island') IS NOT NULL THEN
    RAISE EXCEPTION 'expected an empty local test_villa_* database over a Unix socket';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA island;
CREATE TABLE island.document (id uuid PRIMARY KEY, sha1 text, origin_url text, byte_size bigint);
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text, canonical_name text, area text,
    bedrooms int, point_precision text, parcel_confidence text, superseded_by uuid, superseded_at timestamptz);
CREATE TABLE public.properties (id uuid PRIMARY KEY, listing_key text);
CREATE TABLE island.listing_villa (id uuid PRIMARY KEY, villa_id uuid, property_id uuid,
    confidence text, superseded_by uuid, superseded_at timestamptz);
\ir ../../supabase/migrations/20261228182058_island_villa_models.sql

BEGIN;
INSERT INTO island.villa VALUES (md5('home')::uuid, 'sbh-one', 'One', 'example', 3, 'approx', 'disagree');
INSERT INTO island.villa VALUES (md5('other')::uuid, 'sbh-two', 'Two', 'example', 3, 'yes', 'confirmed');
INSERT INTO public.properties VALUES (md5('ad')::uuid,'https://example.org/ad');
INSERT INTO island.listing_villa VALUES (md5('match')::uuid,md5('home')::uuid,md5('ad')::uuid,'high');
INSERT INTO island.document
SELECT md5(k)::uuid, CASE WHEN k='copy' THEN 'a' ELSE k END,
       CASE WHEN k='wrong' THEN 'https://example.org/other' ELSE 'https://example.org/ad' END, 400
FROM unnest(ARRAY['a','b','wrong','copy','first','second','third']) k;

DO $$
DECLARE
  p jsonb := jsonb_build_object('villa_key','sbh-one','listing_key','https://example.org/ad',
    'document_id',md5('first')::uuid,'revision',1,'status','attached',
    'model_sha256',repeat('1',64),'web_sha256',repeat('2',64),'preview_sha256',repeat('3',64),
    'model_bytes',1000,'web_bytes',500,'span_x_m',25,'span_y_m',30,'span_z_m',10,
    'yaw',2.4,'elevation',0.6,'photo_ids',array[md5('a')::uuid,md5('b')::uuid]);
  bad jsonb;
  checking boolean;
BEGIN
  FOREACH bad IN ARRAY ARRAY[
    jsonb_build_object('villa_key','sbh-two'), jsonb_build_object('villa_key','missing'),
    jsonb_build_object('document_id',md5('wrong')::uuid),
    jsonb_build_object('revision',2), jsonb_build_object('model_sha256','../bad'),
    jsonb_build_object('web_bytes',0), jsonb_build_object('status','held'),
    jsonb_build_object('span_x_m',0), jsonb_build_object('span_y_m',-1),
    jsonb_build_object('span_z_m',10000), jsonb_build_object('span_z_m',null),
    jsonb_build_object('yaw',3.2), jsonb_build_object('elevation',1.6),
    jsonb_build_object('status','draft'), jsonb_build_object('status','held','status_reason',' '),
    jsonb_build_object('preview_sha256',null), jsonb_build_object('model_bytes',null),
    jsonb_build_object('photo_ids',array[md5('a')::uuid]),
    jsonb_build_object('photo_ids',array[md5('a')::uuid,md5('wrong')::uuid]),
    jsonb_build_object('photo_ids',array[md5('a')::uuid,md5('copy')::uuid]),
    jsonb_build_object('photo_ids',array[md5('a')::uuid,md5('a')::uuid])
  ] LOOP
    FOREACH checking IN ARRAY ARRAY[true,false] LOOP
      BEGIN
        PERFORM public.island_land_villa_model(p || bad || jsonb_build_object('check_only',checking));
        RAISE EXCEPTION 'invalid review accepted: %, check_only %', bad, checking USING ERRCODE = 'P0004';
      EXCEPTION WHEN invalid_parameter_value OR check_violation OR foreign_key_violation OR no_data_found THEN NULL;
      END;
    END LOOP;
  END LOOP;
  ASSERT (public.island_land_villa_model(p || '{"check_only":true}'::jsonb)->>'checked')::boolean;
  ASSERT NOT EXISTS (SELECT FROM island.villa_model);
  ASSERT (public.island_land_villa_model(p)->>'written')::boolean;
  ASSERT NOT (public.island_land_villa_model(p)->>'written')::boolean;
  BEGIN
    PERFORM public.island_land_villa_model(p || '{"yaw":1.1}'::jsonb);
    RAISE EXCEPTION 'manifest rewrite accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  ASSERT NOT has_function_privilege('anon','public.island_land_villa_model(jsonb)','EXECUTE');
  ASSERT NOT has_function_privilege('authenticated','public.island_land_villa_model(jsonb)','EXECUTE');
  ASSERT has_function_privilege('service_role','public.island_land_villa_model(jsonb)','EXECUTE');
  ASSERT NOT has_table_privilege('anon','island.villa_model','SELECT');
  ASSERT NOT has_table_privilege('authenticated','island.villa_model','SELECT');
  ASSERT NOT has_table_privilege('anon','public.v_island_villa_model','UPDATE');
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(*)=1 FROM public.v_island_villa_model WHERE unit_id='sbh-one' AND approximate AND photos_used=2);
END $$;
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT unit_id, name, revision, approximate, photos_used FROM public.v_island_villa_model;
RESET ROLE;

DO $$
DECLARE p jsonb;
BEGIN
  SELECT to_jsonb(m) || jsonb_build_object('villa_key','sbh-one','listing_key','https://example.org/ad',
    'document_id',md5('second')::uuid,'revision',2,'status','held','status_reason','review',
    'photo_ids',array[md5('a')::uuid,md5('b')::uuid]) INTO p FROM island.villa_model m;
  PERFORM public.island_land_villa_model(p);
  ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model);
  PERFORM public.island_land_villa_model(p || jsonb_build_object(
    'document_id',md5('third')::uuid,'revision',3,'status','attached','status_reason',null));
  ASSERT (SELECT array_agg(revision) = ARRAY[3] FROM public.v_island_villa_model);
  ASSERT (SELECT count(*)=3 FROM island.villa_model);
END $$;

SAVEPOINT published;
UPDATE island.document SET origin_url='https://example.org/correction' WHERE id=md5('a')::uuid;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
UPDATE island.document SET sha1='corrected' WHERE id=md5('b')::uuid;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
DELETE FROM island.document WHERE id=md5('a')::uuid;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
UPDATE island.document SET origin_url='https://example.org/other' WHERE id=md5('copy')::uuid;
DO $$ BEGIN ASSERT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
UPDATE island.villa SET superseded_at=now(), superseded_by=md5('other')::uuid WHERE villa_key='sbh-one';
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
UPDATE island.listing_villa SET superseded_at=now();
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK TO published;
UPDATE island.document SET origin_url='https://example.org/other' WHERE id=md5('third')::uuid;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.v_island_villa_model); END $$;
ROLLBACK;
