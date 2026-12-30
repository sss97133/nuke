-- Contract: 20261230233500 photo_event_titles, on the live body of the trigger function. Empty disposable PG17 only.
--   * a photo on the day of a real event: the photo is linked, listed and counted there, and the event keeps its title;
--   * where the day has a photo row as well, the photo goes there, whichever is older, and the real event is not touched at all;
--   * a photo row counts its photos in its title as before; so does one without a car; a day with nothing gets its photo row; a sensitive photo gets none;
--   * run twice changes nothing; another body stops it; the undo gives the live body back to the letter.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.timeline_events') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database'; END IF; END $$;
SET statement_timeout = '60s';
SET timezone = 'UTC';
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.timeline_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, event_type text, source text, event_date date,
  title text, description text, image_urls text[], metadata jsonb, created_at timestamptz NOT NULL DEFAULT clock_timestamp());
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, image_url text, taken_at timestamptz,
  is_sensitive boolean, ai_scan_metadata jsonb, exif_data jsonb, timeline_event_id uuid REFERENCES public.timeline_events (id));
\ir helpers/auto_group_photos_into_events_live_20261230.sql
CREATE TRIGGER trg_auto_group_photos BEFORE INSERT ON public.vehicle_images FOR EACH ROW EXECUTE FUNCTION public.auto_group_photos_into_events();
CREATE FUNCTION public.fx_body() RETURNS text LANGUAGE sql AS $$ SELECT md5(prosrc) FROM pg_proc WHERE proname = 'auto_group_photos_into_events' $$;
CREATE FUNCTION public.fx_ok(p_label text, p_ok boolean, p_saw text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: % %', p_label, p_saw; END IF; END $$;
SELECT public.fx_ok('the live body', public.fx_body() = '1468621f9543bcb7359ee11790894a5a', public.fx_body());

INSERT INTO public.vehicles VALUES ('c0000000-0000-0000-0000-000000000001');
CREATE FUNCTION public.fx_photo(p_url text, p_at timestamptz, p_car boolean DEFAULT true, p_sensitive boolean DEFAULT false) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images (vehicle_id, user_id, image_url, taken_at, is_sensitive)
  VALUES (CASE WHEN p_car THEN 'c0000000-0000-0000-0000-000000000001'::uuid END, 'a0000000-0000-0000-0000-000000000001', p_url, p_at, p_sensitive) $$;
CREATE FUNCTION public.fx_day(p_day date) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(format('%s: %s [%s] linked %s', e.event_type, e.title, array_to_string(e.image_urls, ' '), (SELECT count(*) FROM public.vehicle_images i WHERE i.timeline_event_id = e.id)), ' | '
                             ORDER BY e.created_at, e.id), '-') FROM public.timeline_events e WHERE e.event_date = p_day $$;
CREATE FUNCTION public.fx_event(p_type text, p_title text, p_day date) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.timeline_events (vehicle_id, event_type, source, event_date, title, image_urls) VALUES ('c0000000-0000-0000-0000-000000000001', p_type, 'receipt', p_day, p_title, ARRAY['paper']) $$;

-- as it was: the receipt loses its name
SELECT public.fx_event('service', 'Brake fluid flush', '2026-03-01');
SELECT public.fx_photo('p1', '2026-03-01 15:00Z');
SELECT public.fx_ok('before', public.fx_day('2026-03-01') = 'service: 2 photos from Mar 01, 2026 [paper p1] linked 1', public.fx_day('2026-03-01'));

\ir ../migrations/20261230233500_photo_event_titles.sql
CREATE TABLE public.fx_once AS SELECT public.fx_body() AS m;
\ir ../migrations/20261230233500_photo_event_titles.sql
SELECT public.fx_ok('a second run changes nothing', (SELECT m FROM public.fx_once) = public.fx_body());

