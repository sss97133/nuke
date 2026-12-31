-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231005430_person_filed_photos (scripts/ci/run-db-contracts.sh runs it).
-- Starts from the people, cars and evidence of test_builder_history_evidence_once.sql: one account with 5,200 filed photos, one with 78, copies, replaced
-- ones, photos without a position, cars several people photographed. The bodies this replaces are kept under legacy and asked the same question after every
-- step: with no list, with one, and after photos are filed, refiled, unfiled, marked, handed over, deleted, on cars hidden and brought back.
-- Also: the list is what is read; a write past the trigger is found and repaired; a comparison steps aside for a write in progress; a person's list is
-- closed to everybody else; applying twice is safe; a changed body is refused; the undo restores the three bodies.
\set ON_ERROR_STOP on
\ir test_builder_history_evidence_once.sql
CREATE TYPE public.profile_evidence_key AS (x integer);
CREATE FUNCTION public._profile_ownership_class_of_v1(public.profile_evidence_key[]) RETURNS integer LANGUAGE sql AS 'SELECT 1';
\ir revert_20261230234600_builder_history_evidence_once.sql
\ir ../migrations/20261230234600_builder_history_evidence_once.sql

ALTER TABLE public.vehicle_images ADD COLUMN source text, ADD COLUMN ai_processing_status text, ADD COLUMN updated_at timestamptz DEFAULT now(),
  ADD COLUMN ai_scan_metadata jsonb DEFAULT '{}', ADD COLUMN labels text[], ADD COLUMN thumbnail_url text, ADD COLUMN file_name text,
  ADD COLUMN vision_analyzed_at timestamptz, ADD COLUMN ai_processing_completed_at timestamptz;
CREATE TABLE public.user_image_counts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, user_id uuid NOT NULL, taken_day date, created_day date,
  n_all integer NOT NULL DEFAULT 0, n_owned integer NOT NULL DEFAULT 0, n_capture integer NOT NULL DEFAULT 0,
  n_capture_analyzed integer NOT NULL DEFAULT 0, n_capture_pending integer NOT NULL DEFAULT 0,
  n_capture_filed integer NOT NULL DEFAULT 0, n_capture_taken integer NOT NULL DEFAULT 0, recorded_at timestamptz DEFAULT now());
-- guardrail-allow(center-key-fk): user_image_deep_reads.image_id: disposable fixture, shaped as production, where it has no key
CREATE TABLE public.user_image_deep_reads (image_id uuid PRIMARY KEY, user_id uuid NOT NULL, updated_at timestamptz);
INSERT INTO public.user_image_counts (user_id, n_all) SELECT user_id, count(*) FROM public.vehicle_images WHERE user_id IS NOT NULL GROUP BY 1;
\ir revert_20261231002600_analyzed_count_matches_list.sql
\ir ../migrations/20261231002600_analyzed_count_matches_list.sql
CREATE TRIGGER trg_user_image_counts_ins AFTER INSERT ON public.vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_upd AFTER UPDATE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();
CREATE TRIGGER trg_user_image_counts_del AFTER DELETE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.track_user_image_counts();

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3 RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.pipeline_registry (table_name text, column_name text, owned_by text, description text, do_not_write_directly boolean, write_via text);
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, status text DEFAULT 'active');
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
  RETURNS void LANGUAGE sql AS $$ INSERT INTO public.job_registry (jobname) VALUES ($1) $$;

-- The bodies this replaces, under another name.
CREATE SCHEMA legacy;
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public._profile_vehicle_evidence_v1(uuid,uuid)'::regprocedure), 'FUNCTION public.', 'FUNCTION legacy.');
  EXECUTE replace(replace(pg_get_functiondef('public.profile_vehicle_relationships_read_v1(uuid)'::regprocedure), 'FUNCTION public.', 'FUNCTION legacy.'),
                  'FROM public._profile_vehicle_evidence_v1(', 'FROM legacy._profile_vehicle_evidence_v1(');
