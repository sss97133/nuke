-- model-fold-tick: cut the fixed reads every tick does before it folds anything.
--
-- The cron statement limit is 10 s (role default; a procedure that commits cannot carry its own). The tick's fold loop
-- is already time-boxed (budget_ms 4000 from the start of the call), but 2026-12-13 12:00-14:20Z 12 of 60 runs were
-- cut at 10 s and most of the rest took 5-9.9 s with claimed = 0: the steps before the loop used the whole budget.
-- Sampled tick 14:22Z (5.3 s, claimed 0): the call sat in IO/DataFileRead throughout; two minutes after a tick its pages
-- are out of cache again. The fixed reads:
--   model_fold_ticks WHERE status = 'running'      seq scan, 994 blocks read (29,636 rows) for 0 rows
--   model_fold_sweep: count(*) of pending rows     4,935 rows, 3,729 heap fetches, 3,530 buffers, to compare with 1,000
-- Now:
--   model_fold_ticks_running_idx (started_at) WHERE status = 'running'   the stale-tick statements read the index
--   model_fold_sweep reads up to the cap-th pending row and stops (705 buffers at cap 1,000), same decision
--   model_fold_work / model_fold_ticks vacuum after 2% dead or inserted rows, so the pending index answers without
--   heap fetches
-- The tick procedure, its config row, its schedule and the 10 s limit are unchanged.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- 8 MB table; the build holds writes to it for well under a second.
CREATE INDEX IF NOT EXISTS model_fold_ticks_running_idx ON public.model_fold_ticks (started_at) WHERE status = 'running';

ALTER TABLE public.model_fold_work SET (autovacuum_vacuum_scale_factor = 0.02, autovacuum_vacuum_insert_scale_factor = 0.02);
ALTER TABLE public.model_fold_ticks SET (autovacuum_vacuum_scale_factor = 0.02, autovacuum_vacuum_insert_scale_factor = 0.02);

