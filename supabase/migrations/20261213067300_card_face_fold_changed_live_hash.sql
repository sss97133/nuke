-- card-face-fold: the changed-live-cards statement is planned as hash joins, which is what was measured to fit.
--
-- WHY. 20261213045100 rewrote the priority -1 statement of card_face_fold_run as a UNION of two joins. Deployed
-- 2026-12-13 04:57Z; of the next three runs two were cancelled at the 50 s statement_timeout in that statement
-- (05:21Z, 05:33Z; the third took 47 s). The planner joins _face_live (a temp table with no statistics) to
-- classified_asks_live by 19,640 index probes: random reads, 14.4 s on a quiet disk and over 50 s when twenty
-- sessions wait on IO:DataFileRead. The same statement with both joins hashed reads the three tables in order:
-- EXPLAIN (ANALYZE, BUFFERS) on prod 2026-12-13, cold: 7.4 s, 28,690 buffers, the same 262 rows.
-- WHAT. enable_nestloop and enable_mergejoin are off for that one statement (set_config, local to the
-- transaction) and restored to on directly after it. Patched in place on the installed body; drift-guarded.
-- Reversal: remove the four PERFORM set_config lines.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE def text; old_text text; new_text text; tail_old text; tail_new text;
BEGIN
 def := pg_get_functiondef('public.card_face_fold_run'::regproc);
 IF strpos(def, 'face_changed_live_hash_v1') > 0 THEN RETURN; END IF;
 old_text := $old$  INSERT INTO _face_due (vehicle_id, pri)
  SELECT x.vehicle_id, -1 FROM (
    SELECT d.vehicle_id FROM _face_live l
$old$;
 new_text := $new$  -- face_changed_live_hash_v1: _face_live has no statistics and the planner probes classified_asks_live per live card
  -- (19,640 random index reads); hashed, the same statement reads the tables in order (7.4 s cold against 14-50 s).
  PERFORM set_config('enable_nestloop', 'off', true);
  PERFORM set_config('enable_mergejoin', 'off', true);
  INSERT INTO _face_due (vehicle_id, pri)
  SELECT x.vehicle_id, -1 FROM (
    SELECT d.vehicle_id FROM _face_live l
$new$;
 tail_old := $old$      JOIN public.vehicle_card_claims k ON k.vehicle_id = d.vehicle_id AND k.folded_at > d.folded_at) x
   LIMIT b
  ON CONFLICT DO NOTHING;
$old$;
 tail_new := tail_old || $new$  PERFORM set_config('enable_nestloop', 'on', true);
  PERFORM set_config('enable_mergejoin', 'on', true);
$new$;
 IF (length(def) - length(replace(def, old_text, ''))) / length(old_text) <> 1
    OR (length(def) - length(replace(def, tail_old, ''))) / length(tail_old) <> 1 THEN
  RAISE EXCEPTION 'card_face_fold_run anchor drifted: the priority -1 statement';
 END IF;
 EXECUTE replace(replace(def, old_text, new_text), tail_old, tail_new);
END
$patch$;

COMMIT;