END $$;
CREATE FUNCTION public.t_same(p_step text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; v_new jsonb; v_old jsonb; v_rows bigint := 0;
BEGIN
  FOR r IN SELECT p.id, v.view FROM public.bh_people p CROSS JOIN (VALUES ('own'), ('visitor'), ('service')) v(view) LOOP
    PERFORM set_config('test.auth_uid', CASE r.view WHEN 'own' THEN r.id::text ELSE '' END, true),
            set_config('test.auth_role', CASE r.view WHEN 'own' THEN 'authenticated' WHEN 'service' THEN 'service_role' ELSE 'anon' END, true);
    v_new := public.profile_vehicle_relationships_read_v1(r.id); v_old := legacy.profile_vehicle_relationships_read_v1(r.id);
    ASSERT v_new ? 'photos_checked_at' AND v_new - 'photos_checked_at' = v_old, format('%s: %s as %s reads differently', p_step, r.id, r.view);
  END LOOP;
  FOR r IN SELECT p.id, c.car FROM public.bh_people p CROSS JOIN LATERAL (SELECT NULL::uuid AS car UNION ALL
             (SELECT DISTINCT i.vehicle_id FROM public.vehicle_images i WHERE i.user_id = p.id AND i.vehicle_id IS NOT NULL LIMIT 3)) c LOOP
    ASSERT NOT EXISTS ((SELECT to_jsonb(e) FROM public._profile_vehicle_evidence_v1(r.id, r.car) e EXCEPT ALL SELECT to_jsonb(e) FROM legacy._profile_vehicle_evidence_v1(r.id, r.car) e)
             UNION ALL (SELECT to_jsonb(e) FROM legacy._profile_vehicle_evidence_v1(r.id, r.car) e EXCEPT ALL SELECT to_jsonb(e) FROM public._profile_vehicle_evidence_v1(r.id, r.car) e)),
      format('%s: %s has other evidence on %s', p_step, r.id, r.car);
    v_rows := v_rows + (SELECT count(*) FROM legacy._profile_vehicle_evidence_v1(r.id, r.car));
  END LOOP;
  ASSERT v_rows > 3000, format('only %s rows compared', v_rows);
END $$;
\ir ../migrations/20261231005430_person_filed_photos.sql
\ir ../migrations/20261231005430_person_filed_photos.sql
CREATE FUNCTION public.t_list_is_exact() RETURNS boolean LANGUAGE sql AS $$
  SELECT NOT EXISTS (SELECT 1 FROM (SELECT id, user_id, vehicle_id, coalesce(taken_at, created_at), is_superseded IS NOT TRUE AND is_duplicate IS NOT TRUE FROM public.vehicle_images
           WHERE user_id IS NOT NULL AND vehicle_id IN (SELECT v.id FROM public.vehicles v)) p(image_id, user_id, vehicle_id, observed_at, counts) FULL JOIN public.person_filed_photos f USING (image_id, user_id, vehicle_id, counts)
           WHERE p.observed_at IS DISTINCT FROM f.observed_at OR f.image_id IS NULL) $$;
SELECT public.t_same('no list');
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM cron.job WHERE jobname = 'person-filed-photos') = 1 AND (SELECT count(*) FROM public.job_registry) = 1 AND (SELECT count(*) FROM public.pipeline_registry) = 3, 'one job, registered';
  ASSERT (public.profile_vehicle_relationships_read_v1('cccccccc-cccc-4ccc-8ccc-cccccccccccc') ->> 'photos_checked_at') IS NULL, 'no list, no date';
END $$;

-- A photo filed before the list is built is on it early; the first build adds the rest.
INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at) SELECT 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', min(id::text)::uuid, '2026-05-01' FROM public.vehicles;
SELECT public.t_same('partly listed, not built');
DO $$
DECLARE i integer := 0;
BEGIN
  WHILE EXISTS (SELECT 1 FROM public.user_image_counts c WHERE NOT EXISTS (SELECT 1 FROM public.person_filed_photos_builds b WHERE b.user_id = c.user_id)) AND i < 50 LOOP
    PERFORM public.person_filed_photos_check(); i := i + 1;
  END LOOP;
  ASSERT i > 1, 'one person a call';
  ASSERT public.t_list_is_exact(), 'the list is the filed photos';
  ASSERT public.person_filed_photos_check() = 0, 'nobody is due again';
END $$;
SELECT public.t_same('built');

-- What people do with photos, one kind at a time; the list follows in the same transaction.
CREATE TABLE public.t_big AS SELECT user_id AS id FROM public.vehicle_images WHERE user_id IS NOT NULL GROUP BY 1 ORDER BY count(*) DESC LIMIT 1;
CREATE FUNCTION public.t_some(p_n int, p_filed boolean DEFAULT true) RETURNS SETOF uuid LANGUAGE sql AS $$
  SELECT id FROM public.vehicle_images WHERE user_id = (SELECT id FROM public.t_big) AND (vehicle_id IS NOT NULL) = p_filed ORDER BY md5(id::text || p_n) LIMIT p_n $$;
