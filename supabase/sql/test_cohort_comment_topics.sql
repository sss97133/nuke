-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261224120000_cohort_comment_topics (empty disposable PG17; dependencies stubbed, fixtures synthetic).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): mv_family_outcomes.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): auction_comments.auction_event_id: scratch fixture stub in a throwaway test schema, not a deployed table
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, vehicle_id uuid, auction_end_date timestamptz, duplicate_of uuid, comments_count int);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid PRIMARY KEY, brand text, family_id uuid, year int);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid, comment_type text,
  comment_text text, is_seller boolean, has_question boolean, has_media boolean);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer, budget_basis text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms, p_budget_basis) $$;

-- Two families, 12 lots each, cars of one year. Family A's bidders ask about the subframe and the seller answers,
-- with media in half the lots. Family B's bidders ask about the gasket. Both are asked "what" in every lot.
DO $$
DECLARE
  fam_a uuid := '00000000-0000-4000-a000-00000000000a';
  fam_b uuid := '00000000-0000-4000-a000-00000000000b';
  v uuid; l uuid; i int;
BEGIN
  FOR i IN 1..24 LOOP
    v := gen_random_uuid(); l := gen_random_uuid();
    INSERT INTO public.vehicles (id) VALUES (v);
    INSERT INTO public.mv_family_outcomes VALUES (v, CASE WHEN i <= 12 THEN 'Alpha' ELSE 'Beta' END, CASE WHEN i <= 12 THEN fam_a ELSE fam_b END, 2005);
    INSERT INTO public.auction_events VALUES (l, v, now() - (i || ' hours')::interval, NULL, 5);
    INSERT INTO public.auction_comments (auction_event_id, comment_type, comment_text, is_seller, has_question, has_media) VALUES
      (l, 'observation', CASE WHEN i <= 12 THEN 'What is the status of the subframe?' ELSE 'What about the gasket?' END, false, true, false),
      (l, 'observation', 'Lovely example, good luck', false, false, false),
      (l, 'bid', 'subframe gasket bid text must be ignored', false, true, false);
    IF i <= 12 THEN
      INSERT INTO public.auction_comments (auction_event_id, comment_type, comment_text, is_seller, has_question, has_media)
      VALUES (l, 'seller_response', 'Photos of the subframe added', true, false, i <= 6);
    END IF;
  END LOOP;
  -- one private car and one lot nobody asked anything in, both family A
  v := '00000000-0000-4000-a000-0000000000f1'; l := '00000000-0000-4000-a000-0000000000e1';
  INSERT INTO public.vehicles (id, is_public) VALUES (v, false);
  INSERT INTO public.mv_family_outcomes VALUES (v, 'Alpha', fam_a, 2005);
  INSERT INTO public.auction_events VALUES (l, v, now() - interval '30 hours', NULL, 0);
  v := '00000000-0000-4000-a000-0000000000f2'; l := '00000000-0000-4000-a000-0000000000e2';
  INSERT INTO public.vehicles (id) VALUES (v);
  INSERT INTO public.mv_family_outcomes VALUES (v, 'Alpha', fam_a, 2006);
  INSERT INTO public.auction_events VALUES (l, v, now() - interval '31 hours', NULL, 1);
  INSERT INTO public.auction_comments (auction_event_id, comment_type, comment_text, is_seller, has_question, has_media)
  VALUES (l, 'observation', 'What a sharp car', false, false, false);
  -- three more quiet 2006 lots, so the asked word is in 12 of the cohort's 16 lots and "what" is in all 16
  FOR i IN 1..3 LOOP
    v := gen_random_uuid(); l := gen_random_uuid();
    INSERT INTO public.vehicles (id) VALUES (v);
    INSERT INTO public.mv_family_outcomes VALUES (v, 'Alpha', fam_a, 2006);
    INSERT INTO public.auction_events VALUES (l, v, now() - interval '32 hours', NULL, 1);
    INSERT INTO public.auction_comments (auction_event_id, comment_type, comment_text, is_seller, has_question, has_media)
    VALUES (l, 'observation', 'What a sharp car', false, false, false);
  END LOOP;
END $$;

\ir ../migrations/20261224120000_cohort_comment_topics.sql

