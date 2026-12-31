-- Codify the live public.assay_model_fold() as the watchdog changed it on 2026-12-16 at about 03:40 AST through the connector.
-- The 3-hour rule is tiered by priority: a pending or leased row at priority < 5 that carries the labor_logic_key reason at priority >= 4
-- counts as the planned labor re-fold drain, even when it also absorbed a low-urgency data signal. Data signals keep the 3-hour age rule.
-- No behaviour change on production: CREATE OR REPLACE with the live definition (prosrc md5 98489c24610912da95c337d775af4453).
-- Rollback: supabase/rollbacks/20261216080000_assay_model_fold_labor_tier_down.sql (the definition before the change).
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
  -- watchdog 2026-12-16: a row whose labor re-fold absorbed a low-urgency data signal (priority 9) keeps the labor tier (4)
  -- via least(); it drains with the labor queue, so classify by tier: labor_logic_key present and priority >= 4 = planned drain.
  select min(w.first_dirty_at) filter (where not ('labor_logic_key' = any(coalesce(w.reasons,'{}')) and w.priority >= 4)),
         min(w.first_dirty_at) filter (where 'labor_logic_key' = any(coalesce(w.reasons,'{}')) and w.priority >= 4),
         count(*) filter (where 'labor_logic_key' = any(coalesce(w.reasons,'{}')) and w.priority >= 4)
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