INSERT INTO public.vehicles (id, year, make, model) VALUES ('eeeeeeee-0000-4000-8000-000000000001', 1970, 'New', 'Car');
BEGIN;
INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at) SELECT id, 'eeeeeeee-0000-4000-8000-000000000001', now() FROM public.t_big;
DO $$ BEGIN ASSERT public.profile_vehicle_relationships_read_v1((SELECT id FROM public.t_big))::text LIKE '%eeeeeeee-0000-4000-8000-000000000001%', 'a car just photographed is there at once'; END $$;
COMMIT;
SELECT public.t_same('a new car');
UPDATE public.vehicle_images SET vehicle_id = 'eeeeeeee-0000-4000-8000-000000000001' WHERE id IN (SELECT public.t_some(60));
SELECT public.t_same('refiled');
UPDATE public.vehicle_images SET vehicle_id = 'eeeeeeee-0000-4000-8000-000000000001' WHERE id IN (SELECT public.t_some(20, false));
SELECT public.t_same('filed');
UPDATE public.vehicle_images SET vehicle_id = NULL WHERE id IN (SELECT public.t_some(25));
SELECT public.t_same('unfiled');
UPDATE public.vehicle_images SET is_duplicate = is_duplicate IS NOT TRUE WHERE id IN (SELECT public.t_some(30));
UPDATE public.vehicle_images SET is_superseded = is_superseded IS NOT TRUE WHERE id IN (SELECT public.t_some(35));
SELECT public.t_same('marked and unmarked');
UPDATE public.vehicle_images SET user_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc' WHERE id IN (SELECT public.t_some(15));
UPDATE public.vehicle_images SET user_id = NULL WHERE id IN (SELECT public.t_some(5));
SELECT public.t_same('handed over: two people on one car');
UPDATE public.vehicle_images SET taken_at = taken_at - interval '1 year' WHERE id IN (SELECT public.t_some(12));
UPDATE public.vehicle_images SET taken_at = NULL WHERE id IN (SELECT public.t_some(4));
DELETE FROM public.vehicle_images WHERE id IN (SELECT public.t_some(18));
SELECT public.t_same('new dates, deleted');
UPDATE public.vehicles SET deleted_at = now() WHERE id IN (SELECT vehicle_id FROM public.person_filed_photos GROUP BY 1 ORDER BY count(*) DESC LIMIT 1);
SELECT public.t_same('a car removed');
UPDATE public.vehicles SET deleted_at = NULL; UPDATE public.vehicles SET is_public = NOT is_public WHERE id = 'eeeeeeee-0000-4000-8000-000000000001';
SELECT public.t_same('brought back, and one private');
BEGIN; UPDATE public.vehicle_images SET vehicle_id = NULL; ROLLBACK;
DO $$
BEGIN
  ASSERT public.t_list_is_exact(), 'exact after every kind of write and a rolled back one';
  PERFORM setseed(0.42);
  FOR i IN 1..300 LOOP
    UPDATE public.vehicle_images SET vehicle_id = CASE WHEN random() < 0.7 THEN (SELECT id FROM public.vehicles ORDER BY random() LIMIT 1) END,
      is_duplicate = random() < 0.3, is_superseded = CASE WHEN random() < 0.2 THEN true END, user_id = CASE WHEN random() < 0.1 THEN (SELECT id FROM public.bh_people ORDER BY random() LIMIT 1) ELSE user_id END
    WHERE id IN (SELECT id FROM public.vehicle_images ORDER BY random() LIMIT 3);
  END LOOP;
  ASSERT public.t_list_is_exact(), 'exact after 300 random writes';
END $$;
SELECT public.t_same('random writes');

