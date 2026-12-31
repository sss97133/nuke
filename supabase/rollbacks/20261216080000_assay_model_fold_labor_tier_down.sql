-- Rollback of 20261216080000_assay_model_fold_labor_tier.sql: restores the assay_model_fold definition from before the 2026-12-16 change
-- (backup_assay_model_fold_20261216.sql), where only rows whose reasons are labor_logic_key alone count as the planned labor drain.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

CREATE OR REPLACE FUNCTION public.assay_model_fold()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare f record; v_yield boolean; v_data_dirty timestamptz; v_labor_dirty timestamptz; v_labor_n bigint;
begin
  select * into f from public.model_fold_freshness;
  if not f.enabled then return jsonb_build_object('enabled', false); end if;
  -- The newest tick skipped for auction closes under 2 minutes ago: the loop is yielding on purpose (auction_close_yield),
  -- so no ok tick and waiting signalled work are expected until the window is empty.
  select coalesce(t.status = 'skipped' and t.skip_reason like 'auction closes:%' and t.started_at > now() - interval '2 minutes', false)
    into v_yield
    from (select status, skip_reason, started_at from public.model_fold_ticks order by started_at desc limit 1) t;
  v_yield := coalesce(v_yield, false);
  if not v_yield and (f.last_ok_tick_at is null or f.last_ok_tick_at < now() - interval '15 minutes') then
    raise exception 'model_fold stale: last ok tick %', coalesce(f.last_ok_tick_at::text, 'never');
  end if;
  -- watchdog 2026-12-14: a labor_logic_key re-fold (logic change, enqueued at priority 4 by design) is a planned drain,
  -- not stuck data signals. Data signals keep the 3h age rule; a labor-only re-fold raises only when it is not draining.
  select min(w.first_dirty_at) filter (where not (coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0)),
         min(w.first_dirty_at) filter (where coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0),
         count(*) filter (where coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0)
    into v_data_dirty, v_labor_dirty, v_labor_n
    from public.model_fold_work w where w.state in ('pending','leased') and w.priority < 5;
  if not v_yield and v_data_dirty < now() - interval '3 hours' then
    raise exception 'model_fold backlog: signalled work dirty since %', v_data_dirty;
  end if;
  if not v_yield and v_labor_dirty < now() - interval '3 hours' and f.folded_last_hour = 0 then
    raise exception 'model_fold labor re-fold not draining: % waiting since %, 0 folded last hour', v_labor_n, v_labor_dirty;
  end if;
  if f.dead > 50 then raise exception 'model_fold dead letters: %', f.dead; end if;
  if f.bad_ticks_1h >= 5 then raise exception 'model_fold bad ticks in last hour: %', f.bad_ticks_1h; end if;
  return jsonb_build_object('ok', true, 'pending', f.pending, 'dead', f.dead, 'folded_last_hour', f.folded_last_hour,
                            'signals_waiting', f.signals_waiting, 'last_ok_tick_at', f.last_ok_tick_at,
                            'labor_refold_waiting', v_labor_n, 'labor_refold_since', v_labor_dirty)
         || case when v_yield then jsonb_build_object('yielding_to_closes', true, 'oldest_signal_dirty_at', f.oldest_signal_dirty_at)
                 else '{}'::jsonb end;
end $function$
;

COMMIT;
