-- Run while the generic sale-date migration is installed. Exercise the
-- actual accepted-result projection, including the two separate comments.
CREATE TEMP TABLE before_result_time AS SELECT prosrc AS body
  FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure;
-- The profile gets a new xmin on a genuine replacement. Keep the definition
-- and attributes for rollback and use state() for repeat runs of each step.
SELECT pg_temp.profile_meta() AS before_result_meta \gset

\ir ../../migrations/20261230114643_profile_result_time.sql
SELECT pg_temp.ok('result time preserves reader identity, settings and privileges',state=pg_temp.profile_meta())
  FROM kept WHERE label='profile meta';
SELECT pg_temp.state() AS result_time_state \gset
\ir ../../migrations/20261230114643_profile_result_time.sql
SELECT pg_temp.ok('result time replay is a no-op',:'result_time_state'=pg_temp.state());

BEGIN;
SET LOCAL TIME ZONE 'UTC';
DO $check$
DECLARE
  old_body text := (SELECT body FROM before_result_time);
  new_body text := (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
  body text;
  example record;
  result jsonb;
  original jsonb;
  line text;
  fixture constant text := $test$
    WITH accepted AS (
      SELECT $1::jsonb AS relist_head,
        'appearance' AS appearance, 'https://example.test/lot' AS url, 'car' AS car,
        '987' AS native_post, 'auction' AS auction, 'sale observation' AS witness, '41' AS comment_id,
        'page' AS page_id, 'high bid observation' AS close_id, '40' AS close_comment,
        17500 AS bid, 18000 AS amount, $2::timestamptz AS posted,
        $2::timestamptz + interval '10 seconds' AS received,
        $2::timestamptz + interval '5 minutes' AS page_read_at,
        ($2::timestamptz AT TIME ZONE 'America/Los_Angeles')::date AS sale_date,
        $2::timestamptz - interval '6 hours' AS ended_at,
        $2::timestamptz - interval '6 hours' + interval '1 second' AS close_posted,
        $2::timestamptz - interval '6 hours' + interval '3 seconds' AS close_seen
    ) $test$;
  start_at constant text := E'SELECT jsonb_build_object(\n        ''price'',jsonb_set(relist_head->''price''';
  end_at constant text := 'FROM accepted b';
  base constant jsonb := '{"price":{"unit":"USD","source":{"method":"sold","kind":"listing","url":"https://example.test/lot","label":"Original label"},"value":18000,"trust":0.9,"observed_at":"2026-03-01T00:00:00+00:00"}}';
  header jsonb;
BEGIN
  FOR example IN SELECT * FROM (VALUES
    ('UTC next day', '2026-03-02 04:10:00+00'::timestamptz, '{"on":"2026-03-02","precision":"unrecorded"}'::jsonb),
    ('same day', '2026-03-01 21:03:00+00', '{"on":"2026-03-01","precision":"day"}'),
    ('unknown', '2026-03-01 21:03:00+00', 'null'), ('absent', '2026-03-01 21:03:00+00', NULL)
  ) AS t(reason,posted,day_hint) LOOP
    header := CASE WHEN example.day_hint IS NULL THEN base ELSE jsonb_set(base,'{price,source,eventDate}',example.day_hint) END;
    original := NULL;
    FOREACH body IN ARRAY ARRAY[old_body,new_body] LOOP
      PERFORM pg_temp.ok('one accepted result projection',
        cardinality(string_to_array(body,start_at))=2 AND cardinality(string_to_array(body,end_at))=2);
      line := fixture || start_at || split_part(split_part(body,start_at,2),end_at,1) || end_at;
      EXECUTE line INTO STRICT result USING header,example.posted;
      IF original IS NULL THEN
        original := result;
        PERFORM pg_temp.ok(example.reason||' previous projection carried the generic date',
          (original#>'{price,source,eventDate}') IS NOT DISTINCT FROM example.day_hint);
      ELSE
        PERFORM pg_temp.ok(example.reason||' result must use its own publication time',
          result=original #- '{price,source,eventDate}'
          AND NOT ((result#>'{price,source}') ? 'eventDate')
          AND result#>'{price,observed_at}'=to_jsonb(example.posted)
          AND result#>>'{header_form,items,0,value,on}'='2026-03-01'
          AND result#>>'{header_form,evidence,comment_id}'='41'
          AND result#>>'{header_form,reserve_result,comment_id}'='40');
      END IF;
    END LOOP;
  END LOOP;
END
$check$;
ROLLBACK;

\ir ../../rollbacks/20261230114643_profile_result_time_down.sql
SELECT pg_temp.state() AS result_down_state \gset
\ir ../../rollbacks/20261230114643_profile_result_time_down.sql

SELECT pg_temp.ok('result time restores the installed reader on rollback', pg_temp.state()=:'result_down_state'
  AND pg_temp.profile_meta()=:'before_result_meta'
  AND (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure)=(SELECT body FROM before_result_time));
DROP TABLE before_result_time;
