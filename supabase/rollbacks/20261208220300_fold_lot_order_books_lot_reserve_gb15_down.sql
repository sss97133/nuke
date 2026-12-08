-- Rollback for 20261208220300_fold_lot_order_books_lot_reserve_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
CREATE OR REPLACE FUNCTION public.fold_lot_order_books(p_budget_ms integer DEFAULT 7000, p_closed_days integer DEFAULT 3, p_max_lots integer DEFAULT 400)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer constant text := 'fold-lot-order-books';
  v_start timestamptz := clock_timestamp();
  -- The job runs under the role's default statement_timeout (postgres 10 s), which is never raised: the budget stays under it.
  v_budget integer := least(greatest(coalesce(p_budget_ms, 7000), 500), 8000);
  v_days integer := least(greatest(coalesce(p_closed_days, 3), 0), 30);
  v_max integer := least(greatest(coalesce(p_max_lots, 400), 1), 2000);
  r record;
  v_res jsonb;
  v_lots integer := 0;
  v_rows bigint := 0;
  v_left integer := 0;
BEGIN
  FOR r IN
    SELECT ae.id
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
    IF v_lots >= v_max
       OR extract(epoch FROM (clock_timestamp() - v_start)) * 1000 >= v_budget THEN
      v_left := v_left + 1;
      CONTINUE;
    END IF;
    v_res := public.fold_lot_order_book(r.id);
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
    'closed_days', v_days, 'max_lots', v_max);
END
$function$;
SELECT cron.alter_job(j.jobid, command := 'SELECT public.fold_lot_order_books(5000, 3, 400);') FROM cron.job j WHERE j.jobname = 'fold-lot-order-books';