-- The list is what is read, and a write past the trigger is found.
DO $$
DECLARE v_big uuid := (SELECT id FROM public.t_big); v_n bigint; v_then timestamptz;
BEGIN
  FOR i IN 1..20 LOOP PERFORM public.person_filed_photos_check(); END LOOP;  -- the random writes gave photos to people who had none
  SELECT count(*) INTO v_n FROM public._profile_vehicle_evidence_v1(v_big) WHERE signal = 'contribution_photo';
  UPDATE public.person_filed_photos SET counts = false WHERE image_id IN (SELECT image_id FROM public.person_filed_photos WHERE user_id = v_big AND counts AND vehicle_id IN (SELECT id FROM public.vehicles) LIMIT 3);
  ASSERT (SELECT count(*) FROM public._profile_vehicle_evidence_v1(v_big) WHERE signal = 'contribution_photo') = v_n - 3, 'photos come from the list';
  DELETE FROM public.person_filed_photos WHERE image_id IN (SELECT image_id FROM public.person_filed_photos WHERE user_id = v_big LIMIT 2);
  INSERT INTO public.vehicle_images (id, user_id) SELECT ('eeeeeeee-0000-4000-8000-00000000e00' || g)::uuid, v_big FROM generate_series(1, 4) g;  -- filed to no car
  INSERT INTO public.person_filed_photos SELECT ('eeeeeeee-0000-4000-8000-00000000e00' || g)::uuid, v_big, (SELECT min(vehicle_id::text)::uuid FROM public.person_filed_photos WHERE user_id = v_big), now(), true FROM generate_series(1, 4) g;
  UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = v_big;
  SELECT checked_at INTO v_then FROM public.person_filed_photos_builds WHERE user_id = v_big;
  ASSERT public.person_filed_photos_check() BETWEEN 7 AND 9, 'repaired: three marked, two missing, four filed to no car';
  ASSERT public.t_list_is_exact() AND (SELECT repaired BETWEEN 7 AND 9 AND checked_at > v_then AND built_at < checked_at FROM public.person_filed_photos_builds WHERE user_id = v_big), 'and it says so';
END $$;
SELECT public.t_same('repaired');

-- A write in progress: the comparison leaves the person to the next run and changes nothing.
CREATE EXTENSION dblink;
SELECT dblink_connect('w', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = (SELECT id FROM public.t_big);
SELECT dblink_exec('w', 'BEGIN'), dblink_exec('w', 'UPDATE public.vehicle_images SET vehicle_id = ''eeeeeeee-0000-4000-8000-000000000001'', is_duplicate = false WHERE id = (SELECT public.t_some(1, false))');
SELECT public.person_filed_photos_check() AS stepped_aside \gset
DO $$ BEGIN ASSERT (SELECT checked_at < now() - interval '20 hours' FROM public.person_filed_photos_builds WHERE user_id = (SELECT id FROM public.t_big)), 'still due'; END $$;
SELECT dblink_exec('w', 'COMMIT'), public.person_filed_photos_check(), dblink_disconnect('w');
DO $$ BEGIN
  ASSERT public.t_list_is_exact(), 'exact after both';
  ASSERT (SELECT repaired = 0 AND checked_at > now() - interval '1 hour' FROM public.person_filed_photos_builds WHERE user_id = (SELECT id FROM public.t_big)), 'compared, nothing to repair';
END $$;

-- An upload meets a comparison that holds the lock: it waits, and both finish. The comparison's connection keeps the lock 0.7 s longer.
SELECT dblink_connect('w', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user)), dblink_connect('r', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = (SELECT id FROM public.t_big);
SELECT dblink_exec('w', 'BEGIN');
SELECT * FROM dblink('w', 'SELECT public.person_filed_photos_check()') AS t(repaired int);
SELECT dblink_send_query('r', format('INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at) VALUES (%L, ''eeeeeeee-0000-4000-8000-000000000001'', now())', (SELECT id FROM public.t_big)));
SELECT pg_sleep(0.7);
DO $$ BEGIN ASSERT dblink_is_busy('r') = 1, 'the upload waits for the comparison'; END $$;
SELECT clock_timestamp() AS let_go \gset
SELECT dblink_exec('w', 'COMMIT');
SELECT * FROM dblink_get_result('r') AS t(done text);
SELECT round(extract(epoch FROM clock_timestamp() - :'let_go'::timestamptz) * 1000, 1) AS ms \gset
\echo upload done :ms ms after the comparison
SELECT dblink_disconnect('w'), dblink_disconnect('r');
DO $$ BEGIN ASSERT public.t_list_is_exact(), 'both finished and the upload is on the list'; END $$;

-- The list cannot take a row: the upload stands, the miss is noted, the answer is right, and the next runs compare again.
ALTER TABLE public.person_filed_photos ADD CONSTRAINT t_refuse CHECK (observed_at <> '1900-01-01') NOT VALID;
SET client_min_messages = error;
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) SELECT 'eeeeeeee-0000-4000-8000-00000000f001', id, 'eeeeeeee-0000-4000-8000-000000000001', '1900-01-01' FROM public.t_big;
UPDATE public.vehicle_images SET taken_at = '1900-01-01' WHERE id IN (SELECT i.id FROM public.vehicle_images i WHERE i.user_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc' AND i.vehicle_id IS NOT NULL LIMIT 1);
RESET client_min_messages;
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM public.vehicle_images WHERE id = 'eeeeeeee-0000-4000-8000-00000000f001'), 'the upload stands';
  ASSERT (SELECT count(DISTINCT user_id) FROM public.person_filed_photos_missed WHERE reason = '23514') = 2, 'both misses are noted';
