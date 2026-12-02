-- Rollback for 20261202050000_lot_comment_answers. owner_testimony is testimony and is intentionally kept.
DO $$ BEGIN IF to_regnamespace('cron') IS NOT NULL THEN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'owned-lot-comment-capture'; END IF; END $$;
DROP FUNCTION IF EXISTS public.owned_lot_comment_capture_check_v1(uuid);
DROP FUNCTION IF EXISTS public.owned_lot_comment_capture_tick_v1(int, boolean);
DROP TABLE IF EXISTS public.owned_lot_comment_capture_runs;
DROP FUNCTION IF EXISTS public.lot_comment_answer_drafts_v1(uuid, int);
DROP FUNCTION IF EXISTS public.lot_comment_topic_regex_v1(text);
DROP FUNCTION IF EXISTS public.lot_comment_topic_prompt_v1(text);
DROP FUNCTION IF EXISTS public.record_owner_testimony_v1(uuid,text,text,jsonb,uuid,text,timestamptz);
DROP FUNCTION IF EXISTS public.classify_comment_question_v1(text);
DROP TABLE IF EXISTS public.comment_question_rules;
