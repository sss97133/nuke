-- regrade_resold_hammer_predictions: a prediction graded reserve_not_met whose lot then sold is graded again.
--
-- WHY. grade_hammer_predictions_by_lot reads only rows with no auction_event_id. A BaT lot closes below reserve, the
-- 6-hourly grader keys its predictions reserve_not_met, and the seller and high bidder agree a price up to 72 h later.
-- The lot row becomes sold; the prediction keeps the first verdict for good. Read 2026-12-30: 356 of the 3,535 lots
-- graded unsold by model 31 are sold in auction_events, and 0 of them can be reached by the grader.
--
-- WHAT. For model 31 rows graded unsold whose own lot row (auction_event_id) now carries outcome sold with a price:
-- release the key, run the existing grader on the blocks those rows now sit in, and give the old verdict back to any row
-- it did not key again. One transaction, so no row is left without a verdict. Cron 727 runs it after the
-- six-hourly grade, 25 rows a time: the command is one transaction of 30 to 85 s, and 15 rows were waiting on 2026-12-30.
-- Model 31 only: it predicts what the car sells for. Models 32 and 33 predict the auction's finish and whether the
-- reserve is met, and for these lots reserve_not_met is the right answer (their training data says the same,
-- scripts/market/live-finish-33.py: sold AND NOT sold_after).
--
-- Reverse: supabase/rollbacks/20261230235600_regrade_resold_predictions_down.sql.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '3s';

CREATE OR REPLACE FUNCTION public.regrade_resold_hammer_predictions(p_limit integer DEFAULT 100, p_since interval DEFAULT interval '30 days')
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_old jsonb;
  v_blocks bigint[];
  v_blk bigint;
  v_released integer;
  v_kept integer;
BEGIN
  SELECT jsonb_agg(to_jsonb(r)) INTO v_old
  FROM (
    SELECT h.id, h.auction_event_id, h.lot_outcome, h.lot_close_at, h.lot_close_basis
    FROM public.hammer_predictions h
    JOIN public.auction_events e ON e.id = h.auction_event_id
    WHERE h.model_version = 31 AND h.lot_outcome IN ('reserve_not_met', 'no_sale') AND h.actual_hammer IS NULL
      AND h.predicted_at > now() - p_since
      AND e.outcome = 'sold' AND e.winning_bid > 0
    ORDER BY random()   -- a row the grader refuses stays eligible: in a fixed order 25 of them would hold every later run
    LIMIT greatest(1, least(coalesce(p_limit, 100), 1000))
  ) r;
  IF v_old IS NULL THEN RETURN jsonb_build_object('released', 0, 'regraded', 0, 'kept', 0); END IF;

  WITH u AS (
    UPDATE public.hammer_predictions h
       SET auction_event_id = NULL, lot_outcome = NULL, lot_close_at = NULL, lot_close_basis = NULL
      FROM jsonb_to_recordset(v_old) AS o(id uuid)
     WHERE h.id = o.id
    RETURNING (h.ctid::text::point)[0]::bigint AS blk
  ) SELECT count(*), array_agg(DISTINCT blk) INTO v_released, v_blocks FROM u;

  FOREACH v_blk IN ARRAY v_blocks LOOP
    PERFORM public.grade_hammer_predictions_by_lot(1, v_blk);  -- a batch of 1 row is one block
  END LOOP;

  UPDATE public.hammer_predictions h
     SET auction_event_id = o.auction_event_id, lot_outcome = o.lot_outcome,
         lot_close_at = o.lot_close_at, lot_close_basis = o.lot_close_basis
    FROM jsonb_to_recordset(v_old) AS o(id uuid, auction_event_id uuid, lot_outcome text, lot_close_at timestamptz, lot_close_basis text)
   WHERE h.id = o.id AND h.auction_event_id IS NULL;
  GET DIAGNOSTICS v_kept = ROW_COUNT;

  RETURN jsonb_build_object('released', v_released, 'regraded', v_released - v_kept, 'kept', v_kept, 'blocks', cardinality(v_blocks));
END
$fn$;
COMMENT ON FUNCTION public.regrade_resold_hammer_predictions(integer, interval) IS
  'Model 31 predictions graded unsold whose lot row now says sold (a BaT price agreed after a missed reserve): releases the key and runs grade_hammer_predictions_by_lot on their blocks; a row it does not key again keeps its old verdict. Models 32 and 33 predict the auction itself and are left alone. Run by cron 727 after the grade.';
REVOKE ALL ON FUNCTION public.regrade_resold_hammer_predictions(integer, interval) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.regrade_resold_hammer_predictions(integer, interval) TO service_role;

-- Cron 727: one more statement after the grade; the rest of the command, the schedule and the active flag are unchanged.
DO $cron$
DECLARE v_id bigint; v_cmd text;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, command INTO v_id, v_cmd FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions';
  IF v_id IS NULL OR v_cmd LIKE '%regrade_resold_hammer_predictions%' THEN RETURN; END IF;
  IF v_cmd NOT LIKE '%SELECT public.grade_closed_hammer_predictions(20000);%' THEN
    RAISE EXCEPTION 'cron grade-closed-hammer-predictions: command changed, not edited: %', v_cmd;
  END IF;
  PERFORM cron.alter_job(job_id := v_id, command := replace(v_cmd,
    'SELECT public.grade_closed_hammer_predictions(20000);',
    'SELECT public.grade_closed_hammer_predictions(20000); SELECT public.regrade_resold_hammer_predictions(25);'));
END
$cron$;
COMMIT;