END $$;
SELECT public.t_same('a miss on both lists');
ALTER TABLE public.person_filed_photos DROP CONSTRAINT t_refuse;
SELECT public.person_filed_photos_check();
SELECT public.person_filed_photos_check();
DO $$ BEGIN ASSERT public.t_list_is_exact() AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed), 'compared again'; END $$;

-- The likeliest error: an upload whose own lock_timeout ends while a comparison is under way. It must not wait, and the comparison, which ends
-- after it and without its photo, must not make the list look whole.
SELECT dblink_connect('w', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user)), dblink_connect('r', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = (SELECT id FROM public.t_big);
SELECT dblink_exec('w', 'BEGIN');
SELECT * FROM dblink('w', 'SELECT public.person_filed_photos_check()') AS t(repaired int);
SELECT dblink_exec('r', 'SET lock_timeout = ''100ms'''), dblink_exec('r', 'SET client_min_messages = error');
SELECT dblink_exec('r', format('INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) VALUES (''eeeeeeee-0000-4000-8000-00000000f002'', %L, ''eeeeeeee-0000-4000-8000-000000000001'', now())', (SELECT id FROM public.t_big)));
SELECT dblink_exec('w', 'COMMIT');
SELECT dblink_disconnect('w'), dblink_disconnect('r');
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM public.vehicle_images WHERE id = 'eeeeeeee-0000-4000-8000-00000000f002'), 'the upload stands';
  ASSERT NOT EXISTS (SELECT 1 FROM public.person_filed_photos WHERE image_id = 'eeeeeeee-0000-4000-8000-00000000f002'), 'the comparison did not see it';
  ASSERT (SELECT checked_at > now() - interval '1 hour' FROM public.person_filed_photos_builds WHERE user_id = (SELECT id FROM public.t_big)), 'and says it is fresh';
  ASSERT EXISTS (SELECT 1 FROM public.person_filed_photos_missed WHERE user_id = (SELECT id FROM public.t_big) AND reason = '55P03'), 'the miss outlives it';
END $$;
SELECT public.t_same('missed during a comparison');
SELECT public.person_filed_photos_check();
DO $$ BEGIN ASSERT public.t_list_is_exact() AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed), 'whole again'; END $$;

-- A photo deleted during a comparison: the key takes it off the list at once, the delete then waits for the comparison, and neither stops the other.
SELECT dblink_connect('w', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user)), dblink_connect('r', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
SELECT dblink_exec('r', 'BEGIN');
UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = (SELECT id FROM public.t_big);
SELECT dblink_exec('w', 'BEGIN');
SELECT * FROM dblink('w', format('SELECT 1 FROM pg_advisory_xact_lock(hashtextextended(''person_filed_photos:%s'', 0))', (SELECT id FROM public.t_big))) AS t(x int);
SELECT dblink_send_query('r', 'DELETE FROM public.vehicle_images WHERE id = ''eeeeeeee-0000-4000-8000-00000000f002''');
SELECT pg_sleep(0.3);
DO $$ BEGIN ASSERT dblink_is_busy('r') = 1, 'the delete waits'; END $$;
SELECT * FROM dblink('w', 'SELECT public.person_filed_photos_check()') AS t(repaired int);
SELECT dblink_exec('w', 'COMMIT');
SELECT * FROM dblink_get_result('r') AS t(done text);
SELECT * FROM dblink_get_result('r') AS t(done text);
SELECT dblink_exec('r', 'COMMIT');
SELECT dblink_disconnect('w'), dblink_disconnect('r');
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.vehicle_images WHERE id = 'eeeeeeee-0000-4000-8000-00000000f002'), 'the photo is gone';
  ASSERT public.t_list_is_exact() AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed), 'the list is right and missed nothing';
