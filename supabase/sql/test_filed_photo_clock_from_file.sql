-- Contract: 20261231235930. A filed photo, or one that has a clock, takes the time its own file states with a zone.
-- Disposable database only; every photo and time here is made up.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
SET timezone = 'UTC';
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_filed_photo_clock%' THEN RAISE EXCEPTION 'refusing: not a disposable contract database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(what text, is_so boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF is_so IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
CREATE FUNCTION pg_temp.i(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_personal');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text, exif_data jsonb, taken_at timestamptz, is_sensitive boolean,
  vision_gate_status public.vision_gate_status);
CREATE FUNCTION public.capture_set_photo_sources() RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT ARRAY['iphoto'] $$;
CREATE OR REPLACE FUNCTION public.capture_set_photo_admits(p_source text, p_vehicle_id uuid, p_exif jsonb)
 RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $function$
  SELECT p_source = ANY (public.capture_set_photo_sources())
      OR (p_vehicle_id IS NULL
          AND (p_source = ANY (ARRAY['user_upload', 'owner_upload', 'drop-folder']) OR p_source LIKE 'direct\_pull\_%')
          AND coalesce(p_exif ? 'DateTimeOriginal', false))
$function$;
\i supabase/migrations/20261113121000_capture_clock_backfill.sql
\i supabase/migrations/20261115121000_capture_clock_backfill_exif_dto_without_make.sql

CREATE FUNCTION pg_temp.photo(n int, car int, src text, taken timestamptz, exif jsonb DEFAULT '{}', sensitive boolean DEFAULT false, gate text DEFAULT 'approved')
RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images VALUES (pg_temp.i(n), CASE WHEN car > 0 THEN pg_temp.i(9000 + car) END, src, exif, taken, sensitive, gate::public.vision_gate_status) $$;
-- one call of the writer: its status, or the reason it refused
CREATE FUNCTION pg_temp.put(photo int, clock timestamptz, dto text, zone text DEFAULT NULL, set_it boolean DEFAULT true, run int DEFAULT 1, src text DEFAULT 'file_exif', signed int DEFAULT NULL)
RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  RETURN public.capture_clock_backfill_apply(pg_temp.i(run), pg_temp.i(photo), clock, jsonb_strip_nulls(jsonb_build_object('DateTimeOriginal', dto,
    'OffsetTimeOriginal', zone, 'Model', 'Camera')) || jsonb_build_object('capture_clock', jsonb_build_object('source', src, 'run_id', pg_temp.i(coalesce(signed, run)), 'producer', 'contract')), set_it) ->> 'status';
EXCEPTION WHEN raise_exception THEN RETURN 'refused:' || split_part(SQLERRM, ':', 2);
END $$;
CREATE FUNCTION pg_temp.at(photo int) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(taken_at::text, 'none') FROM public.vehicle_images WHERE id = pg_temp.i(photo) $$;
CREATE FUNCTION pg_temp.logged(photo int) RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.capture_clock_backfill_log WHERE image_id = pg_temp.i(photo) $$;

INSERT INTO public.vehicles VALUES (pg_temp.i(9001));
SELECT pg_temp.photo(1, 1, 'user_upload', '2021-03-02 18:00Z', '{"width": 1}'), pg_temp.photo(2, 1, 'iphoto', '2020-01-15 10:00Z', '{"DateTimeOriginal": "2020:01:15 10:00:00"}'),
       pg_temp.photo(3, 1, 'user_upload', '2021-03-02 18:00Z'), pg_temp.photo(4, 1, 'user_upload', '2021-03-02 18:00Z'), pg_temp.photo(5, 1, 'iphoto', '2020-01-15 18:01:59Z'),
       pg_temp.photo(6, 1, 'user_upload', '2021-03-02 18:00Z', '{}', true), pg_temp.photo(7, 1, 'user_upload', '2021-03-02 18:00Z', '{}', false, 'rejected_personal'),
       pg_temp.photo(8, 0, 'user_upload', '2021-03-02 18:00Z', '{}', true), pg_temp.photo(9, 0, 'user_upload', '2021-03-02 18:00Z', '{}', false, 'rejected_personal'),
       pg_temp.photo(10, 1, 'listing_page', '2021-03-02 18:00Z'), pg_temp.photo(11, 1, 'user_upload', '2021-03-02 18:00Z'), pg_temp.photo(12, 1, 'user_upload', '2021-03-02 18:00Z'),
       pg_temp.photo(13, 1, 'hd_archive', NULL, NULL), pg_temp.photo(14, 0, 'user_upload', '2021-03-02 18:00Z', NULL), pg_temp.photo(15, 0, 'drop-folder', '2021-03-02 18:00Z'),
       pg_temp.photo(16, 0, 'user_upload', '2020-01-15 10:00Z', '{"DateTimeOriginal": "2020:01:15 10:00:00"}'), pg_temp.photo(17, 0, 'iphoto', '2021-03-02 18:00Z'),
       pg_temp.photo(18, 1, 'user_upload', '2021-03-02 18:00Z', '{}', NULL, NULL), pg_temp.photo(19, 1, 'user_upload', '2021-03-02 18:00Z');
CREATE TEMP TABLE before AS SELECT * FROM public.vehicle_images;
SELECT pg_temp.ok('before: a filed photo kept its wrong time', pg_temp.put(1, '2019-05-07 21:30Z', '2019:05:07 14:30:00', '-07:00') = 'skipped_not_eligible');
\i supabase/migrations/20261231235930_filed_photo_clock_from_file.sql
SET client_min_messages = notice;

-- what is corrected
SELECT pg_temp.ok('a filed photo dated by its upload takes the time its file states, to the fraction', pg_temp.put(1, '2019-05-07 21:30:00.25Z', '2019:05:07 14:30:00', '-07:00') = 'written' AND pg_temp.at(1) = '2019-05-07 21:30:00.25+00');
SELECT pg_temp.ok('what the row held stays, and it names the run', (SELECT exif_data ->> 'width' = '1' AND exif_data ->> 'OffsetTimeOriginal' = '-07:00' AND exif_data ->> 'DateTimeOriginal' = '2019:05:07 14:30:00'
  AND exif_data -> 'capture_clock' ->> 'run_id' = pg_temp.i(1)::text AND exif_data -> 'capture_clock' ? 'at' FROM public.vehicle_images WHERE id = pg_temp.i(1)));
SELECT pg_temp.ok('the log holds what was there', (SELECT prior_taken_at = '2021-03-02 18:00Z' AND prior_exif = '{"width": 1}' AND new_clock = '2019-05-07 21:30:00.25Z' AND set_taken_at FROM public.capture_clock_backfill_log WHERE image_id = pg_temp.i(1)));
SELECT pg_temp.ok('a local time stored as UTC becomes the instant', pg_temp.put(2, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'written' AND pg_temp.at(2) = '2020-01-15 18:00:00+00');
SELECT pg_temp.ok('a filed photo with no time takes one', pg_temp.put(13, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'written' AND pg_temp.at(13) = '2020-01-15 18:00:00+00');
SELECT pg_temp.ok('a photo nobody has looked at yet is corrected like any other', pg_temp.put(18, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'written');
SELECT pg_temp.ok('an unfiled photo with a wrong clock is corrected too', pg_temp.put(16, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'written' AND pg_temp.at(16) = '2020-01-15 18:00:00+00');

-- what is not
SELECT pg_temp.ok('no zone in the file: a filed photo stays as it is, and so does one with a clock', pg_temp.put(3, '2020-01-15 18:00Z', '2020:01:15 10:00:00') = 'skipped_not_eligible'
  AND pg_temp.put(3, '2020-01-15 18:00Z', '2020:01:15 10:00:00', 'PST') = 'skipped_not_eligible' AND pg_temp.put(16, '2020-01-16 18:00Z', '2020:01:16 10:00:00', NULL, true, 2) = 'skipped_not_eligible');
SELECT pg_temp.ok('a clock that is not the one the file states is refused, a second early, a second late or seven hours off', (SELECT bool_and(pg_temp.put(4, c, '2020:01:15 10:00:00', '-08:00') = 'refused: the clock is not the one the file states')
  FROM unnest(ARRAY['2020-01-15 17:59:59Z', '2020-01-15 18:00:01Z', '2020-01-15 10:00:00Z']::timestamptz[]) c));
SELECT pg_temp.ok('that holds for an unfiled photo as well', pg_temp.put(15, '2020-01-15 10:00Z', '2020:01:15 10:00:00', '-08:00') = 'refused: the clock is not the one the file states');
SELECT pg_temp.ok('within two minutes it is right already', pg_temp.put(5, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'already_right' AND pg_temp.put(1, '2019-05-07 21:30Z', '2019:05:07 14:30:00', '-07:00') = 'already_right');
SELECT pg_temp.ok('a sensitive or a personal photo is never touched, filed or not', (SELECT bool_and(pg_temp.put(n, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'skipped_not_eligible') FROM generate_series(6, 9) n));
SELECT pg_temp.ok('nor one from a page', pg_temp.put(10, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'skipped_not_eligible');
SELECT pg_temp.ok('a file dated after today is not believed', pg_temp.put(11, date_trunc('second', now()) + interval '2 days', to_char(now() + interval '2 days', 'YYYY:MM:DD HH24:MI:SS'), '+00:00') = 'skipped_not_eligible');
SELECT pg_temp.ok('a filed photo is not touched when its time is not to change', pg_temp.put(12, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00', false) = 'skipped_not_eligible' AND pg_temp.put(12, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00', NULL) = 'skipped_not_eligible');
SELECT pg_temp.ok('a photo that is not there', pg_temp.put(99, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'missing');
SELECT pg_temp.ok('nothing of these was changed or logged', NOT EXISTS (SELECT 1 FROM public.vehicle_images v JOIN before b USING (id) WHERE v IS DISTINCT FROM b AND v.id NOT IN (SELECT pg_temp.i(n) FROM unnest(ARRAY[1, 2, 13, 16, 18]) n))
  AND (SELECT array_agg(image_id ORDER BY image_id) = (SELECT array_agg(pg_temp.i(n) ORDER BY n) FROM unnest(ARRAY[1, 2, 13, 16, 18]) n) FROM public.capture_clock_backfill_log));

-- the unfiled photo without a clock, as before
SELECT pg_temp.ok('an unfiled photo without a clock takes the time without a zone', pg_temp.put(14, '2020-01-15 18:00Z', '2020:01:15 10:00:00') = 'written' AND pg_temp.at(14) = '2020-01-15 18:00:00+00');
SELECT pg_temp.ok('or only the file''s values', pg_temp.put(15, '2020-01-15 18:00Z', '2020:01:15 10:00:00', NULL, false) = 'written' AND pg_temp.at(15) = '2021-03-02 18:00:00+00');
SELECT pg_temp.ok('an unfiled photo of the phone''s own library is not written', pg_temp.put(17, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'skipped_not_eligible');
SELECT pg_temp.ok('a guess, a page''s date, no date or another run''s name is refused', pg_temp.put(19, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00', src => 'guess') = 'refused: bad arguments'
  AND pg_temp.put(19, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00', src => 'file_xmp') = 'refused: bad arguments' AND pg_temp.put(19, '2020-01-15 18:00Z', NULL, '-08:00') = 'refused: bad arguments'
  AND pg_temp.put(19, NULL, '2020:01:15 10:00:00', '-08:00') = 'refused: bad arguments' AND pg_temp.put(19, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00', signed => 7) = 'refused: bad arguments');

-- the undo
UPDATE public.vehicle_images SET exif_data = jsonb_set(exif_data, '{capture_clock,run_id}', to_jsonb(pg_temp.i(3)::text)) WHERE id = pg_temp.i(2);
SELECT pg_temp.ok('the undo counts first', public.capture_clock_backfill_revert(pg_temp.i(1), true) @> '{"restorable": 6, "changed_since_skipped": 1}' AND pg_temp.at(1) = '2019-05-07 21:30:00.25+00');
SELECT public.capture_clock_backfill_revert(pg_temp.i(1), false);
SELECT pg_temp.ok('then every row is what it was, but for the one another run has changed since', (SELECT array_agg(v.id) = ARRAY[pg_temp.i(2)] FROM public.vehicle_images v JOIN before b USING (id) WHERE v IS DISTINCT FROM b));

SELECT pg_temp.ok('only the server may call it, with the caller''s rights', (SELECT NOT p.prosecdef AND p.proconfig = ARRAY['search_path=public'] AND has_function_privilege('service_role', p.oid, 'execute')
  AND NOT has_function_privilege('anon', p.oid, 'execute') AND NOT has_function_privilege('authenticated', p.oid, 'execute') AND obj_description(p.oid) IS NOT NULL
  FROM pg_proc p WHERE p.oid = 'public.capture_clock_backfill_apply(uuid,uuid,timestamptz,jsonb,boolean)'::regprocedure));

SET client_min_messages = warning;
\i supabase/rollbacks/20261231235930_filed_photo_clock_from_file_down.sql
SET client_min_messages = notice;
SELECT pg_temp.ok('the down file puts the earlier writer back word for word', (SELECT md5(prosrc) = '7262c119ceb49585bd6ca99d4e3bc95d' AND obj_description(oid) IS NULL AND NOT has_function_privilege('anon', oid, 'execute')
  FROM pg_proc WHERE oid = 'public.capture_clock_backfill_apply(uuid,uuid,timestamptz,jsonb,boolean)'::regprocedure) AND pg_temp.put(4, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'skipped_not_eligible');

CREATE OR REPLACE FUNCTION public.capture_clock_backfill_apply(p_run uuid, p_image uuid, p_clock timestamptz, p_keys jsonb, p_set_taken_at boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public AS $$ BEGIN RETURN '{"status": "someone changed it"}'; END $$;
SET client_min_messages = error;
\set ON_ERROR_STOP off
\i supabase/migrations/20261231235930_filed_photo_clock_from_file.sql
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SELECT pg_temp.ok('the migration does not write over a writer it was not made from', pg_temp.put(4, '2020-01-15 18:00Z', '2020:01:15 10:00:00', '-08:00') = 'someone changed it');
