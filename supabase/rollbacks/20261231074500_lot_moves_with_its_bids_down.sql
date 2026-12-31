-- Undo of 20261231074500_lot_moves_with_its_bids.sql: both functions as they were. A lot already moved with its bids stays moved;
-- swap its two cars through correct_auction_event_link() before running this. Not applied by CI.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'public.correct_auction_event_link(jsonb,text)'::regprocedure,
     E'\nDECLARE\n',
     E'\nDECLARE\n  v_with_comments boolean;\n  v_comments int := 0;\n  v_n int;\n'),
    (2, 'public.correct_auction_event_link(jsonb,text)'::regprocedure,
     E'    IF EXISTS (SELECT 1 FROM auction_comments c WHERE c.auction_event_id = v_ev.id)\n',
     $new$    -- "with_comments": true moves the lot's comments with it (20261231074500)
    v_with_comments := coalesce((r ->> 'with_comments')::boolean, false);
    IF v_with_comments THEN
      PERFORM 1 FROM auction_comments c WHERE c.auction_event_id = v_ev.id ORDER BY c.id FOR UPDATE;
      IF (SELECT count(*) > 1000 OR count(*) FILTER (WHERE c.vehicle_id IS DISTINCT FROM v_ev.vehicle_id) > 0
            FROM auction_comments c WHERE c.auction_event_id = v_ev.id)
         OR EXISTS (SELECT 1 FROM vehicle_observations o
                     WHERE o.vehicle_id = v_ev.vehicle_id
                       AND o.source_comment_id IN (SELECT c.id FROM auction_comments c WHERE c.auction_event_id = v_ev.id)) THEN
        v_held := v_held || jsonb_build_array(jsonb_build_object('event_id', v_ev.id,
          'reason', 'over 1,000 comments, a comment on another car, or an observation read from a comment'));
        CONTINUE;
      END IF;
    END IF;
    IF (NOT v_with_comments AND EXISTS (SELECT 1 FROM auction_comments c WHERE c.auction_event_id = v_ev.id))
$new$),
    (3, 'public.correct_auction_event_link(jsonb,text)'::regprocedure,
     E'    LIMIT 1;\n    IF v_dup IS NULL THEN\n',
     $new$    LIMIT 1;
    IF v_dup IS NOT NULL AND EXISTS (SELECT 1 FROM auction_comments c WHERE c.auction_event_id = v_ev.id) THEN
      v_held := v_held || jsonb_build_array(jsonb_build_object('event_id', v_ev.id, 'duplicate_of_event', v_dup,
        'reason', 'the target car already holds this lot, and this copy has comments'));
      CONTINUE;
    END IF;
    IF v_dup IS NULL THEN
$new$),
    (4, 'public.correct_auction_event_link(jsonb,text)'::regprocedure,
     E'        merged_from_vehicle_id = v_ev.vehicle_id,\n        updated_at = now()\n      WHERE id = v_ev.id;\n      v_moved := v_moved + 1;\n',
     $new$        merged_from_vehicle_id = CASE WHEN v_ev.merged_from_vehicle_id = v_to THEN NULL ELSE v_ev.vehicle_id END,
        updated_at = now()
      WHERE id = v_ev.id;
      v_moved := v_moved + 1;
      IF v_with_comments THEN
        INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
        SELECT 'auction_comments', c.id, to_jsonb(c), p_asserted_by,
               (r -> 'source') || jsonb_build_object('relinked_to_vehicle', v_to, 'auction_event_id', v_ev.id),
               (r ->> 'reason') || ' (moved with its lot; this is the row before the move)'
          FROM auction_comments c WHERE c.auction_event_id = v_ev.id;
        UPDATE auction_comments c SET
          vehicle_id = v_to,
          content_hash = replace(c.content_hash, v_ev.vehicle_id::text, v_to::text)
        WHERE c.auction_event_id = v_ev.id;
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_comments := v_comments + v_n;
      END IF;
$new$),
    (5, 'public.correct_auction_event_link(jsonb,text)'::regprocedure,
     E'''moved'', v_moved, ', E'''moved'', v_moved, ''moved_comments'', v_comments, '),
    (6, 'public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure,
     E'p_status NOT IN (''superseded'', ''rejected'') THEN\n',
     E'p_status NOT IN (''superseded'', ''rejected'', ''restore'') THEN\n'),
    (7, 'public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure,
     E'  SELECT count(*) INTO v_already FROM field_evidence WHERE id = ANY(p_ids) AND status = p_status;\n',
     $new$  -- 'restore' undoes the last correction of a row that still stands as that correction left it (20261231074500)
  IF p_status = 'restore' THEN
    UPDATE field_evidence fe SET
      status = last.c ->> 'from_status',
      contradicting_signals = fe.contradicting_signals || jsonb_build_array(jsonb_build_object(
        'correction', jsonb_build_object('from_status', fe.status, 'to_status', last.c ->> 'from_status', 'restored', true),
        'source', p_source,
        'asserted_by', p_asserted_by,
        'asserted_at', now()))
    FROM (SELECT f.id, (SELECT x.v -> 'correction' FROM jsonb_array_elements(f.contradicting_signals) WITH ORDINALITY AS x(v, n)
                         WHERE x.v ? 'correction' ORDER BY x.n DESC LIMIT 1) AS c
            FROM field_evidence f WHERE f.id = ANY(p_ids) AND jsonb_typeof(f.contradicting_signals) = 'array') AS last
    WHERE fe.id = last.id AND last.c ->> 'to_status' = fe.status AND last.c ->> 'from_status' IS NOT NULL
      AND NOT coalesce((last.c ->> 'restored')::boolean, false);
    GET DIAGNOSTICS v_changed = ROW_COUNT;
    RETURN jsonb_build_object('ok', true, 'status', p_status, 'requested', v_requested,
      'changed', v_changed, 'left', v_requested - v_changed, 'asserted_by', p_asserted_by);
  END IF;

  SELECT count(*) INTO v_already FROM field_evidence WHERE id = ANY(p_ids) AND status = p_status;
$new$)
  ) AS t(step, fn, old_text, new_text) ORDER BY step DESC LOOP
    v_def := pg_get_functiondef(r.fn);
    IF (length(v_def) - length(replace(v_def, r.new_text, ''))) / length(r.new_text) <> 1 THEN
      RAISE EXCEPTION '% no longer holds this text exactly once: %', r.fn, left(r.new_text, 90);
    END IF;
    EXECUTE replace(v_def, r.new_text, r.old_text);
  END LOOP;
END;
$mig$;
COMMIT;