END $$;

-- A delete that does not wait: a photo goes while a comparison is under way, with 100 ms of patience. The list does not hold it up.
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) SELECT 'eeeeeeee-0000-4000-8000-00000000f003', id, 'eeeeeeee-0000-4000-8000-000000000001', now() FROM public.t_big;
SELECT dblink_connect('w', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user)), dblink_connect('r', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.person_filed_photos_builds SET checked_at = now() - interval '21 hours' WHERE user_id = (SELECT id FROM public.t_big);
SELECT dblink_exec('w', 'BEGIN');
SELECT * FROM dblink('w', 'SELECT public.person_filed_photos_check()') AS t(repaired int);
SELECT dblink_exec('r', 'SET lock_timeout = ''100ms'''), dblink_exec('r', 'SET client_min_messages = error');
SELECT dblink_exec('r', 'DELETE FROM public.vehicle_images WHERE id = ''eeeeeeee-0000-4000-8000-00000000f003''');
SELECT dblink_exec('w', 'COMMIT');
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.vehicle_images WHERE id = 'eeeeeeee-0000-4000-8000-00000000f003') AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos WHERE image_id = 'eeeeeeee-0000-4000-8000-00000000f003'), 'gone from both';
END $$;
SELECT public.t_same('deleted during a comparison');

-- Two uploads to one car at once, by one person and by two: the second does not wait for the first.
SELECT public.person_filed_photos_check();  -- the delete above was noted
SELECT dblink_exec('w', 'BEGIN'), dblink_exec('r', 'BEGIN');
SELECT dblink_exec('w', format('INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) VALUES (''eeeeeeee-0000-4000-8000-00000000f004'', %L, ''eeeeeeee-0000-4000-8000-000000000001'', now())', (SELECT id FROM public.t_big)));
SELECT dblink_exec('r', format('INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) VALUES (''eeeeeeee-0000-4000-8000-00000000f005'', %L, ''eeeeeeee-0000-4000-8000-000000000001'', now())', (SELECT id FROM public.t_big)));
SELECT dblink_exec('r', 'INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) VALUES (''eeeeeeee-0000-4000-8000-00000000f006'', ''cccccccc-cccc-4ccc-8ccc-cccccccccccc'', ''eeeeeeee-0000-4000-8000-000000000001'', now())');
SELECT dblink_exec('r', 'COMMIT'), dblink_exec('w', 'COMMIT');
SELECT dblink_disconnect('w'), dblink_disconnect('r');
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM public.person_filed_photos WHERE image_id::text LIKE 'eeeeeeee-0000-4000-8000-00000000f00_') >= 3
     AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed), 'all three on the list, none missed';
  ASSERT public.t_list_is_exact(), 'exact after both';
END $$;

-- A key that fails: a photo of a car that is not there, as old rows of vehicle_images can have. The upload stands, and the next comparison leaves it out.
SET client_min_messages = error;
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, taken_at) SELECT 'eeeeeeee-0000-4000-8000-00000000f007', id, 'eeeeeeee-0000-4000-8000-0000000000ff', now() FROM public.t_big;
RESET client_min_messages;
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM public.vehicle_images WHERE id = 'eeeeeeee-0000-4000-8000-00000000f007') AND (SELECT array_agg(reason) FROM public.person_filed_photos_missed) = ARRAY['23503'], 'the upload stands, the key is the reason';
END $$;
SELECT public.t_same('a photo of no car');
SELECT public.person_filed_photos_check();
DO $$ BEGIN ASSERT public.t_list_is_exact() AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed), 'left out, and the list is whole'; END $$;
SELECT public.t_same('a photo of no car, compared');