CREATE OR REPLACE FUNCTION public.model_fold_sweep(p_key text, p_cfg jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  s text; c public.model_fold_cursor; v_ids uuid[]; v_last uuid; n_q int; total int := 0; out jsonb := '{}';
  v_step int; v_gen int; v_lo int; v_hi int;
  v_scan int := coalesce((p_cfg ->> 'sweep_scan')::int, 2000);
  v_settle int := coalesce((p_cfg ->> 'settle_seconds')::int, 300);
begin
  for s in select fs.scope from public.model_fold_scopes fs where fs.sweep order by fs.ord, fs.scope loop  -- model_fold_scope_rows_v1
    insert into public.model_fold_cursor (scope) values (s) on conflict do nothing;
    select * into c from public.model_fold_cursor where scope = s for update;
    -- Snapshot refresh is chunked by model-year bucket (the (lower(make), year) index), 21 buckets of at most about 3,000 Pontiac rows, so one step stays well
    -- under the cron statement timeout even when its heap pages are cold (10 buckets of up to 9,500 rows took 8-11 s cold); the new generation replaces the old one only after its last bucket.
    if c.snap_step is not null or (c.cursor is null and (c.snapshot_at is null
        or c.snapshot_at < now() - make_interval(hours => coalesce((p_cfg ->> 'snapshot_max_age_hours')::int, 6)))) then
      v_step := coalesce(c.snap_step, 0);
      v_gen := case when c.snap_step is null then c.snap_gen + 1 else c.snap_gen end;
      v_lo := (array[-32768, 1955, 1960, 1964, 1965, 1966, 1967, 1968, 1969, 1970, 1971, 1973, 1976, 1978, 1979, 1980, 1982, 1989, 1995, 2002, null])[v_step + 1];
      v_hi := (array[1954, 1959, 1963, 1964, 1965, 1966, 1967, 1968, 1969, 1970, 1972, 1975, 1977, 1978, 1979, 1981, 1988, 1994, 2001, 32767, null])[v_step + 1];
      insert into public.model_fold_scope_members as m (scope, vehicle_id, gen)
      select s, v.id, v_gen from public.vehicles v
       where lower(v.make) = public.model_fold_scope_make(s)
         and (case when v_step = 20 then v.year is null else v.year between v_lo and v_hi end)
         and v.id::text not like '9cf5b7a4%'
         and public.model_fold_scope_of(v.make, v.model, v.vin, v.year) = s
      on conflict (scope, vehicle_id) do update set gen = excluded.gen;
      get diagnostics n_q = row_count;
      if v_step < 20 then
        update public.model_fold_cursor set snap_step = v_step + 1, snap_gen = v_gen, updated_at = now() where scope = s;
      else
        delete from public.model_fold_scope_members where scope = s and gen <> v_gen;
        update public.model_fold_cursor set snap_step = null, snap_gen = v_gen, snapshot_at = now(), verified_key = null,
               snapshot_n = (select count(*) from public.model_fold_scope_members where scope = s), updated_at = now()
         where scope = s;
      end if;
      out := out || jsonb_build_object(s, jsonb_build_object('snapshot_step', v_step, 'rows', n_q));
      return out || jsonb_build_object('_queued', total, '_snapshot', true);
    end if;
    if c.cursor is null and c.verified_key is not distinct from p_key then continue; end if;
    -- A new full pass (logic changed) starts at most every min_pass_hours; signalled vehicles still fold right away.
    if c.cursor is null and c.pass_started_at > now() - make_interval(hours => coalesce((p_cfg ->> 'min_pass_hours')::int, 6)) then
      continue;
    end if;
    -- Only whether the cap is reached matters: stop reading at the cap-th pending row. The full count read every
    -- pending row on every tick (4,935 rows, 3,729 heap fetches, 3,530 buffers on 2026-12-13), cold most ticks.
    if coalesce((p_cfg ->> 'sweep_pending_cap')::int, 1000) <= 0
       or exists (select 1 from public.model_fold_work where state = 'pending' and priority >= 5
                  offset greatest(coalesce((p_cfg ->> 'sweep_pending_cap')::int, 1000), 1) - 1 limit 1) then continue; end if;
    select array_agg(vehicle_id order by vehicle_id) into v_ids from (
      select m.vehicle_id from public.model_fold_scope_members m
       where m.scope = s and m.vehicle_id > coalesce(c.cursor, '00000000-0000-0000-0000-000000000000'::uuid)
       order by m.vehicle_id limit v_scan) z;
    v_last := v_ids[cardinality(v_ids)];
    insert into public.model_fold_work as w (vehicle_id, priority, reasons, first_dirty_at, dirty_at, next_attempt_at)
    select x, 5, array['sweep'], now() - make_interval(secs => v_settle), now() - make_interval(secs => v_settle), now()
      from unnest(coalesce(v_ids, '{}')) x
     where not exists (select 1 from public.model_fold_work w2 where w2.vehicle_id = x
                         and (w2.state in ('pending','leased') or (w2.folded_key is not distinct from p_key and (c.forced_at is null or w2.folded_at >= c.forced_at))
                              or (w2.state = 'dead' and w2.updated_at > now() - interval '1 day')))
    on conflict (vehicle_id) do update set state = 'pending', priority = 5, reasons = array['sweep'],
      first_dirty_at = excluded.first_dirty_at, dirty_at = excluded.dirty_at, next_attempt_at = now(), attempts = 0,
      updated_at = now()
     where w.state = 'done' or (w.state = 'dead' and w.updated_at <= now() - interval '1 day');
    get diagnostics n_q = row_count;
    total := total + n_q;
    if coalesce(cardinality(v_ids), 0) < v_scan then
      update public.model_fold_cursor set cursor = null, cycle = cycle + 1, wrapped_at = now(),
             -- a pass that started this tick (single chunk) is verified too
             verified_key = case when c.cursor is null or pass_key is not distinct from p_key then p_key end,
             pass_started_at = case when c.cursor is null then now() else pass_started_at end,
             pass_key = null, enqueued_total = enqueued_total + n_q, updated_at = now() where scope = s;
    else
      update public.model_fold_cursor set cursor = v_last,
             pass_key = case when c.cursor is null then p_key when pass_key is distinct from p_key then null else pass_key end,
             pass_started_at = case when c.cursor is null then now() else pass_started_at end,
             enqueued_total = enqueued_total + n_q, updated_at = now() where scope = s;
    end if;
    out := out || jsonb_build_object(s, jsonb_build_object('scanned', coalesce(cardinality(v_ids), 0), 'queued', n_q));
  end loop;
  return out || jsonb_build_object('_queued', total);
end $function$;

COMMIT;
