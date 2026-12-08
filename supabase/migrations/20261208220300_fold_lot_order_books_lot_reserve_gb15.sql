-- GB-15 round 3 (2026-12-08). fold-lot-order-books reserves a per-lot budget.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- GB-15 r3 (2026-12-08): fold-lot-order-books reserves a per-lot budget. The old loop only checked the clock
-- before a lot, so one slow lot (IO stall) pushed the call past the 10 s role limit and the whole run rolled back.
-- Now each lot must fit: elapsed + reserve <= budget, where reserve = max(300 ms, 2 x the slowest lot so far this run,
-- 3 ms x bids^2 / 100 for the O(bids^2) book self-join). The job also gets its own 20 s statement_timeout as headroom.
CREATE OR REPLACE FUNCTION public.fold_lot_order_books(p_budget_ms integer DEFAULT 6000, p_closed_days integer DEFAULT 3, p_max_lots integer DEFAULT 400)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer constant text := 'fold-lot-order-books';
  v_start timestamptz := clock_timestamp();
  v_budget integer := least(greatest(coalesce(p_budget_ms, 6000), 500), 8000);
  v_days integer := least(greatest(coalesce(p_closed_days, 3), 0), 30);
  v_max integer := least(greatest(coalesce(p_max_lots, 400), 1), 2000);
  r record;
  v_res jsonb;
  v_lots integer := 0;
  v_rows bigint := 0;
  v_left integer := 0;
  v_t timestamptz;
  v_lot_ms numeric;
  v_slowest numeric := 0;
  v_reserve numeric;
  v_elapsed numeric;
BEGIN
  FOR r IN
    SELECT ae.id, coalesce(ae.total_bids, 0) AS bids
    FROM public.auction_events ae
    LEFT JOIN public.lot_order_book_state s ON s.auction_event_id = ae.id
    WHERE ae.source IN ('bat', 'bringatrailer')
      AND ae.auction_end_date > now() - make_interval(days => v_days)
      AND ae.auction_end_date < now() + interval '10 days'
      AND (s.auction_event_id IS NULL
           OR (NOT s.is_final AND (ae.updated_at IS DISTINCT FROM s.lot_updated_at
                                   OR s.folded_at < now() - interval '6 hours')))
    ORDER BY abs(extract(epoch FROM (ae.auction_end_date - now())))
    LIMIT v_max + 1
  LOOP
    v_elapsed := extract(epoch FROM (clock_timestamp() - v_start)) * 1000;
    v_reserve := greatest(300, 2 * v_slowest, 0.03 * r.bids * r.bids);
    IF v_lots >= v_max OR v_elapsed + v_reserve > v_budget THEN
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    v_t := clock_timestamp();
    v_res := public.fold_lot_order_book(r.id);
    v_lot_ms := extract(epoch FROM (clock_timestamp() - v_t)) * 1000;
    v_slowest := greatest(v_slowest, v_lot_ms);
    v_lots := v_lots + 1;
    v_rows := v_rows + coalesce((v_res->>'bids_folded')::bigint, 0);
  END LOOP;

  IF v_rows > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('lot_order_book', 'INSERT', v_rows::integer, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;

  RETURN jsonb_build_object('lots_folded', v_lots, 'rows_written', v_rows, 'more_waiting', v_left > 0,
    'ms', round(extract(epoch FROM (clock_timestamp() - v_start)) * 1000), 'budget_ms', v_budget,
    'slowest_lot_ms', round(v_slowest), 'closed_days', v_days, 'max_lots', v_max);
END
$function$;
SELECT cron.alter_job(j.jobid, command := $c$SET statement_timeout = '20s'; SELECT public.fold_lot_order_books(6000, 3, 400);$c$) FROM cron.job j WHERE j.jobname = 'fold-lot-order-books';
