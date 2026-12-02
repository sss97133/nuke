-- Tracked original grader function only; no historical migration settings or data writes.
CREATE FUNCTION public.grade_hammer_predictions_by_lot(
  p_batch integer DEFAULT 1000,
  p_from_block bigint DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET lock_timeout = '5s'
AS $fn$
DECLARE
  c_max_block constant bigint := 4294967295;  -- largest block number a tid can hold
  c_writer constant text := 'grade-hammer-predictions-by-lot';
  v_prev_writer text := current_setting('app.writer', true);
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_catalog.pg_settings WHERE name = 'statement_timeout');
  v_rows_per_page numeric;
  v_table_blocks bigint := pg_catalog.pg_relation_size('public.hammer_predictions') / current_setting('block_size')::bigint;
  v_blocks_after bigint;
  v_blocks bigint;
  v_next bigint;
  v_lo tid;
  v_hi tid;
  v_res record;
BEGIN
  IF p_batch IS NULL OR p_batch < 1 OR p_batch > 100000 THEN
    RAISE EXCEPTION 'grade_hammer_predictions_by_lot: p_batch must be 1..100000, got %', p_batch;
  END IF;
  IF p_from_block IS NULL OR p_from_block < 0 THEN
    RAISE EXCEPTION 'grade_hammer_predictions_by_lot: p_from_block must be >= 0, got %', p_from_block;
  END IF;
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION 'grade_hammer_predictions_by_lot: caller must set statement_timeout between 1 ms and 60 s (now % ms)', v_timeout_ms;
  END IF;

  -- Past the end (or past the largest tid block): nothing to scan; report done before building any tid.
  IF p_from_block >= v_table_blocks OR p_from_block >= c_max_block THEN
    RETURN jsonb_build_object(
      'graded', 0, 'held', 0, 'written', 0, 'keyed_legacy', 0, 'grade_conflicts', 0, 'grade_conflict_lots', 0, 'lots', 0,
      'written_scheduled', 0, 'written_final', 0, 'written_predicted', 0,
      'graded_scheduled', 0, 'graded_final', 0, 'graded_predicted', 0,
      'skipped_reserve_not_met', 0, 'skipped_no_sale', 0, 'skipped_no_lot_key', 0, 'skipped_no_outcome', 0,
      'skipped_lot_ambiguous', 0, 'skipped_lot_conflict', 0, 'skipped_lot_mismatch', 0, 'skipped_no_close_clock', 0,
      'skipped_after_close', 0, 'skipped_already_graded', 0,
      'from_block', p_from_block, 'next_block', p_from_block, 'blocks_scanned', 0,
      'table_blocks', v_table_blocks, 'remaining_blocks', 0, 'est_rows_remaining_to_scan', 0,
      'done', true);
  END IF;

  SELECT CASE WHEN relpages > 0 AND reltuples > 0 THEN reltuples::numeric / relpages ELSE 20 END
    INTO v_rows_per_page FROM pg_catalog.pg_class WHERE oid = 'public.hammer_predictions'::regclass;
  v_blocks := greatest(1, ceil(p_batch / greatest(v_rows_per_page, 1)))::bigint;
  v_next := least(p_from_block + v_blocks, c_max_block);
  v_lo := format('(%s,0)', p_from_block)::tid;
  v_hi := format('(%s,0)', v_next)::tid;

  -- Declare the writer for this call only; the caller's value is restored before returning.
  PERFORM set_config('app.writer', c_writer, true);

  -- One statement. cand: the range's rows that carry no lot key. vslug: every BaT lot slug the row's vehicle is known to
  -- have (vehicles.listing_url, its own auction_events rows, the lot URL on its observations), lower-cased
  -- bringatrailer.com/listing/<slug>. lot: the one auction_events row per slug (a sold row with a hammer first, else the
  -- newest) and the number of different hammers the slug's sold rows carry. sched: the earliest previous_scheduled_end in
  -- the lot's bat_public_live_v1 frames. rowlots: each (row, candidate lot), with whether the lot fits the row: its close
  -- lies within 48 h of the close the row itself recorded (predicted_at + hours_remaining), and a sold lot's hammer is not
  -- passed by the row's bid. agg/judged: the lot a row belongs to and the rule's verdict. final: the close clock and the
  -- eligibility. upd: the write. Only the rows the rule resolves are written; every other row is counted by its reason and
  -- left as it was.
  EXECUTE $q$
    WITH cand AS MATERIALIZED (
      SELECT h.id, h.model_version, h.vehicle_id, h.predicted_at, h.hours_remaining, h.current_bid,
             h.predicted_low, h.predicted_hammer, h.predicted_high, h.scored_at, h.actual_hammer
      FROM public.hammer_predictions h
      WHERE h.ctid >= $1 AND h.ctid < $2 AND h.auction_event_id IS NULL
    ), veh AS MATERIALIZED (
      SELECT DISTINCT vehicle_id FROM cand
    ), vslug AS MATERIALIZED (
      SELECT v.vehicle_id, s.slug
      FROM veh v
      CROSS JOIN LATERAL (
        SELECT DISTINCT u.slug
        FROM (
          SELECT lower(substring(x.listing_url FROM 'bringatrailer\.com/listing/([^/?#]+)')) AS slug
            FROM public.vehicles x WHERE x.id = v.vehicle_id
          UNION ALL
          SELECT lower(substring(e.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
            FROM public.auction_events e WHERE e.vehicle_id = v.vehicle_id
          UNION ALL
          SELECT lower(substring(o.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
            FROM public.vehicle_observations o
            WHERE o.vehicle_id = v.vehicle_id AND o.source_url ~ 'bringatrailer\.com/listing/'
        ) u
        WHERE u.slug IS NOT NULL
      ) s
    ), slugs AS MATERIALIZED (
      SELECT DISTINCT slug FROM vslug
    ), lotrows AS MATERIALIZED (
      SELECT s.slug, e.id AS ae_id, e.outcome, e.winning_bid, e.auction_end_date, e.updated_at
      FROM slugs s
      JOIN public.auction_events e
        ON lower(substring(e.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)')) = s.slug
    ), hammers AS MATERIALIZED (
      SELECT slug, count(DISTINCT winning_bid) FILTER (WHERE outcome = 'sold' AND winning_bid > 0) AS n_hammers
      FROM lotrows GROUP BY slug
    ), lot AS MATERIALIZED (
      SELECT DISTINCT ON (r.slug) r.slug, r.ae_id, r.outcome, r.winning_bid, r.auction_end_date, hm.n_hammers
      FROM lotrows r JOIN hammers hm ON hm.slug = r.slug
      ORDER BY r.slug, (r.outcome = 'sold' AND r.winning_bid > 0) DESC, r.updated_at DESC, r.ae_id
    ), sched AS MATERIALIZED (
      SELECT ma.slug, min(fr.sched_close) AS sched_close
      FROM (SELECT lower(m.external_auction_id) AS slug, m.vehicle_id
            FROM public.monitored_auctions m WHERE m.stream_state ? 'last_frame_received_at') ma
      JOIN lot lt ON lt.slug = ma.slug
      CROSS JOIN LATERAL (
        SELECT min(CASE WHEN o.structured_data ->> 'previous_scheduled_end' ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
                        THEN (o.structured_data ->> 'previous_scheduled_end')::timestamptz END) AS sched_close
        FROM public.vehicle_observations o
        WHERE o.vehicle_id = ma.vehicle_id AND o.extraction_method = 'bat_public_live_v1'
      ) fr
      GROUP BY ma.slug
    ), rowlots AS MATERIALIZED (
      SELECT c.id, vs.slug, lt.ae_id, lt.outcome, lt.winning_bid, lt.auction_end_date, lt.n_hammers, sc.sched_close,
             -- fits: the lot's close is within 48 h of the close the row recorded, and, when the lot sold, the bid the row saw
             -- is not above the hammer by more than 1% (a bid cannot pass the hammer, so such a row is about another lot).
             -- Not applied to lots that ended unsold: auction_events.high_bid of an unsold lot is the last high bid read, which
             -- can be older than the end.
             ((coalesce(sc.sched_close, lt.auction_end_date) IS NULL OR c.hours_remaining IS NULL
               OR abs(extract(epoch FROM (coalesce(sc.sched_close, lt.auction_end_date)
                                          - (c.predicted_at + c.hours_remaining * interval '1 hour')))) <= 172800)
              AND (NOT (lt.outcome = 'sold' AND lt.winning_bid > 0) OR c.current_bid <= lt.winning_bid * 1.01)) AS fits
      FROM cand c
      JOIN vslug vs ON vs.vehicle_id = c.vehicle_id
      JOIN lot lt ON lt.slug = vs.slug
      LEFT JOIN sched sc ON sc.slug = lt.slug
    ), vcount AS MATERIALIZED (
      SELECT vehicle_id, count(*) AS n_slugs FROM vslug GROUP BY vehicle_id
    ), agg AS MATERIALIZED (
      SELECT c.id,
             coalesce(max(vc.n_slugs), 0) AS n_slugs,
             count(rl.ae_id) AS n_lots,
             count(rl.ae_id) FILTER (WHERE rl.fits) AS n_ok,
             (array_agg(rl.slug) FILTER (WHERE rl.fits))[1] AS pick_slug
      FROM cand c
      LEFT JOIN vcount vc ON vc.vehicle_id = c.vehicle_id
      LEFT JOIN rowlots rl ON rl.id = c.id
      GROUP BY c.id
    ), judged AS MATERIALIZED (
      SELECT c.*, rl.slug, rl.ae_id, rl.winning_bid,
             CASE
               WHEN a.n_slugs = 0 THEN 'no_lot_key'
               WHEN a.n_lots = 0 THEN 'no_outcome'
               WHEN a.n_ok = 0 THEN 'lot_mismatch'
               WHEN a.n_ok >= 2 THEN 'lot_ambiguous'
               WHEN rl.n_hammers > 1 THEN 'lot_conflict'
               WHEN rl.outcome = 'sold' AND rl.winning_bid > 0 THEN 'sold'
               WHEN rl.outcome IN ('reserve_not_met', 'bid_to') THEN 'reserve_not_met'
               WHEN rl.outcome IN ('no_sale', 'cancelled', 'relisted') THEN 'no_sale'
               ELSE 'no_outcome'
             END AS verdict,
             CASE WHEN rl.sched_close IS NOT NULL THEN 'scheduled'
                  WHEN rl.auction_end_date IS NOT NULL THEN 'final'
                  WHEN c.hours_remaining IS NOT NULL THEN 'predicted' END AS close_basis,
             coalesce(rl.sched_close, rl.auction_end_date, c.predicted_at + c.hours_remaining * interval '1 hour') AS close_at
      FROM cand c
      JOIN agg a ON a.id = c.id
      LEFT JOIN rowlots rl ON rl.id = c.id AND a.n_ok = 1 AND rl.slug = a.pick_slug
    ), final AS MATERIALIZED (
      SELECT j.*,
             CASE WHEN j.verdict IN ('sold', 'reserve_not_met', 'no_sale') AND j.close_at IS NULL THEN 'no_close_clock'
                  WHEN j.verdict IN ('sold', 'reserve_not_met', 'no_sale') AND j.predicted_at > j.close_at THEN 'after_close'
                  ELSE j.verdict END AS result,
             (j.verdict = 'sold' AND j.close_at IS NOT NULL AND j.predicted_at <= j.close_at
              AND j.scored_at IS NULL AND j.actual_hammer IS NULL) AS grade
      FROM judged j
    ), upd AS (
      UPDATE public.hammer_predictions h
      SET auction_event_id = f.ae_id,
          lot_outcome = f.result,
          lot_close_at = f.close_at,
          lot_close_basis = f.close_basis,
          actual_hammer = CASE WHEN f.grade THEN f.winning_bid ELSE h.actual_hammer END,
          prediction_error_pct = CASE WHEN f.grade
            THEN round(((h.predicted_hammer - f.winning_bid) / f.winning_bid * 100)::numeric, 2) ELSE h.prediction_error_pct END,
          prediction_error_usd = CASE WHEN f.grade
            THEN (h.predicted_hammer - f.winning_bid)::numeric ELSE h.prediction_error_usd END,
          scored_at = CASE WHEN f.grade THEN now() ELSE h.scored_at END
      FROM final f
      WHERE h.ctid >= $1 AND h.ctid < $2
        AND h.id = f.id
        AND f.result IN ('sold', 'reserve_not_met', 'no_sale')
        AND h.auction_event_id IS NULL
      RETURNING f.slug, f.result, f.grade, f.close_basis,
                (f.result = 'sold' AND NOT f.grade AND h.actual_hammer IS DISTINCT FROM f.winning_bid) AS conflict,
                (f.result <> 'sold' AND NOT f.grade AND h.actual_hammer IS NOT NULL) AS conflict_unsold,
                (f.winning_bid BETWEEN f.predicted_low AND f.predicted_high) AS band_held
    )
    SELECT (SELECT count(*) FROM upd WHERE grade)::bigint AS graded,
           (SELECT count(*) FROM upd WHERE grade AND band_held)::bigint AS held,
           (SELECT count(*) FROM upd)::bigint AS written,
           (SELECT count(*) FROM upd WHERE result = 'sold' AND NOT grade)::bigint AS keyed_legacy,
           (SELECT count(*) FROM upd WHERE conflict OR conflict_unsold)::bigint AS grade_conflicts,
           (SELECT count(DISTINCT slug) FROM upd WHERE conflict OR conflict_unsold)::bigint AS grade_conflict_lots,
           (SELECT count(DISTINCT slug) FROM upd)::bigint AS lots,
           (SELECT count(*) FROM upd WHERE close_basis = 'scheduled')::bigint AS written_scheduled,
           (SELECT count(*) FROM upd WHERE close_basis = 'final')::bigint AS written_final,
           (SELECT count(*) FROM upd WHERE close_basis = 'predicted')::bigint AS written_predicted,
           (SELECT count(*) FROM upd WHERE grade AND close_basis = 'scheduled')::bigint AS graded_scheduled,
           (SELECT count(*) FROM upd WHERE grade AND close_basis = 'final')::bigint AS graded_final,
           (SELECT count(*) FROM upd WHERE grade AND close_basis = 'predicted')::bigint AS graded_predicted,
           (SELECT count(*) FROM upd WHERE result = 'reserve_not_met')::bigint AS skipped_reserve_not_met,
           (SELECT count(*) FROM upd WHERE result = 'no_sale')::bigint AS skipped_no_sale,
           count(*) FILTER (WHERE f.result = 'no_lot_key')::bigint AS skipped_no_lot_key,
           count(*) FILTER (WHERE f.result = 'no_outcome')::bigint AS skipped_no_outcome,
           count(*) FILTER (WHERE f.result = 'lot_ambiguous')::bigint AS skipped_lot_ambiguous,
           count(*) FILTER (WHERE f.result = 'lot_conflict')::bigint AS skipped_lot_conflict,
           count(*) FILTER (WHERE f.result = 'lot_mismatch')::bigint AS skipped_lot_mismatch,
           count(*) FILTER (WHERE f.result = 'no_close_clock')::bigint AS skipped_no_close_clock,
           count(*) FILTER (WHERE f.result = 'after_close')::bigint AS skipped_after_close,
           (SELECT count(*) FROM public.hammer_predictions h
            WHERE h.ctid >= $1 AND h.ctid < $2 AND h.auction_event_id IS NOT NULL)::bigint AS skipped_already_graded
    FROM final f
  $q$ INTO v_res USING v_lo, v_hi;

  -- hammer_predictions has no write-receipt trigger; record this writer's statement the way record_write_receipt does.
  IF v_res.written > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('hammer_predictions', 'UPDATE', v_res.written::integer, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;

  -- New tuple versions may have extended the heap; the walk is done only when it has passed the current end.
  v_blocks_after := pg_catalog.pg_relation_size('public.hammer_predictions') / current_setting('block_size')::bigint;

  -- Hand the caller's declared writer back for the rest of its transaction.
  PERFORM set_config('app.writer', coalesce(v_prev_writer, ''), true);

  RETURN jsonb_build_object(
    'graded', v_res.graded,
    'held', v_res.held,
    'written', v_res.written,
    'keyed_legacy', v_res.keyed_legacy,
    'grade_conflicts', v_res.grade_conflicts,
    'grade_conflict_lots', v_res.grade_conflict_lots,
    'lots', v_res.lots,
    'written_scheduled', v_res.written_scheduled,
    'written_final', v_res.written_final,
    'written_predicted', v_res.written_predicted,
    'graded_scheduled', v_res.graded_scheduled,
    'graded_final', v_res.graded_final,
    'graded_predicted', v_res.graded_predicted,
    'skipped_reserve_not_met', v_res.skipped_reserve_not_met,
    'skipped_no_sale', v_res.skipped_no_sale,
    'skipped_no_lot_key', v_res.skipped_no_lot_key,
    'skipped_no_outcome', v_res.skipped_no_outcome,
    'skipped_lot_ambiguous', v_res.skipped_lot_ambiguous,
    'skipped_lot_conflict', v_res.skipped_lot_conflict,
    'skipped_lot_mismatch', v_res.skipped_lot_mismatch,
    'skipped_no_close_clock', v_res.skipped_no_close_clock,
    'skipped_after_close', v_res.skipped_after_close,
    'skipped_already_graded', v_res.skipped_already_graded,
    'from_block', p_from_block,
    'next_block', v_next,
    'blocks_scanned', greatest(0, least(v_next, v_table_blocks) - p_from_block),
    'table_blocks', v_blocks_after,
    'remaining_blocks', greatest(0, v_blocks_after - v_next),
    'est_rows_remaining_to_scan', round(greatest(0, v_blocks_after - v_next) * v_rows_per_page),
    'done', v_next >= v_blocks_after OR v_next >= c_max_block
  );
END
$fn$;
