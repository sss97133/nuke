-- One auction lot can leave the wrong car with its bids, and the move can be put back.
--
-- WHY. correct_auction_event_link() holds every lot that has comments, because bids keep their own vehicle_id. PCARMARKET lot
-- 1969-mercedes-benz-280se was filed on another car on 2026-12-09 (the page first stated that car's VIN and corrected it on
-- 2026-12-15): auction_events 2a3785d0 with 6 bids cannot follow its vehicle_events row. correct_field_evidence() retires the
-- readings that lot left on the wrong car, and nothing puts them back.
--
-- WHAT.
--   correct_auction_event_link(): a row may carry "with_comments": true. The lot's auction_comments then move with it, each kept
--     as it was in superseded_rows. Their content_hash names the car (pcm_<vehicle_id>_<time>_<user>_<amount>), so the id inside it
--     changes too; otherwise the next import writes every bid a second time. Without the flag nothing changes: the lot is held.
--     Still held: event links, predictions, more than 1,000 comments, a comment on a third car, an observation read from one of the
--     comments, and a lot with comments that the target car already holds.
--     UNDO is the same call with the two cars swapped: merged_from_vehicle_id is empty again when a lot returns to its origin.
--   correct_field_evidence(): status 'restore' gives a row back the status its last correction took, if nothing changed it since.
-- Both functions are patched by anchor; the file stops if an anchor is gone. No row changes in this file. Grants unchanged.
-- Contract: supabase/sql/test_lot_moves_with_its_bids.sql
-- Undo of this file: supabase/rollbacks/20261231074500_lot_moves_with_its_bids_down.sql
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
  ) AS t(step, fn, old_text, new_text) ORDER BY step LOOP
    v_def := pg_get_functiondef(r.fn);
    IF position(r.new_text IN v_def) > 0 THEN CONTINUE; END IF;
    IF (length(v_def) - length(replace(v_def, r.old_text, ''))) / length(r.old_text) <> 1 THEN
      RAISE EXCEPTION '% no longer holds this text exactly once: %', r.fn, left(r.old_text, 90);
    END IF;
    EXECUTE replace(v_def, r.old_text, r.new_text);
  END LOOP;
END;
$mig$;

COMMENT ON FUNCTION public.correct_auction_event_link(jsonb, text) IS
  'Sanctioned auction_events link correction (auction_events arm of correct_vehicle_event_link). Moves an auction to the vehicle its lot belongs to (merged_from_vehicle_id keeps the origin; the row before the move is kept in superseded_rows), or retires it into superseded_rows when that vehicle already holds the same lot (duplicate). An auction with comments, event links or predictions is reported under held and not written (they cascade on delete). A row with "with_comments": true moves its comments with it (the rows before the move in superseded_rows, the car id inside content_hash changed); the same call with the two vehicles swapped undoes a move. No archive: an auction whose lot has no vehicle waits for that vehicle. p_rows = [{event_id, expected_vehicle_id, action: move, to_vehicle_id, with_comments, source: {type, ref, ...}, reason}] (1..500); a stale expected_vehicle_id is reported, not written. Caller sets statement_timeout 1..60 s; lock_timeout 3 s. Service role only.';
COMMENT ON FUNCTION public.correct_field_evidence(uuid[], text, jsonb, text) IS
  'Sanctioned field_evidence retirement chokepoint: moves rows to superseded | rejected from a REQUIRED citation, keeps the row, appends {correction: {from_status, to_status}, source, asserted_by, asserted_at} to contradicting_signals. Status ''restore'' undoes a row''s last correction if nothing changed the row since. Service role only; <= 1000 ids per call. Every agent retires evidence through THIS, never a raw UPDATE.';
COMMIT;
