-- Only synthetic keys, no app account or photo data. The CI runner creates this DB.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_capture_ledger_deliveries%'
   OR to_regclass('public.vehicle_images') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires empty dm_refinement_capture_ledger_deliveries database';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('test.account',true),'')::uuid
$$;
CREATE FUNCTION fixture_key(n int) RETURNS uuid IMMUTABLE LANGUAGE sql AS $$
 SELECT md5('delivery-' || n)::uuid
$$;
CREATE TABLE public.vehicle_images AS
 SELECT fixture_key(i) id, fixture_key(CASE i WHEN 12 THEN 102 ELSE 101 END) user_id,
   CASE WHEN i IN (3,10) THEN fixture_key(500) END vehicle_id,
   '2020-03-01 02:00Z'::timestamptz taken_at,now() created_at,'capture_relay_ios'::text AS source,
   CASE i WHEN 1 THEN 'rejected_personal' WHEN 2 THEN 'rejected_misattributed'
     WHEN 3 THEN 'approved' WHEN 10 THEN 'approved' ELSE 'pending' END vision_gate_status,
   i=11 is_sensitive, i=15 is_superseded, NULL::uuid superseded_by,
   CASE WHEN i<>9 THEN 'fixture' END image_url,NULL::text thumbnail_url,
   'fixture'::text file_name,'{}'::jsonb exif_data,'{}'::jsonb ai_scan_metadata,
   i=8 is_duplicate, CASE WHEN i=8 THEN fixture_key(1) END duplicate_of
 FROM generate_series(1,17) i;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id);
CREATE TABLE public.capture_set_review(
  id uuid PRIMARY KEY, user_id uuid, set_key text, image_ids uuid[], reason text,
  status text NOT NULL DEFAULT 'open', created_at timestamptz DEFAULT now());
CREATE TABLE public.capture_landing_chunks(id uuid PRIMARY KEY, user_id uuid, state text);
CREATE TABLE public.capture_landing_sets(chunk_id uuid, image_ids uuid[], decision text);
CREATE TABLE public.capture_upload_status AS
 SELECT fixture_key(i) image_id,fixture_key(CASE i WHEN 17 THEN 102 ELSE 101 END) user_id,
   i IN (3,10) attached,CASE WHEN i IN (3,10) THEN fixture_key(CASE i WHEN 3 THEN 500 ELSE 501 END) END vehicle_id,
   CASE i WHEN 4 THEN 'failed' ELSE 'classified' END stage,'arbitrary detail'::text error_class,
   now() - CASE WHEN i=13 THEN interval '8 days' ELSE interval '1 day' END created_at
 FROM generate_series(1,17) i;
ALTER TABLE public.capture_upload_status ADD PRIMARY KEY(image_id);
CREATE TABLE public.capture_non_vehicle_log(image_id uuid REFERENCES public.vehicle_images(id),user_id uuid,reason text,verdict text,applied_at timestamptz,reverted_at timestamptz);
CREATE TABLE public.capture_junk_placeholder_log(user_id uuid,image_ids uuid[],reverted_at timestamptz);
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT $1=fixture_key(14) $$;
INSERT INTO capture_set_review(id,user_id,set_key,image_ids,reason,created_at)
VALUES (fixture_key(200),fixture_key(101),'early',ARRAY(SELECT fixture_key(i) FROM generate_series(1,17)i WHERE i<>9),'free-form detail',now()-interval '2 days'),
       (fixture_key(201),fixture_key(101),'later',ARRAY[fixture_key(6)],'no_clear_lead',now()-interval '1 day'),
       (fixture_key(202),fixture_key(102),'unrelated',ARRAY[fixture_key(6)],'score_below_threshold',now());
INSERT INTO capture_landing_chunks VALUES(fixture_key(300),fixture_key(101),'awaiting_gate');
INSERT INTO capture_landing_sets VALUES(fixture_key(300),ARRAY[fixture_key(5)],'clear');
INSERT INTO capture_non_vehicle_log VALUES(fixture_key(7),fixture_key(101),'private details','non_vehicle',now(),NULL);

