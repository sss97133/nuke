-- Undo of 20261230233500_photo_event_titles.sql: the body as it was, to the letter.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE d text := pg_get_functiondef('public.auto_group_photos_into_events()'::regprocedure); x record;
BEGIN
  FOR x IN SELECT * FROM (VALUES
      (E'where vehicle_id = NEW.vehicle_id and event_date = photo_date\n     order by (event_type = ''pending_analysis'') desc, created_at, id limit 1;',
       'where vehicle_id = NEW.vehicle_id and event_date = photo_date limit 1;'),
      ('title = case when event_type = ''pending_analysis'' then (existing_count + 1) || '' photos from '' || to_char(photo_date, ''Mon DD, YYYY'') else title end',
       'title = (existing_count + 1) || '' photos from '' || to_char(photo_date, ''Mon DD, YYYY'')')) AS w (was, now_is)
  LOOP
    IF length(d) - length(replace(d, x.was, '')) <> length(x.was) THEN
      RAISE EXCEPTION 'auto_group_photos_into_events was changed since: % is not in it once', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $patch$;
COMMIT;
