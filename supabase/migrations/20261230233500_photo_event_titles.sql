-- A photo that lands on a car leaves the title of what happened to the car that day alone.
--
-- WHY. auto_group_photos_into_events() (before each new row of vehicle_images) files a photo under an event of the same car and day, takes whichever comes first and
-- writes "N photos from <day>" over its title. When that is a receipt, a service or an auction, what it was called is gone: 605 events, counted on 2026-12-30 over
-- the whole of timeline_events, the last one in July. What those said is not stored anywhere else, so they stay as they are.
-- WHAT. The day's own photo row (pending_analysis) comes first, then the oldest event of that day. Only the photo row gets a title from its photos. The photo is
-- linked, listed and counted as before.
-- Contract: supabase/sql/test_photo_event_titles.sql. Undo: supabase/rollbacks/20261230233500_photo_event_titles_down.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE d text := pg_get_functiondef('public.auto_group_photos_into_events()'::regprocedure); x record;
BEGIN
  FOR x IN SELECT * FROM (VALUES
      ('where vehicle_id = NEW.vehicle_id and event_date = photo_date limit 1;',
       E'where vehicle_id = NEW.vehicle_id and event_date = photo_date\n     order by (event_type = ''pending_analysis'') desc, created_at, id limit 1;'),
      ('title = (existing_count + 1) || '' photos from '' || to_char(photo_date, ''Mon DD, YYYY'')',
       'title = case when event_type = ''pending_analysis'' then (existing_count + 1) || '' photos from '' || to_char(photo_date, ''Mon DD, YYYY'') else title end')) AS w (was, now_is)
  LOOP
    CONTINUE WHEN strpos(d, x.now_is) > 0;
    IF length(d) - length(replace(d, x.was, '')) <> length(x.was) THEN
      RAISE EXCEPTION 'auto_group_photos_into_events is not the body this migration was built on: % is not in it once', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $patch$;
COMMIT;