SELECT public.fx_event('service', 'Oil change', '2026-03-02');
SELECT public.fx_photo('p2', '2026-03-02 15:00Z');
SELECT public.fx_photo('p3', '2026-03-02 16:00Z');
SELECT public.fx_ok('a real event keeps its title, with its photos', public.fx_day('2026-03-02') = 'service: Oil change [paper p2 p3] linked 2', public.fx_day('2026-03-02'));
SELECT public.fx_ok('and counts them', (SELECT metadata->>'photo_count' FROM public.timeline_events WHERE title = 'Oil change') = '3');

SELECT public.fx_event('pending_analysis', '1 photo from Mar 03, 2026', '2026-03-03');
SELECT public.fx_event('service', 'New tires', '2026-03-03');
SELECT public.fx_photo('p4', '2026-03-03 15:00Z');
SELECT public.fx_ok('the photo row comes first', public.fx_day('2026-03-03') = 'pending_analysis: 2 photos from Mar 03, 2026 [paper p4] linked 1 | service: New tires [paper] linked 0', public.fx_day('2026-03-03'));
SELECT public.fx_event('service', 'Alignment', '2026-03-04');
SELECT public.fx_event('pending_analysis', '1 photo from Mar 04, 2026', '2026-03-04');
SELECT public.fx_photo('p5', '2026-03-04 15:00Z');
SELECT public.fx_ok('also where it is the younger one', public.fx_day('2026-03-04') = 'service: Alignment [paper] linked 0 | pending_analysis: 2 photos from Mar 04, 2026 [paper p5] linked 1', public.fx_day('2026-03-04'));
-- two real events, the older one stored last, so that reading in the order of the table gives the other
SELECT public.fx_event('repair', 'Second', '2026-03-05');
SELECT public.fx_event('service', 'First', '2026-03-05');
UPDATE public.timeline_events SET created_at = created_at - interval '1 hour' WHERE title = 'First';
SELECT public.fx_photo('p6', '2026-03-05 15:00Z');
SELECT public.fx_ok('of two real events the oldest', public.fx_day('2026-03-05') = 'service: First [paper p6] linked 1 | repair: Second [paper] linked 0', public.fx_day('2026-03-05'));

SELECT public.fx_photo('p7', '2026-03-06 15:00Z');
SELECT public.fx_photo('p8', '2026-03-06 16:00Z');
SELECT public.fx_ok('a day with nothing gets its photo row, which counts', public.fx_day('2026-03-06') = 'pending_analysis: 2 photos from Mar 06, 2026 [p7 p8] linked 2', public.fx_day('2026-03-06'));
SELECT public.fx_photo('p9', '2026-03-07 15:00Z', false);
SELECT public.fx_photo('p10', '2026-03-07 15:10Z', false);
SELECT public.fx_ok('photos of no car yet, as before', public.fx_day('2026-03-07') = 'pending_analysis: 2 photos from Mar 07, 2026 [p9 p10] linked 2', public.fx_day('2026-03-07'));
SELECT public.fx_photo('p11', '2026-03-08 15:00Z', true, true);
SELECT public.fx_ok('a sensitive photo makes no row', public.fx_day('2026-03-08') = '-', public.fx_day('2026-03-08'));

\ir ../rollbacks/20261230233500_photo_event_titles_down.sql
SELECT public.fx_ok('undone, to the letter', public.fx_body() = '1468621f9543bcb7359ee11790894a5a', public.fx_body());
-- another body: it stops and changes nothing
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.auto_group_photos_into_events()'::regprocedure), 'and event_date = photo_date limit 1', 'and event_date = photo_date limit 2'); END $$;
CREATE TABLE public.fx_other AS SELECT public.fx_body() AS m;
\set said `"$DB_CONTRACT_PSQL" -X -v ON_ERROR_STOP=1 -d :'DBNAME' -f supabase/migrations/20261230233500_photo_event_titles.sql 2>&1 | grep ERROR`
SELECT public.fx_ok('another body stops it', :'said' ~ 'is not the body this migration was built on' AND public.fx_body() = (SELECT m FROM public.fx_other), :'said');
SELECT 'photo_event_titles: ok';
