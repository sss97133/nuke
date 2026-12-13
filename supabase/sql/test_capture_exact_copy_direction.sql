-- Isolated PostgreSQL 17 only. Construct two source rows per case.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
    OR to_regclass('public.vehicle_images') IS NOT NULL THEN RAISE EXCEPTION 'Need empty local PG17'; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicle_images AS
SELECT md5(k||side)::uuid id,md5('owner')::uuid user_id,
  CASE WHEN side='filed' THEN md5('car')::uuid END vehicle_id,
  repeat(md5(k),2) file_hash, CASE WHEN k='size' AND side='filed' THEN 5 ELSE 4 END file_size,
  CASE WHEN k='empty' AND side='copy' THEN '' ELSE 'https://example.test/fixture' END image_url,
  CASE WHEN k='rejected' AND side='filed' OR k='withdrawn' AND side='copy' THEN 'rejected_misattributed'
       WHEN side='filed' THEN 'approved' ELSE 'pending' END AS vision_gate_status,
  k='sensitive' AND side='copy' AS is_sensitive, k='superseded' AND side='filed' AS is_superseded,
  NULL::uuid superseded_by, k IN ('loop','retired') AND side='filed' AS is_duplicate,
  CASE WHEN k IN ('loop','edge') AND side='filed' THEN md5(k||'copy')::uuid END AS duplicate_of,
  now() AS created_at
FROM unnest(ARRAY['ok','loop','edge','retired','superseded','size','empty','sensitive','held',
                'rejected','withdrawn','another','stale','racing']) k CROSS JOIN unnest(ARRAY['filed','copy']) side;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id);
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS
  $$SELECT $1=md5('heldfiled')::uuid$$;
\set owners `sed -n '/^CREATE TABLE IF NOT EXISTS public.capture_exact_copy_log/,/^GRANT EXECUTE ON FUNCTION public.capture_exact_copy_revert_v1/p' supabase/migrations/20261113120500_capture_exact_copy.sql`
SELECT :'owners' \gexec
ALTER TABLE capture_exact_copy_log ADD COLUMN writer text NOT NULL DEFAULT 'capture_exact_copy_v1';

BEGIN;
-- Reproduce the old loop, including the signed record, before rolling back.
DO $$ BEGIN
  ASSERT (capture_exact_copy_v1(md5('owner')::uuid,md5('old')::uuid,
    ARRAY[md5('loopcopy')::uuid],false)->>'marked')='1';
  ASSERT EXISTS(SELECT FROM vehicle_images a JOIN vehicle_images b ON a.id=b.duplicate_of AND a.duplicate_of=b.id);
END $$;
ROLLBACK;

\ir ../migrations/20261213101348_capture_exact_copy_direction.sql
\ir ../migrations/20261213101348_capture_exact_copy_direction.sql
DO $$
DECLARE person uuid:=md5('owner')::uuid; run uuid:=md5('run')::uuid;
BEGIN
  ASSERT (capture_exact_copy_v1(person,run)->>'would_mark')='4';
  ASSERT (capture_exact_copy_v1(person,run,NULL,NULL)->>'dry')='true';
  ASSERT (capture_exact_copy_v1(person,run,NULL,false,3)->>'reason')='over_cap';
  ASSERT NOT EXISTS(SELECT FROM capture_exact_copy_log);
  ASSERT (capture_exact_copy_v1(person,run,NULL,false,4)->>'marked')='4';
  ASSERT NOT EXISTS(SELECT FROM vehicle_images a JOIN vehicle_images b ON a.id=b.duplicate_of AND a.duplicate_of=b.id);
  ASSERT NOT EXISTS(SELECT FROM capture_exact_copy_log WHERE image_id NOT IN
    (md5('okcopy')::uuid,md5('anothercopy')::uuid,md5('stalecopy')::uuid,md5('racingcopy')::uuid));
  ASSERT (capture_exact_copy_v1(person,md5('retry')::uuid)->>'would_mark')='0';
  ASSERT NOT has_function_privilege('authenticated','public.capture_exact_copy_revert_v1(uuid)','EXECUTE');
  ASSERT NOT has_function_privilege('anon','public.capture_exact_copy_v1(uuid,uuid,uuid[],boolean,integer)','EXECUTE');
  -- Model a shared run id and later, independently recorded operation.
  UPDATE capture_exact_copy_log SET writer='retire_duplicate_vehicle_image' WHERE image_id=md5('anothercopy')::uuid;
  INSERT INTO capture_exact_copy_log(run_id,image_id,original_id,user_id,file_hash,prior,signature,writer)
  SELECT md5('later')::uuid,image_id,original_id,user_id,file_hash,prior,signature,'link_near_duplicate_vehicle_images'
    FROM capture_exact_copy_log WHERE image_id=md5('stalecopy')::uuid;
  ASSERT capture_exact_copy_revert_v1(run)->>'restored'='2';
  ASSERT (SELECT count(*)=2 FROM capture_exact_copy_log WHERE reverted_at IS NOT NULL AND writer='capture_exact_copy_v1');
  ASSERT (SELECT count(*)=2 FROM vehicle_images WHERE id IN (md5('anothercopy')::uuid,md5('stalecopy')::uuid)
    AND is_duplicate AND duplicate_of IS NOT NULL);
  ASSERT capture_exact_copy_revert_v1(run)->>'restored'='0';
END $$;

-- A hold arrives while the writer waits on its proposed source pair.
CREATE TABLE fixture_holds(id uuid PRIMARY KEY);
CREATE OR REPLACE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS
  $$SELECT $1=md5('heldfiled')::uuid OR EXISTS(SELECT FROM fixture_holds WHERE id=$1)$$;
CREATE EXTENSION dblink;
SELECT dblink_connect('peer',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT pid AS other_pid FROM dblink('peer','SELECT pg_backend_pid()') AS t(pid integer) \gset
CREATE FUNCTION pg_temp.wait_on_pair(peer integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  FOR i IN 1..100 LOOP
    IF pg_backend_pid()=ANY(pg_blocking_pids(peer)) THEN RETURN; END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  RAISE EXCEPTION 'expected the proposed source lock';
END $$;
BEGIN;
SELECT id FROM vehicle_images WHERE id=md5('racingfiled')::uuid FOR UPDATE;
SELECT dblink_send_query('peer',$$SELECT capture_exact_copy_v1(md5('owner')::uuid,md5('race')::uuid,
   ARRAY[md5('racingcopy')::uuid],false)$$);
SELECT pg_temp.wait_on_pair(:other_pid);
INSERT INTO fixture_holds VALUES (md5('racingfiled')::uuid);
COMMIT;
CREATE TEMP TABLE stale AS SELECT * FROM dblink_get_result('peer') AS t(result jsonb);
SELECT dblink_disconnect('peer');
DO $$ BEGIN
  ASSERT (SELECT result->>'reason'='changed_before_lock' FROM stale);
  ASSERT NOT EXISTS(SELECT FROM capture_exact_copy_log WHERE run_id=md5('race')::uuid);
  ASSERT (SELECT duplicate_of IS NULL FROM vehicle_images WHERE id=md5('racingcopy')::uuid);
END $$;
