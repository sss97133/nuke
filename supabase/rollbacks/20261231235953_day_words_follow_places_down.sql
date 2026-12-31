-- Undo of 20261231235953_day_words_follow_places. Words that landed stay on their work days; the ones before them are in
-- work_sessions.metadata.words_before. Stop step 7 of scripts/photo-pipeline/subscription-reader-batch.sh with it.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.work_session_words_land(uuid, text, jsonb, text);
DROP FUNCTION IF EXISTS public.work_session_words_due(uuid, timestamptz, integer, integer);
DROP FUNCTION IF EXISTS public.words_say_replaced(text, text);
DROP FUNCTION IF EXISTS public.work_session_place_facts(uuid);
DO $patch$
DECLARE
  fn text; d text;
BEGIN
  FOREACH fn IN ARRAY ARRAY['public.record_reader_heartbeat(text, jsonb, integer)', 'public.record_reader_start(text)', 'public.assay_subscription_readers()'] LOOP
    d := pg_get_functiondef(fn::regprocedure);
    d := replace(d, $a$a.jobname IN ('fact-doubt-cycle', 'work-day-words')$a$, $b$a.jobname = 'fact-doubt-cycle'$b$);
    d := replace(d, $a$'% has taken up work and answered none since$a$, $b$'fact-doubt-cycle has taken up doubts and answered none since$b$);
    d := replace(d, $a$coalesce(v_dry ->> 'cli', 'a reader'), v_dry ->> 'zero_read_since',$a$, $b$v_dry ->> 'zero_read_since',$b$);
    EXECUTE replace(d, $a$, 'work-day-words'$a$, '');
  END LOOP;
END
$patch$;
DELETE FROM public.job_assay_readings WHERE jobname = 'work-day-words';
COMMIT;
