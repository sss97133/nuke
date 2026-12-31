-- Disposable PG17: regrade_resold_hammer_predictions (20261230235600) and its rollback. Synthetic fixtures only.
-- Covers: a model 31 row graded reserve_not_met whose lot is now sold is graded sold; one the grader will not key again
-- keeps its old verdict and does not block the rest; a lot still unsold, model 33, an already priced row and a row past the window are untouched;
-- cron 727 gets one statement more, once; the rollback restores the command and drops the function.
-- Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.hammer_predictions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, command text NOT NULL);
CREATE FUNCTION cron.alter_job(job_id bigint, command text) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET command = alter_job.command WHERE j.jobid = alter_job.job_id $$;
INSERT INTO cron.job (jobname, command) VALUES ('grade-closed-hammer-predictions',
  'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000); SELECT 1;');

CREATE TABLE public.auction_events (id uuid PRIMARY KEY, outcome text, winning_bid numeric, gradable boolean DEFAULT true);
CREATE TABLE public.hammer_predictions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tag text, lot uuid, model_version integer,
  predicted_at timestamptz DEFAULT now() - interval '5 days', auction_event_id uuid REFERENCES public.auction_events (id),
  lot_outcome text, lot_close_at timestamptz, lot_close_basis text, actual_hammer numeric,
  CHECK ((lot_outcome IS NULL) = (lot_close_at IS NULL) AND (lot_outcome IS NULL) = (lot_close_basis IS NULL)
     AND (auction_event_id IS NULL OR lot_outcome IS NOT NULL)));
-- The grader, reduced: keys the unkeyed rows of one block to their lot, or leaves them.
CREATE FUNCTION public.grade_hammer_predictions_by_lot(p_batch integer, p_from_block bigint) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.hammer_predictions h SET auction_event_id = e.id, lot_outcome = e.outcome, lot_close_at = now(), lot_close_basis = 'final',
    actual_hammer = CASE WHEN e.outcome = 'sold' THEN e.winning_bid END
    FROM public.auction_events e
   WHERE e.id = h.lot AND e.gradable AND h.auction_event_id IS NULL
     AND h.ctid >= format('(%s,0)', p_from_block)::tid AND h.ctid < format('(%s,0)', p_from_block + 1)::tid;
  RETURN '{}'::jsonb;
END $$;

INSERT INTO public.auction_events VALUES
  ('00000000-0000-0000-0000-00000000000a', 'sold', 15000, true), ('00000000-0000-0000-0000-00000000000b', 'reserve_not_met', NULL, true),
  ('00000000-0000-0000-0000-00000000000c', 'sold', 20000, false);
INSERT INTO public.hammer_predictions (tag, lot, auction_event_id, model_version, predicted_at, lot_outcome, lot_close_at, lot_close_basis, actual_hammer)
SELECT t, l::uuid, l::uuid, m, now() - a::interval, o, now() - interval '4 days', 'scheduled', h FROM (VALUES
  ('resold',  '00000000-0000-0000-0000-00000000000a', 31, '5 days',  'reserve_not_met', NULL::numeric),
  ('nosale',  '00000000-0000-0000-0000-00000000000a', 31, '5 days',  'no_sale',         NULL),
  ('finish',  '00000000-0000-0000-0000-00000000000a', 33, '5 days',  'reserve_not_met', NULL),
  ('old',     '00000000-0000-0000-0000-00000000000a', 31, '60 days', 'reserve_not_met', NULL),
  ('priced',  '00000000-0000-0000-0000-00000000000a', 31, '5 days',  'reserve_not_met', 14000),
  ('unsold',  '00000000-0000-0000-0000-00000000000b', 31, '5 days',  'reserve_not_met', NULL),
  ('refused', '00000000-0000-0000-0000-00000000000c', 31, '5 days',  'reserve_not_met', NULL)) v(t, l, m, a, o, h);
CREATE TABLE public.before AS SELECT * FROM public.hammer_predictions;

\ir ../migrations/20261230235600_regrade_resold_predictions.sql
\ir ../migrations/20261230235600_regrade_resold_predictions.sql
SELECT public.assert_true((SELECT command = 'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000); SELECT public.regrade_resold_hammer_predictions(25); SELECT 1;' FROM cron.job), 'cron command gains one statement, once');
SELECT public.assert_true(NOT has_function_privilege('anon', 'public.regrade_resold_hammer_predictions(integer, interval)', 'EXECUTE'), 'anon cannot run it');

SELECT public.assert_true(public.regrade_resold_hammer_predictions(100) @> '{"released":3,"regraded":2,"kept":1}', 'three released, two graded, one kept');
SELECT public.assert_true((SELECT count(*) = 2 FROM public.hammer_predictions WHERE tag IN ('resold', 'nosale') AND lot_outcome = 'sold' AND actual_hammer = 15000), 'the later sale is the grade');
SELECT public.assert_true((SELECT count(*) = 5 FROM public.hammer_predictions h JOIN public.before b USING (id)
  WHERE to_jsonb(h) = to_jsonb(b)), 'every other row, the refused one included, is as it was');
SELECT public.assert_true(public.regrade_resold_hammer_predictions(100, interval '120 days') @> '{"released":2,"regraded":1,"kept":1}', 'a wider window reaches the old row');

-- Refused rows stay eligible. Newer ones filling the batch must not keep an older, gradable row waiting for good.
INSERT INTO public.hammer_predictions (tag, lot, auction_event_id, model_version, predicted_at, lot_outcome, lot_close_at, lot_close_basis)
SELECT t, l::uuid, l::uuid, 31, now() - a::interval, 'reserve_not_met', now() - a::interval, 'scheduled' FROM (VALUES
  ('refused', '00000000-0000-0000-0000-00000000000c', '1 day'), ('refused', '00000000-0000-0000-0000-00000000000c', '2 days'),
  ('behind',  '00000000-0000-0000-0000-00000000000a', '20 days')) v(t, l, a);
DO $$ BEGIN
  FOR i IN 1..100 LOOP
    PERFORM public.regrade_resold_hammer_predictions(1);
    EXIT WHEN EXISTS (SELECT 1 FROM public.hammer_predictions WHERE tag = 'behind' AND actual_hammer = 15000);
  END LOOP;
END $$;
SELECT public.assert_true((SELECT actual_hammer = 15000 FROM public.hammer_predictions WHERE tag = 'behind'), 'refused rows do not block an older row');
SELECT public.assert_true((SELECT count(*) = 3 FROM public.hammer_predictions WHERE tag = 'refused' AND lot_outcome = 'reserve_not_met'), 'the refused rows keep their verdict');

\ir ../rollbacks/20261230235600_regrade_resold_predictions_down.sql
SELECT public.assert_true((SELECT command = 'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000); SELECT 1;' FROM cron.job), 'rollback restores the command');
SELECT public.assert_true(to_regprocedure('public.regrade_resold_hammer_predictions(integer, interval)') IS NULL, 'rollback drops the function');
SELECT 'test_regrade_resold_predictions: ok' AS result;
