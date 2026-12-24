-- Instrument qualification: is a tool ready for the data?
--
-- Every reader, model and estimator is an instrument. Before its output is trusted it has to pass tests on itself:
--   repeat        same input twice, same answer
--   known_answer  scored against inputs whose truth is settled independently
--   resolution    can it see the smallest thing that matters at the size it is fed
--   honest_blank  it says "cannot tell" (or gives a range that holds) instead of guessing
--
-- instrument_qualification_rules  the bar: one row per (instrument, test), with direction and threshold. The bar
--                                 lives here so whoever runs a test cannot also set it.
-- instrument_qualification_runs   append-only results. Never updated, never deleted.
-- v_instrument_qualification      every required test with its newest result: passed, failed or never_run.
--
-- This migration measures and reports. It refuses nothing: no writer is gated here.
-- The first instrument graded on a schedule is the board's expected price (hammer_predictions model 31), from
-- its own graded rows. Readers keyed to model_registry and observation_extractors get rule rows so the view
-- shows them as never_run until a test exists.

BEGIN;

CREATE TABLE IF NOT EXISTS public.instrument_qualification_rules (
  instrument_kind text NOT NULL CHECK (instrument_kind IN ('hammer_model', 'pricing_run', 'model_registry', 'observation_extractor')),
  instrument      text NOT NULL,
  test            text NOT NULL CHECK (test IN ('repeat', 'known_answer', 'resolution', 'honest_blank')),
  metric          text NOT NULL,
  direction       text NOT NULL CHECK (direction IN ('at_least', 'at_most')),
  threshold       numeric NOT NULL,
  min_n           integer NOT NULL DEFAULT 30 CHECK (min_n > 0),
  reason          text NOT NULL,
  set_by          text NOT NULL,
  set_at          timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (instrument_kind, instrument, test)
);
COMMENT ON TABLE public.instrument_qualification_rules IS
  'The bar an instrument (reader, model, estimator) must clear per test before its output is trusted. One row per instrument and test; results are in instrument_qualification_runs.';

CREATE TABLE IF NOT EXISTS public.instrument_qualification_runs (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  instrument_kind text NOT NULL,
  instrument      text NOT NULL,
  test            text NOT NULL,
  metric          text NOT NULL,
  n               integer NOT NULL CHECK (n >= 0),
  score           numeric,
  window_start    timestamptz,
  window_end      timestamptz,
  detail          jsonb NOT NULL DEFAULT '{}'::jsonb,
  run_by          text NOT NULL,
  run_at          timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (instrument_kind, instrument, test)
    REFERENCES public.instrument_qualification_rules (instrument_kind, instrument, test)
);
CREATE INDEX IF NOT EXISTS instrument_qualification_runs_latest
  ON public.instrument_qualification_runs (instrument_kind, instrument, test, run_at DESC, id DESC);
COMMENT ON TABLE public.instrument_qualification_runs IS
  'Append-only test results for instruments. A result row is never updated or deleted; the newest per instrument and test is what v_instrument_qualification reads.';

CREATE OR REPLACE FUNCTION public.instrument_qualification_runs_append_only() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'instrument_qualification_runs is append-only' USING ERRCODE = '0A000';
END $$;
DROP TRIGGER IF EXISTS instrument_qualification_runs_no_rewrite ON public.instrument_qualification_runs;
CREATE TRIGGER instrument_qualification_runs_no_rewrite
  BEFORE UPDATE OR DELETE ON public.instrument_qualification_runs
  FOR EACH ROW EXECUTE FUNCTION public.instrument_qualification_runs_append_only();

ALTER TABLE public.instrument_qualification_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.instrument_qualification_runs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS instrument_qualification_rules_read ON public.instrument_qualification_rules;
CREATE POLICY instrument_qualification_rules_read ON public.instrument_qualification_rules FOR SELECT USING (true);
DROP POLICY IF EXISTS instrument_qualification_runs_read ON public.instrument_qualification_runs;
CREATE POLICY instrument_qualification_runs_read ON public.instrument_qualification_runs FOR SELECT USING (true);
REVOKE ALL ON public.instrument_qualification_rules, public.instrument_qualification_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.instrument_qualification_rules, public.instrument_qualification_runs TO anon, authenticated, service_role;
GRANT INSERT ON public.instrument_qualification_runs TO service_role;