DO $$
DECLARE
  fam_a uuid := '00000000-0000-4000-a000-00000000000a';
  t jsonb; r record; n int; a_lot uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cohort-comment-topics') THEN RAISE EXCEPTION 'job not scheduled'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cohort-comment-topics' AND max_runtime_ms = 8000) THEN
    RAISE EXCEPTION 'job not registered with its budget'; END IF;

  -- first tick folds a cohort (the one with the most recent lots: family A, 2005)
  t := public.cohort_comment_topics_tick();
  IF t->>'did' <> 'fold' OR (t->>'family_id')::uuid <> fam_a THEN RAISE EXCEPTION 'first tick: %', t; END IF;
  SELECT * INTO r FROM public.cohort_comment_topics WHERE family_id = fam_a AND year_mid = 2005 AND lexeme = 'subframe';
  IF r.asked_lots IS DISTINCT FROM 12 OR r.seller_lots <> 12 OR r.seller_media_lots <> 6 OR r.cohort_lots <> 16 THEN
    RAISE EXCEPTION 'subframe row wrong: %', r; END IF;
  IF EXISTS (SELECT 1 FROM public.cohort_comment_topics WHERE lexeme IN ('gasket', 'bid', 'lovely')) THEN
    RAISE EXCEPTION 'a bid comment, another family or an unasked word was folded'; END IF;

  -- second tick refreshes the background, third folds another cohort
  t := public.cohort_comment_topics_tick();
  IF t->>'did' <> 'background' THEN RAISE EXCEPTION 'second tick: %', t; END IF;
  t := public.cohort_comment_topics_tick();
  IF t->>'did' <> 'fold' THEN RAISE EXCEPTION 'third tick: %', t; END IF;
  PERFORM public.cohort_comment_topics_tick(); PERFORM public.cohort_comment_topics_tick();
  PERFORM public.cohort_comment_topics_tick(); PERFORM public.cohort_comment_topics_tick();
  PERFORM public.comment_topic_background_refresh();
  SELECT families, families_total INTO r FROM public.comment_topic_background WHERE lexeme = 'what';
  IF r.families IS DISTINCT FROM 2 OR r.families_total <> 2 THEN RAISE EXCEPTION 'background for a word both families ask: %', r; END IF;
  SELECT families INTO n FROM public.comment_topic_background WHERE lexeme = 'subframe';
  IF n IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'background for subframe: %', n; END IF;

  -- nothing is folded twice inside 30 days
  t := public.cohort_comment_topics_tick();
  IF t->>'did' <> 'nothing_due' THEN RAISE EXCEPTION 'a cohort was folded twice: %', t; END IF;

  -- reader: a lot where it was asked and the seller answered
  SELECT a.id INTO a_lot FROM public.auction_events a JOIN public.mv_family_outcomes f ON f.vehicle_id = a.vehicle_id
   WHERE f.family_id = fam_a AND a.comments_count = 5 LIMIT 1;
  SELECT * INTO r FROM public.lot_comment_questions(a_lot) WHERE topic = 'subframe';
  IF r.status IS DISTINCT FROM 'asked_seller_spoke' OR r.asked_here <> 1 OR r.seller_spoke_here <> 1 OR r.cohort_asked_lots <> 12
     OR r.background_families IS NOT NULL THEN RAISE EXCEPTION 'reader row wrong: %', r; END IF;
  -- "what" is in every one of the cohort's lots: by that rule it is not a question about this model
  IF EXISTS (SELECT 1 FROM public.lot_comment_questions(a_lot) WHERE topic = 'what') THEN
    RAISE EXCEPTION 'a word present in 90%% of lots was returned'; END IF;
  -- a lot of the neighbouring year shows the question as not raised
  SELECT status INTO r FROM public.lot_comment_questions('00000000-0000-4000-a000-0000000000e2') WHERE topic = 'subframe';
  IF r.status IS DISTINCT FROM 'not_raised' THEN RAISE EXCEPTION 'unasked lot: %', r; END IF;
  -- a private car returns nothing
  SELECT count(*) INTO n FROM public.lot_comment_questions('00000000-0000-4000-a000-0000000000e1');
  IF n <> 0 THEN RAISE EXCEPTION 'private vehicle returned % rows', n; END IF;

  -- grants: anon runs the reader and nothing else
  IF NOT has_function_privilege('anon', 'public.lot_comment_questions(uuid)', 'EXECUTE') THEN RAISE EXCEPTION 'anon cannot read'; END IF;
  IF has_function_privilege('anon', 'public.cohort_comment_topics_tick()', 'EXECUTE')
     OR has_table_privilege('anon', 'public.cohort_comment_topics', 'SELECT') THEN RAISE EXCEPTION 'anon can reach the fold'; END IF;
END $$;
SELECT 'cohort_comment_topics contract: ok' AS result;
