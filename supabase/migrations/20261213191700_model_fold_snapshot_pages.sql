-- model_fold_sweep(): the membership snapshot is read a bounded page at a time.
-- Measured 2026-12-13: model-fold-tick failed at 17:00:07Z and 17:12:02Z, both "canceling statement due to statement
-- timeout" inside the snapshot step (one model-year bucket of a make, up to about 3,000 rows, each a cold heap read
-- plus model_fold_scope_of) at the 10 s limit; each step succeeded on the retry once its pages were warm. The refresh
-- runs every 6 hours, so the failures came back with it.
--   model_fold_cursor   snap_model, snap_id: where the running refresh is in (lower(model), id) order
--   model_fold_sweep()  one step = at most snapshot_page (1,000) rows by idx_vehicles_lower_make_model_id
--                       (Index Cond: lower(make) = $1 AND ROW(lower(model), id) > ROW($2, $3), generic plan read on
--                       production); 27,428 Pontiac rows = 28 steps, one a tick. The rest of the function is unchanged.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.model_fold_cursor
  ADD COLUMN IF NOT EXISTS snap_model text,
  -- guardrail-allow(center-key-fk): model_fold_cursor.snap_id: a keyset position in the running snapshot refresh (the last vehicles.id read), cleared when the refresh ends; a position must survive that vehicle's deletion, so no foreign key.
  ADD COLUMN IF NOT EXISTS snap_id uuid;
COMMENT ON COLUMN public.model_fold_cursor.snap_step IS 'Running snapshot refresh: 0 = walking vehicles with a model in (lower(model), id) order, 1 = walking vehicles with no model by id; NULL = no refresh running.';

-- A refresh that was mid-way through the old year buckets starts again from the first page of the same generation.
UPDATE public.model_fold_cursor SET snap_step = 0, snap_model = NULL, snap_id = NULL, updated_at = now() WHERE snap_step IS NOT NULL;

CREATE OR REPLACE FUNCTION public.model_fold_sweep(p_key text, p_cfg jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  s text; c public.model_fold_cursor; v_ids uuid[]; v_last uuid; n_q int; total int := 0; out jsonb := '{}';
  v_step int; v_gen int; v_mk text; v_model text; v_read int;
  v_page int := greatest(coalesce((p_cfg ->> 'snapshot_page')::int, 1000), 1);
  v_scan int := coalesce((p_cfg ->> 'sweep_scan')::int, 2000);
  v_settle int := coalesce((p_cfg ->> 'settle_seconds')::int, 300);
begin
  for s in select fs.scope from public.model_fold_scopes fs where fs.sweep order by fs.ord, fs.scope loop  -- model_fold_scope_rows_v1
    insert into public.model_fold_cursor (scope) values (s) on conflict do nothing;
    select * into c from public.model_fold_cursor where scope = s for update;
    -- Snapshot refresh reads the make's vehicles a page at a time in (lower(model), id) order, the order of
    -- idx_vehicles_lower_make_model_id, so one step is at most snapshot_page rows whatever the make's size (a model-year
    -- bucket of up to 3,000 cold rows hit the 10 s statement limit twice on 2026-12-13). snap_step 0 walks the named
    -- models, 1 the rows with no model; the new generation replaces the old one only after the last page.
    if c.snap_step is not null or (c.cursor is null and (c.snapshot_at is null
        or c.snapshot_at < now() - make_interval(hours => coalesce((p_cfg ->> 'snapshot_max_age_hours')::int, 6)))) then
      v_step := coalesce(c.snap_step, 0);
      v_gen := case when c.snap_step is null then c.snap_gen + 1 else c.snap_gen end;
      v_mk := public.model_fold_scope_make(s);
      if v_step = 0 then
        with page as materialized (
          select v.id, v.make, v.model, v.vin, v.year, lower(v.model) as lm from public.vehicles v
           where lower(v.make) = v_mk
             and (lower(v.model), v.id) > (coalesce(c.snap_model, ''), coalesce(c.snap_id, '00000000-0000-0000-0000-000000000000'::uuid))
           order by lower(v.model), v.id limit v_page
        ), put as (
          insert into public.model_fold_scope_members as m (scope, vehicle_id, gen)
          select s, p.id, v_gen from page p
           where p.id::text not like '9cf5b7a4%' and public.model_fold_scope_of(p.make, p.model, p.vin, p.year) = s
          on conflict (scope, vehicle_id) do update set gen = excluded.gen
          returning 1
        )
        select (select count(*) from page), (select count(*) from put), z.lm, z.id into v_read, n_q, v_model, v_last
          from (select 1) one left join lateral (select p.lm, p.id from page p order by p.lm desc, p.id desc limit 1) z on true;
      else
        with page as materialized (
          select v.id, v.make, v.model, v.vin, v.year from public.vehicles v
           where lower(v.make) = v_mk and lower(v.model) is null
             and v.id > coalesce(c.snap_id, '00000000-0000-0000-0000-000000000000'::uuid)
           order by v.id limit v_page
        ), put as (
          insert into public.model_fold_scope_members as m (scope, vehicle_id, gen)
          select s, p.id, v_gen from page p
           where p.id::text not like '9cf5b7a4%' and public.model_fold_scope_of(p.make, p.model, p.vin, p.year) = s
          on conflict (scope, vehicle_id) do update set gen = excluded.gen
          returning 1
        )
        select (select count(*) from page), (select count(*) from put), null::text, (select max(p.id::text)::uuid from page p)
          into v_read, n_q, v_model, v_last;
      end if;
      if v_read >= v_page then
        update public.model_fold_cursor set snap_step = v_step, snap_gen = v_gen, snap_model = v_model, snap_id = v_last, updated_at = now()
         where scope = s;
      elsif v_step = 0 then
        update public.model_fold_cursor set snap_step = 1, snap_gen = v_gen, snap_model = null, snap_id = null, updated_at = now() where scope = s;
      else
        delete from public.model_fold_scope_members where scope = s and gen <> v_gen;
        update public.model_fold_cursor set snap_step = null, snap_model = null, snap_id = null, snap_gen = v_gen, snapshot_at = now(),
               verified_key = null,
               snapshot_n = (select count(*) from public.model_fold_scope_members where scope = s), updated_at = now()
         where scope = s;
      end if;
      out := out || jsonb_build_object(s, jsonb_build_object('snapshot_step', v_step, 'read', v_read, 'rows', n_q));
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