CREATE OR REPLACE VIEW public.v_instrument_qualification WITH (security_invoker = true) AS
SELECT r.instrument_kind, r.instrument, r.test, r.metric, r.direction, r.threshold, r.min_n,
       l.n, l.score, l.run_at, l.window_start, l.window_end,
       CASE
         WHEN l.id IS NULL THEN 'never_run'
         WHEN l.score IS NULL OR l.n < r.min_n THEN 'too_few'
         WHEN r.direction = 'at_least' AND l.score >= r.threshold THEN 'passed'
         WHEN r.direction = 'at_most'  AND l.score <= r.threshold THEN 'passed'
         ELSE 'failed'
       END AS status,
       r.reason
FROM public.instrument_qualification_rules r
LEFT JOIN LATERAL (
  SELECT x.id, x.n, x.score, x.run_at, x.window_start, x.window_end
  FROM public.instrument_qualification_runs x
  WHERE x.instrument_kind = r.instrument_kind AND x.instrument = r.instrument AND x.test = r.test
  ORDER BY x.run_at DESC, x.id DESC LIMIT 1
) l ON true;
COMMENT ON VIEW public.v_instrument_qualification IS
  'Every required instrument test with its newest result: passed, failed, too_few or never_run. An instrument is qualified when none of its rows is anything but passed.';
GRANT SELECT ON public.v_instrument_qualification TO anon, authenticated, service_role;

-- The bars. Each reason says where the number comes from.
INSERT INTO public.instrument_qualification_rules (instrument_kind, instrument, test, metric, direction, threshold, min_n, reason, set_by) VALUES
  ('hammer_model', '31', 'known_answer', 'median_abs_pct_miss_sold_30d', 'at_most', 0.20, 200,
   'Expected price set at least 6 h before close against the hammer on sold lots. 0.20 is the bar for showing it as a price a person can act on; measured 0.268 on 2,003 lots in the 30 days to 2026-12-24.', 'migration 20261224190000'),
  ('hammer_model', '31', 'honest_blank', 'share_of_hammers_inside_band_30d', 'at_least', 0.75, 200,
   'The low-high band is its statement of doubt and is meant to hold 80 of 100 hammers; 0.75 allows sampling noise. Measured 0.768 on 2,003 lots in the 30 days to 2026-12-24.', 'migration 20261224190000'),
  ('model_registry', 'photo_reader', 'repeat', 'share_of_answers_equal_on_reread', 'at_least', 0.90, 200,
   'A second blind read of the same frames with the same closed questions must give the same answer 9 times in 10. Never run.', 'migration 20261224190000'),
  ('model_registry', 'photo_reader', 'known_answer', 'share_correct_on_settled_set', 'at_least', 0.85, 200,
   'Against a fixed set of frames whose answers are settled independently of the reader. No such set exists yet.', 'migration 20261224190000'),
  ('model_registry', 'photo_reader', 'resolution', 'share_answered_at_fed_size_vs_full_size', 'at_least', 0.90, 200,
   'Answers at the size the reader is fed must match answers at full size 9 times in 10. The 2026-12-24 pilot fed 448 px copies and was not scored for this.', 'migration 20261224190000'),
  ('model_registry', 'photo_reader', 'honest_blank', 'share_of_wrong_answers_given_as_cannot_tell', 'at_least', 0.90, 50,
   'When the truth is not in the frame the reader must say cannot tell. In the 2026-12-24 pilot both wrong answers were a confident no from thumbnails.', 'migration 20261224190000'),
  ('observation_extractor', 'comment_reader', 'repeat', 'share_of_fields_equal_on_reread', 'at_least', 0.90, 200,
   'Reading the same comment thread twice must yield the same fields 9 times in 10. Never run.', 'migration 20261224190000'),
  ('observation_extractor', 'comment_reader', 'known_answer', 'share_correct_on_settled_set', 'at_least', 0.85, 200,
   'Against threads whose facts are settled independently (seller statements matched to listing fields). No such set exists yet.', 'migration 20261224190000')