\i supabase/migrations/20261116246000_capture_ledger_empty_url_no_file.sql
REVOKE ALL ON FUNCTION public.capture_ledger_frames(uuid,text,date,date) FROM PUBLIC, anon, authenticated;
CREATE TEMP TABLE prior AS SELECT * FROM capture_ledger_frames(fixture_key(101),'UTC',NULL,NULL);
\i supabase/migrations/20261213071053_capture_ledger_deliveries.sql
\i supabase/migrations/20261213071053_capture_ledger_deliveries.sql

DO $$
BEGIN
 IF EXISTS ((SELECT * FROM prior EXCEPT ALL SELECT * FROM capture_ledger_frames(fixture_key(101),'UTC',NULL,NULL))
   UNION ALL (SELECT * FROM capture_ledger_frames(fixture_key(101),'UTC',NULL,NULL) EXCEPT ALL SELECT * FROM prior))
   OR EXISTS (SELECT FROM capture_ledger_frames(fixture_key(101),'UTC','2026-01-01',NULL))
 THEN RAISE EXCEPTION 'calendar result or date bounds changed'; END IF;
 IF has_function_privilege('anon','public.get_capture_ledger_deliveries(uuid[])','execute')
 OR has_function_privilege('authenticated','public.capture_ledger_scoped_frames(uuid,text,date,date,uuid[])','execute')
 OR has_function_privilege('authenticated','public.capture_ledger_frames(uuid,text,date,date)','execute')
 THEN RAISE EXCEPTION 'grants'; END IF;
END $$;

SET ROLE authenticated;
DO $$
BEGIN
 PERFORM get_capture_ledger_deliveries(ARRAY[fixture_key(1)]);
 RAISE EXCEPTION 'null account admitted';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT set_config('test.account',fixture_key(101)::text,false);
DO $$
BEGIN
 PERFORM get_capture_ledger_deliveries(array_fill(fixture_key(6),ARRAY[201]));
 RAISE EXCEPTION 'overlong input';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
DO $$
DECLARE
 items int;
BEGIN
 SELECT count(*) INTO items FROM get_capture_ledger_deliveries(ARRAY(SELECT fixture_key(n) FROM generate_series(1,17)n));
 IF items<>12 THEN RAISE EXCEPTION 'receipt scope %',items; END IF;
 IF EXISTS (
   SELECT FROM (VALUES (1,'private'),(2,'pulled'),(3,'on_vehicle'),(4,'failed'),(5,'waiting'),(6,'held'),
      (7,'non_vehicle'),(8,'duplicate'),(9,'no_file'),(10,'unverified'),(11,'private'),(16,'held')) expected(n,s)
   LEFT JOIN get_capture_ledger_deliveries(ARRAY(SELECT fixture_key(n) FROM generate_series(1,17)n)) f
     ON f.image_id=fixture_key(expected.n)
   WHERE f.state IS DISTINCT FROM expected.s OR f.user_id IS DISTINCT FROM fixture_key(101)
    OR f.vehicle_id IS DISTINCT FROM CASE WHEN n=3 THEN fixture_key(500) END
    OR f.reason IS DISTINCT FROM CASE WHEN n=6 THEN 'no_clear_lead' END
    OR f.review_id IS DISTINCT FROM CASE n WHEN 6 THEN fixture_key(201) WHEN 16 THEN fixture_key(200) END
 ) THEN RAISE EXCEPTION 'state priority, set membership, or unsafe details'; END IF;
 IF (SELECT count(*) FROM get_capture_ledger_deliveries(ARRAY[fixture_key(8),fixture_key(8),NULL])
    WHERE state='duplicate' AND vehicle_id IS NULL)<>1 THEN RAISE EXCEPTION 'copy root outside batch'; END IF;
END $$;
SELECT set_config('test.account',fixture_key(102)::text,false);
DO $$ BEGIN
 IF EXISTS(SELECT FROM get_capture_ledger_deliveries(ARRAY(SELECT fixture_key(n) FROM generate_series(1,17)n)))
 THEN RAISE EXCEPTION 'other account'; END IF;
END $$;
RESET ROLE;
UPDATE capture_set_review SET status='resolved' WHERE user_id=fixture_key(101);
SELECT set_config('test.account',fixture_key(101)::text,false);
DO $$ BEGIN
 IF (SELECT count(*) FROM get_capture_ledger_deliveries(ARRAY[fixture_key(6)]) WHERE state='unsorted' AND review_id IS NULL)<>1
 THEN RAISE EXCEPTION 'withdrawn review still active'; END IF;
END $$;
