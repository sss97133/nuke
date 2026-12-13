-- field-evidence-settle-due: find the vehicles with ai_visual evidence through the source_type index.
--
-- WHY. field-evidence-settle-due failed 50 of 144 runs in 24 h to 2026-12-13 03:00Z, cancelled at its 55 s
-- statement_timeout at "FOR over SELECT rows", before the loop's own 40 s budget is ever read; the runs that finish
-- spend 45 s there (platform_config field_evidence_settle_due last_run.ms 44900, vehicles 0). The cursor query
--   SELECT DISTINCT vehicle_id FROM field_evidence WHERE source_type = 'ai_visual' AND status IS DISTINCT FROM
--     'rejected' AND vehicle_id > cur ORDER BY vehicle_id LIMIT n
-- is planned as an ordered walk of the unique key (vehicle_id, field_name, source_type, proposed_value) from the
-- cursor on, because the LIMIT makes that look cheap; ai_visual rows are 2,012 of 11.0M, so the walk reads the
-- rest of the 11M-entry index to find a handful, or none past the cursor.
-- WHAT. The ai_visual rows are read first through idx_field_evidence_source (a MATERIALIZED CTE, so the planner
-- cannot fold it back into the ordered walk), then cut to the vehicles past the cursor. EXPLAIN (ANALYZE, BUFFERS)
-- on prod 2026-12-13, cold: 1,303 rows, 111 vehicles, 1,103 buffers (969 read), 2.3 s. Same vehicles, same order,
-- same limit. Patched in place on the installed body; nothing else in the function changes.
-- Touches: one function body. Reversal: restore the FOR query from 20261124194600.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE def text; old_text text; new_text text;
BEGIN
 def := pg_get_functiondef('public.field_evidence_rank_settle_due_v1(integer)'::regprocedure);
 IF strpos(def, 'ai AS MATERIALIZED') > 0 THEN RETURN; END IF;
 old_text := $old$  FOR v IN SELECT DISTINCT f.vehicle_id FROM public.field_evidence f
            WHERE f.source_type = 'ai_visual' AND f.status IS DISTINCT FROM 'rejected' AND f.vehicle_id > cur
            ORDER BY f.vehicle_id LIMIT greatest(1, least(coalesce(p_limit, 40), 200)) LOOP
$old$;
 new_text := $new$  -- ai_visual rows are a few thousand of 11M: read them by idx_field_evidence_source first (MATERIALIZED keeps the
  -- planner from walking the whole vehicle_id key in order for the LIMIT), then take the vehicles past the cursor.
  FOR v IN WITH ai AS MATERIALIZED (
              SELECT f.vehicle_id FROM public.field_evidence f
               WHERE f.source_type = 'ai_visual' AND f.status IS DISTINCT FROM 'rejected')
            SELECT DISTINCT ai.vehicle_id FROM ai WHERE ai.vehicle_id > cur
            ORDER BY ai.vehicle_id LIMIT greatest(1, least(coalesce(p_limit, 40), 200)) LOOP
$new$;
 IF (length(def) - length(replace(def, old_text, ''))) / length(old_text) <> 1 THEN
  RAISE EXCEPTION 'field_evidence_rank_settle_due_v1 anchor drifted: the FOR query';
 END IF;
 EXECUTE replace(def, old_text, new_text);
END
$patch$;

COMMIT;