ON CONFLICT (instrument_kind, instrument, test) DO NOTHING;

-- The bar is policy; each row's reason is its citation (what was measured and why the number).
DO $reg$
BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('instrument_qualification_rules', 'enforced', 'policy', 'reason');
  END IF;
END
$reg$;

-- The first scheduled test: the board's expected price, graded on its own closed lots.
CREATE OR REPLACE FUNCTION public.instrument_qualify_hammer_model(p_model integer DEFAULT 31, p_days integer DEFAULT 30)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE
  v_from timestamptz := now() - make_interval(days => p_days);
  v_to   timestamptz := now();
  v_n int; v_miss numeric; v_n_band int; v_inside numeric; v_rows int := 0;
BEGIN
  WITH p AS (
    SELECT DISTINCT ON (hp.auction_event_id)
           hp.predicted_hammer AS line, hp.predicted_low AS lo, hp.predicted_high AS hi, hp.actual_hammer AS final
    FROM public.hammer_predictions hp
    WHERE hp.model_version = p_model AND hp.auction_event_id IS NOT NULL
      AND hp.lot_close_at > v_from AND hp.lot_close_at <= v_to
      AND hp.predicted_at < hp.lot_close_at - interval '6 hours'
      AND hp.predicted_hammer > 0 AND hp.lot_outcome = 'sold' AND hp.actual_hammer > 0
    ORDER BY hp.auction_event_id, hp.predicted_at
  )
  SELECT count(*), percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(line - final) / final),
         count(*) FILTER (WHERE lo > 0 AND hi > lo),
         avg((final BETWEEN lo AND hi)::int) FILTER (WHERE lo > 0 AND hi > lo)
    INTO v_n, v_miss, v_n_band, v_inside
  FROM p;

  INSERT INTO public.instrument_qualification_runs (instrument_kind, instrument, test, metric, n, score, window_start, window_end, run_by)
  SELECT r.instrument_kind, r.instrument, r.test, r.metric,
         CASE r.test WHEN 'known_answer' THEN v_n ELSE v_n_band END,
         round(CASE r.test WHEN 'known_answer' THEN v_miss ELSE v_inside END, 4),
         v_from, v_to, 'instrument_qualify_hammer_model'
  FROM public.instrument_qualification_rules r
  WHERE r.instrument_kind = 'hammer_model' AND r.instrument = p_model::text AND r.test IN ('known_answer', 'honest_blank');
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END
$fn$;
COMMENT ON FUNCTION public.instrument_qualify_hammer_model(integer, integer) IS
  'Grades a hammer_predictions model on its own closed sold lots (first reading at least 6 h before close) and appends its known_answer and honest_blank results to instrument_qualification_runs.';
REVOKE ALL ON FUNCTION public.instrument_qualify_hammer_model(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.instrument_qualify_hammer_model(integer, integer) TO service_role;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'instrument-qualify-hammer-model') THEN
    PERFORM cron.schedule('instrument-qualify-hammer-model', '23 9 * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.instrument_qualify_hammer_model(31, 30);$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('instrument-qualify-hammer-model', 'skylar',
  'Once a day, grades the board''s expected price (hammer_predictions model 31) on its last 30 days of closed sold lots and appends the result to instrument_qualification_runs, so v_instrument_qualification says whether the tool is ready for the data.',
  10000, 1, 0.10, interval '1 day', 0.05,
  'instrument-qualify-hammer-model: the grading statement returned in 1.1 s wall through the management API over 2,003 sold lots (2026-12-24, 30-day window, 3,085 model-31 lots closed in it); budget 10 s leaves 9x headroom.',
  'migration 20261224190000_instrument_qualification', false, 3,
  'supabase/migrations/20261224190000_instrument_qualification.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'instrument-qualify-hammer-model');

COMMIT;
