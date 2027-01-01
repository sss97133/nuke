-- assay_agent_usage(): the same question about unfiled photo reads, asked of the day's receipts first.
--
-- Job agent-usage-watch timed out at 20 s on every run from 2026-12-31 20:43Z: the plan walked every photo with an owner and
-- looked its receipts up one by one. The query below took 55 ms on production at 2027-01-01 00:52Z. Nothing else changes.
-- Undo: supabase/rollbacks/20270101051500_agent_usage_watch_reads_receipts_first_down.sql. Contract: supabase/sql/test_api_usage_per_call.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

create or replace function public.assay_agent_usage(p_raise boolean default true)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  v_since timestamptz;
  v_keys integer; v_unrecorded integer; v_key uuid;
  v_calls integer; v_open integer; v_reads integer; v_receipt bigint;
  v_reasons text[] := '{}'; v_out jsonb;
begin
  select (c.config_value ->> 'calls_since')::timestamptz into v_since from public.platform_config c where c.config_key = 'agent_usage';
  if v_since is null then v_reasons := v_reasons || 'platform_config agent_usage has no calls_since'::text; end if;

  -- The limiter stamps the key and writes the row in one transaction, so the two carry the same clock.
  select count(*), count(*) filter (where not u.recorded), (array_agg(u.id order by u.last_used_at desc) filter (where not u.recorded))[1]
    into v_keys, v_unrecorded, v_key
    from (select k.id, k.last_used_at,
                 exists (select from public.api_usage_logs l where l.api_key_id = k.id and l."timestamp" >= k.last_used_at) as recorded
            from public.api_keys k
           where k.user_id is not null and k.last_used_at > greatest(v_since, now() - interval '1 day')) u;
  if v_unrecorded > 0 then
    v_reasons := v_reasons || format('%s of %s keys used in the last day have no usage row for their last call (newest: key %s)', v_unrecorded, v_keys, v_key);
  end if;

  -- The connector and the photo API always report what came back, from half an hour after this file was applied: the
  -- functions that do it deploy after it.
  select count(*), count(*) filter (where l.outcome is null) into v_calls, v_open
    from public.api_usage_logs l
   where l.api_key_id is not null and l.resource in ('mcp-connector', 'vision') and l.units > 0
     and l."timestamp" > greatest(v_since + interval '30 minutes', now() - interval '1 day')
     and l."timestamp" < now() - interval '10 minutes';
  if v_calls >= 5 and v_open * 2 > v_calls then
    v_reasons := v_reasons || format('%s of %s calls to the connector and the photo API in the last day never reported a result', v_open, v_calls);
  end if;

  -- Photo reads: the trigger files them, agent_usage_tick files what it missed within 10 minutes.
  -- Receipts first, by (stage, observed_at): a day holds about a hundred. OFFSET 0 and MATERIALIZED keep the planner from
  -- starting at every photo that has an owner.
  with r as materialized (
    select x.id, x.image_id
      from public.image_pipeline_stages s
     cross join lateral (
       select q.id, q.image_id, q.stage, q.outcome, q.error_class, q.detail
         from public.image_stage_receipts q
        where q.stage = s.stage and q.observed_at > now() - interval '1 day' and q.observed_at < now() - interval '30 minutes'
       offset 0) x
     where s.uses_model and public.stage_receipt_usage_outcome(x.stage, x.outcome, x.error_class, x.detail) is not null
       and not exists (select from public.api_usage_logs l where l.receipt_id = x.id)
  )
  select count(*), max(r.id) into v_reads, v_receipt
    from r
   where exists (select from public.vehicle_images i where i.id = r.image_id and i.user_id is not null);
  if v_reads > 0 then
    v_reasons := v_reasons || format('%s photo reads in the last day have no usage row (newest: receipt %s)', v_reads, v_receipt);
  end if;

  v_out := jsonb_build_object('assayed_at', now(), 'calls_since', v_since, 'keys_used', v_keys, 'keys_unrecorded', v_unrecorded,
                              'calls', v_calls, 'calls_open', v_open, 'reads_unfiled', v_reads, 'reasons', to_jsonb(v_reasons));
  if p_raise and cardinality(v_reasons) > 0 then
    raise exception 'agent usage: %', array_to_string(v_reasons, '; ');
  end if;
  return v_out;
end $fn$;