-- 500 filed photos in one statement, and one.
DO $$
DECLARE v_big uuid := (SELECT id FROM public.t_big); v_t timestamptz; v_ms numeric[] := '{}'; v_n int;
BEGIN
  FOREACH v_n IN ARRAY ARRAY[500, 1] LOOP
    v_t := clock_timestamp();
    INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at) SELECT v_big, 'eeeeeeee-0000-4000-8000-000000000001', now() - g * interval '1 minute' FROM generate_series(1, v_n) g;
    v_ms := v_ms || round(extract(epoch FROM clock_timestamp() - v_t)::numeric * 1000, 1);
    v_t := clock_timestamp();
    UPDATE public.vehicle_images SET vehicle_id = (SELECT min(id::text)::uuid FROM public.vehicles)
     WHERE id IN (SELECT id FROM public.vehicle_images WHERE user_id = v_big AND vehicle_id = 'eeeeeeee-0000-4000-8000-000000000001' LIMIT v_n);
    v_ms := v_ms || round(extract(epoch FROM clock_timestamp() - v_t)::numeric * 1000, 1);
  END LOOP;
  ASSERT public.t_list_is_exact(), 'all of them are on the list';
  ASSERT v_ms[1] < 5000 AND v_ms[2] < 5000, 'in good time';
  RAISE NOTICE 'TIMES 500 filed % ms, 500 refiled % ms, 1 filed % ms, 1 refiled % ms', v_ms[1], v_ms[2], v_ms[3], v_ms[4];
END $$;

-- 200 uploads of one photo each in one transaction.
DO $$
DECLARE v_big uuid := (SELECT id FROM public.t_big); v_t timestamptz := clock_timestamp(); v_ms numeric;
BEGIN
  FOR i IN 1..200 LOOP
    INSERT INTO public.vehicle_images (user_id, vehicle_id, taken_at) VALUES (v_big, 'eeeeeeee-0000-4000-8000-000000000001', now());
  END LOOP;
  v_ms := round(extract(epoch FROM clock_timestamp() - v_t)::numeric * 1000, 1);
  ASSERT public.t_list_is_exact() AND v_ms < 5000, 'all 200 are on the list';
  RAISE NOTICE 'TIMES 200 one-photo statements in one transaction % ms', v_ms;
END $$;

-- Keyed: nothing on the list without its photo and its car.
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM pg_constraint WHERE conrelid = 'public.person_filed_photos'::regclass AND contype = 'f' AND convalidated AND confdeltype = 'c') = 2, 'two keys';
END $$;

-- Who may read it.
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated;
SELECT set_config('test.auth_uid', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', false);
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT (SELECT count(*) > 0 AND bool_and(user_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc') FROM public.person_filed_photos), 'a person reads their own rows';
  ASSERT (SELECT count(*) FROM public.person_filed_photos_builds) = 1, 'and their own date';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT has_table_privilege('anon', 'public.person_filed_photos', 'SELECT') AND NOT has_table_privilege('anon', 'public.person_filed_photos_builds', 'SELECT')
     AND NOT has_table_privilege('anon', 'public.person_filed_photos_missed', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.person_filed_photos_missed', 'SELECT')
     AND NOT has_table_privilege('authenticated', 'public.person_filed_photos', 'INSERT, UPDATE, DELETE'), 'a visitor none, and nobody writes';
  ASSERT NOT has_function_privilege('authenticated', 'public.person_filed_photos_check()', 'EXECUTE') AND NOT has_function_privilege('anon', 'public._profile_vehicle_evidence_v1(uuid,uuid)', 'EXECUTE')
     AND has_function_privilege('anon', 'public.profile_vehicle_relationships_read_v1(uuid)', 'EXECUTE'), 'functions as before';
END $$;

\ir revert_20261231005430_person_filed_photos.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public._profile_vehicle_evidence_v1(uuid,uuid)'::regprocedure) = 'a91c14b209e8b806e2ba2c838b4659ec'
     AND (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.profile_vehicle_relationships_read_v1(uuid)'::regprocedure) = '16574a20eeb325c84a27d518e93dc1e8'
     AND (SELECT md5(prosrc) FROM pg_proc WHERE proname = 'track_user_image_counts') = 'dc5fdaa2ff65f79a1ec34c9afbc509ed', 'the three bodies are back';
  ASSERT to_regclass('public.person_filed_photos') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job), 'the list and the job are gone';
END $$;
UPDATE public.vehicle_images SET vehicle_id = NULL WHERE id IN (SELECT public.t_some(1));

CREATE OR REPLACE FUNCTION public.track_user_image_counts() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RETURN NULL; END';
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20261231005430_person_filed_photos.sql
COMMIT;
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT to_regclass('public.person_filed_photos') IS NULL, 'a changed body is refused'; END $$;
