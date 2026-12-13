-- card-face-fold: find the live cards whose source moved with two joins, not 39,000 probes; and give the watch that
-- reports on it a statement_timeout it can finish in.
--
-- WHY. card-face-fold failed 55 of 144 runs in 24 h to 2026-12-13 03:00Z, every one cancelled at its 50 s
-- statement_timeout inside card_face_fold_run's "priority -1" statement (live cards whose asks fold or claims fold is
-- newer than the face). That statement tests EXISTS(classified_asks_live) OR EXISTS(vehicle_card_claims) once per live
-- card, so its LIMIT never stops it early. Measured on prod 2026-12-13 (EXPLAIN ANALYZE, BUFFERS; 19,684 live cards,
-- 262 changed): 75.5 s, 234,351 buffers, 23,852 read from disk: a merge join walking all 107,175 faces by key plus
-- 19,640 + 19,384 index probes at 2.2 ms each cold. The run's 25 s budget only covers the writing loop after it.
-- cron-notice-risk-watch failed 24 of 24: its command sets no statement_timeout, so assay_card_face_live_folds ran
-- under the role's 10 s default and was cancelled 21 times before it could report (the 3 times it finished it
-- reported the folds behind, which the 55 cancelled fold runs explain), and assay_source_species_unlabelled, the
-- third statement, never ran.
--
-- WHAT.
--   1. card_face_fold_run: the same set (live card, has a face, asks fold or claims fold newer than the face) as a
--      UNION of two joins over the live faces: 14.4 s cold as the planner runs it (fold join hashed, 19,640
--      index probes into classified_asks_live), 7.4 s / 28,690 buffers when both joins hash; same 262 rows.
--      Patched in place on the installed body; nothing else in the function changes.
--   2. cron-notice-risk-watch: SET client_min_messages = error, statement_timeout 50 s, lock_timeout 5 s.
-- Not changed: the run cap (450 rows a run, six runs an hour = 2,700 faces an hour against about 20,000 live cards)
-- cannot hold assay_card_face_live_folds' "500 faces older than 6 h" on its own; re-measure once runs stop failing.
-- Touches: one function body, one cron command. No table, index or grant.
-- Reversal: restore card_face_fold_run from 20261209180000 (the patch is one fragment) and the old command.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE def text; old_text text; new_text text; v_job bigint;
BEGIN
 def := pg_get_functiondef('public.card_face_fold_run(integer,integer,integer)'::regprocedure);
 IF strpos(def, 'two joins over the live faces') = 0 THEN
  old_text := $old$  INSERT INTO _face_due (vehicle_id, pri)
  SELECT l.vehicle_id, -1 FROM _face_live l
    JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id
   WHERE EXISTS (SELECT 1 FROM public.classified_asks_live a WHERE a.vehicle_id = l.vehicle_id AND a.folded_at > d.folded_at)
      OR EXISTS (SELECT 1 FROM public.vehicle_card_claims k WHERE k.vehicle_id = l.vehicle_id AND k.folded_at > d.folded_at)
   LIMIT b
  ON CONFLICT DO NOTHING;
$old$;
  new_text := $new$  -- Written as two joins over the live faces (hashed), not EXISTS-or-EXISTS per live card: 7 s instead of 75 s cold.
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT x.vehicle_id, -1 FROM (
    SELECT d.vehicle_id FROM _face_live l
      JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id
      JOIN public.classified_asks_live a ON a.vehicle_id = d.vehicle_id AND a.folded_at > d.folded_at
    UNION
    SELECT d.vehicle_id FROM _face_live l
      JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id
      JOIN public.vehicle_card_claims k ON k.vehicle_id = d.vehicle_id AND k.folded_at > d.folded_at) x
   LIMIT b
  ON CONFLICT DO NOTHING;
$new$;
  IF (length(def) - length(replace(def, old_text, ''))) / length(old_text) <> 1 THEN
   RAISE EXCEPTION 'card_face_fold_run anchor drifted: the priority -1 statement';
  END IF;
  EXECUTE replace(def, old_text, new_text);
 END IF;

 v_job := (SELECT jobid FROM cron.job WHERE jobname = 'cron-notice-risk-watch');
 IF v_job IS NULL THEN RAISE EXCEPTION 'cron job cron-notice-risk-watch is missing'; END IF;
 PERFORM cron.alter_job(v_job, command := $cmd$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.assay_cron_notice_risk(); SELECT public.assay_card_face_live_folds(); SELECT public.assay_source_species_unlabelled()$cmd$);
END
$patch$;

COMMIT;
