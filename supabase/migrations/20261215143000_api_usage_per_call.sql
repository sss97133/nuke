-- Every call made with a key, and every tool a connected assistant runs, is a usage row that names the agent.
--
-- Before (2026-12-15): check_api_key_rate_limit counted each call against the key and kept nothing but last_used_at. An
-- account sent 321 photo batches in a week and api_usage_logs holds none of them; an assistant's tool calls left no row.
--
-- 1. api_key_agent(key): the agent a key belongs to. An 'oauth' key is a connected assistant's hourly token, so it is the
--    agent that signed in; any other key is the person's own code.
-- 2. open_api_usage(key, endpoint): writes the row when the limiter lets a person's key through. It can never refuse a
--    call: whatever goes wrong, the caller is let in and the reason is a warning.
-- 3. finish_api_usage(row, ...): the function that served the call says what came back, once.
-- 4. check_api_key_rate_limit: same decisions, same answers, plus usage_id and agent on an allowed call.
-- 5. assay_agent_usage(): fails when a key was used, or a photo was read, and no row says so. Job agent-usage-watch.
-- 6. my_agent_usage: an API call is listed as its function and its action ('vision batch', 'vehicles create'). A tool and a
--    photo stage already say what they are.
--
-- The readers are in 20261215131500_agent_usage.sql, which this needs: they count no row of 0 units and list what was
-- asked. Tables touched: api_usage_logs (one index, rows from now on), platform_config (one row).
-- Contract: supabase/sql/test_api_usage_per_call.sql.
-- Revert: supabase/sql/revert_20261215143000_api_usage_per_call.sql.
begin;
set local statement_timeout = '60s';
set local lock_timeout = '2s';

do $guard$
declare
  v_live text := (select prosrc from pg_proc where oid = 'public.check_api_key_rate_limit(text, text)'::regprocedure);
  v_reader text := coalesce((select prosrc from pg_proc where oid = to_regprocedure('public.my_agent_usage(integer, text)')), '');
  v_line constant text := $t$select l.agent, l.action, l."timestamp" as at,$t$;
begin
  if md5(v_live) <> '712d683e0b5586bbfef0b0f0833a534e' and v_live !~ 'open_api_usage' then
    raise exception 'check_api_key_rate_limit drifted from the reviewed body (%); rebuild this migration on it', md5(v_live);
  end if;
  -- The readers that count these rows, with the line the last step changes there once (or already changed by this file).
  if length(v_reader) - length(replace(v_reader, v_line, '')) <> length(v_line) and position($t$l.resource || ' ' || l.action$t$ in v_reader) = 0 then
    raise exception 'my_agent_usage is not the one 20261215131500_agent_usage.sql defines: apply that file first, or rebuild this one on the newer reader';
  end if;
end $guard$;

create or replace function public.api_key_agent(p_key_id uuid)
returns text language sql stable security definer set search_path to 'public', 'pg_temp' as $fn$
  select case when k.key_prefix <> 'oauth' then 'api'
              else coalesce((select public.assistant_platform_key(s.redirect_uri, c.client_name, null)
                               from public.oauth_login_sessions s
                               join public.oauth_clients c on c.client_id = s.client_id
                              where s.access_key_id = k.id
                              order by s.completed_at desc nulls last limit 1), 'other') end
    from public.api_keys k where k.id = p_key_id
$fn$;
comment on function public.api_key_agent(uuid) is
  'assistant_platforms.key for an API key: the connected assistant whose token it is, or api for a key the person made.';
revoke all on function public.api_key_agent(uuid) from public, anon, authenticated;
grant execute on function public.api_key_agent(uuid) to service_role;

create or replace function public.open_api_usage(p_key_id uuid, p_endpoint text)
returns jsonb language plpgsql security definer
set search_path to 'public', 'pg_temp' set lock_timeout to '500ms' as $fn$
declare
  -- 'mcp-connector:submit_observation' is the function, then what it was asked. The second part can be a caller's own text.
  v_resource text := coalesce(nullif(left(split_part(coalesce(p_endpoint, ''), ':', 1), 80), ''), 'api');
  v_action text := coalesce(nullif(left(regexp_replace(split_part(coalesce(p_endpoint, ''), ':', 2), '[^A-Za-z0-9_./-]', '', 'g'), 80), ''), 'call');
  v_user uuid; v_agent text; v_is_call boolean; v_id uuid;
begin
  select k.user_id into v_user from public.api_keys k where k.id = p_key_id;
  v_agent := public.api_key_agent(p_key_id);
  -- A key that belongs to no person has nobody to show its usage to.
  if v_user is null then return jsonb_build_object('agent', v_agent); end if;

  -- Passing the limiter is not always a call. These are steps of one, and their row counts no units:
  v_is_call := not (
       v_action = 'recheck'                                                       -- the same request, asked again before it commits
    or (v_resource = 'mcp-connector' and (v_action in ('initialize', 'ping') or v_action ~ '/'))  -- an assistant saying hello
    or exists (                                                                   -- a tool passing the caller's key on to the function that does it
          select from public.api_usage_logs l
           where (l.action, v_resource) in (('submit_vehicle_event', 'events'), ('accounting_books', 'ingest-observation'))
             and l.api_key_id = p_key_id and l.resource = 'mcp-connector' and l.outcome is null
             and l."timestamp" > now() - interval '1 minute'));
  insert into public.api_usage_logs (user_id, api_key_id, resource, action, agent, unit, units, units_done, outcome, paid_by)
  values (v_user, p_key_id, v_resource, v_action, v_agent, 'call',
          case when v_is_call then 1 else 0 end, case when v_is_call then null else 0 end, case when v_is_call then null else 'done' end,
          case when v_agent = 'api' then 'api' when v_agent <> 'other' then 'own_plan' end)
  returning id into v_id;
  return jsonb_build_object('usage_id', v_id, 'agent', v_agent);
exception when others then
  raise warning 'no usage row for a call with key %: % %', p_key_id, sqlstate, sqlerrm;
  return '{}'::jsonb;
end $fn$;
comment on function public.open_api_usage(uuid, text) is
  'Writes the api_usage_logs row each time a person''s key passes the limiter and returns {usage_id, agent}. p_endpoint is the function, or function:what-it-was-asked. units is 1 for a call and 0 for a step of one (a handshake, a second look at the same request, the connector passing the key on). Never raises: a call is let through whether or not its row could be written. Caller: check_api_key_rate_limit.';
revoke all on function public.open_api_usage(uuid, text) from public, anon, authenticated;
grant execute on function public.open_api_usage(uuid, text) to service_role;

create or replace function public.finish_api_usage(p_usage_id uuid, p_outcome text, p_action text default null, p_resource_id text default null,
  p_unit text default null, p_units integer default null, p_units_done integer default null, p_model text default null,
  p_ms integer default null)
returns boolean language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
begin
  -- Once: a finished row is a record of what happened and is not rewritten.
  update public.api_usage_logs u
     set outcome = p_outcome,
         action = coalesce(nullif(left(p_action, 80), ''), u.action),
         resource_id = coalesce(nullif(left(p_resource_id, 200), ''), u.resource_id),
         unit = coalesce(p_unit, u.unit), units = coalesce(p_units, u.units),
         units_done = coalesce(p_units_done, case when p_outcome = 'done' then coalesce(p_units, u.units) else 0 end),
         model = nullif(left(p_model, 120), ''), response_time_ms = p_ms
   where u.id = p_usage_id and u.api_key_id is not null and u.receipt_id is null and u.outcome is null;
  return found;
end $fn$;
comment on function public.finish_api_usage(uuid, text, text, text, text, integer, integer, text, integer) is
  'The function that served a call records what came back: outcome (done, failed, plan_limit), what it was asked, the record it filed, units asked and done, model, milliseconds. Works once per row. A row nobody finished keeps outcome NULL: the call was let in and no result was reported.';
revoke all on function public.finish_api_usage(uuid, text, text, text, text, integer, integer, text, integer) from public, anon, authenticated;
grant execute on function public.finish_api_usage(uuid, text, text, text, text, integer, integer, text, integer) to service_role;

create or replace function public.check_api_key_rate_limit(p_key_hash text, p_endpoint text default null::text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
DECLARE
  v_key   RECORD;
  v_now   TIMESTAMPTZ := NOW();
  v_reset TIMESTAMPTZ;
  v_retry INT;
BEGIN
  SELECT id, user_id, scopes, is_active, rate_limit_per_hour,
         rate_limit_remaining, rate_limit_reset_at, expires_at
    INTO v_key
    FROM api_keys
   WHERE key_hash = p_key_hash
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('allowed', false, 'error', 'invalid_key');
  END IF;

  IF NOT v_key.is_active THEN
    RETURN jsonb_build_object('allowed', false, 'error', 'key_inactive');
  END IF;

  IF v_key.expires_at IS NOT NULL AND v_key.expires_at < v_now THEN
    RETURN jsonb_build_object('allowed', false, 'error', 'key_expired');
  END IF;

  -- Window roll-over.
  IF v_key.rate_limit_reset_at IS NULL OR v_key.rate_limit_reset_at < v_now THEN
    v_reset := v_now + INTERVAL '1 hour';
    UPDATE api_keys
       SET rate_limit_remaining = GREATEST(rate_limit_per_hour - 1, 0),
           rate_limit_reset_at  = v_reset,
           last_used_at         = v_now
     WHERE id = v_key.id;
    RETURN jsonb_build_object(
      'allowed',   true,
      'remaining', GREATEST(v_key.rate_limit_per_hour - 1, 0),
      'reset_at',  v_reset,
      'scopes',    v_key.scopes,
      'user_id',   v_key.user_id,
      'agent_registration_id', NULL,
      'key_id',    v_key.id
    ) || coalesce(public.open_api_usage(v_key.id, p_endpoint), '{}'::jsonb);
  END IF;

  -- Within window.
  IF v_key.rate_limit_remaining <= 0 THEN
    v_retry := GREATEST(EXTRACT(EPOCH FROM (v_key.rate_limit_reset_at - v_now))::INT, 1);
    RETURN jsonb_build_object(
      'allowed',     false,
      'error',       'rate_limit_exceeded',
      'reset_at',    v_key.rate_limit_reset_at,
      'remaining',   0,
      'retry_after', v_retry
    );
  END IF;

  UPDATE api_keys
     SET rate_limit_remaining = rate_limit_remaining - 1,
         last_used_at         = v_now
   WHERE id = v_key.id;

  RETURN jsonb_build_object(
    'allowed',   true,
    'remaining', v_key.rate_limit_remaining - 1,
    'reset_at',  v_key.rate_limit_reset_at,
    'scopes',    v_key.scopes,
    'user_id',   v_key.user_id,
    'agent_registration_id', NULL,
    'key_id',    v_key.id
  ) || coalesce(public.open_api_usage(v_key.id, p_endpoint), '{}'::jsonb);
END;
$function$;
comment on function public.check_api_key_rate_limit(text, text) is
  'Decides one call made with an API key or a connected assistant''s token: valid, active, unexpired, within its hourly limit. p_endpoint is the function, or function:what-it-was-asked. An allowed call is written to api_usage_logs (open_api_usage) and answers with usage_id, for finish_api_usage, and agent. Service role only.';

-- ---------------------------------------------------------------- the watch
insert into public.platform_config (config_key, config_value, description)
values ('agent_usage', jsonb_build_object('calls_since', now()),
        'assay_agent_usage(): calls_since = when check_api_key_rate_limit began writing a usage row for every call let in (20261215143000). Keys last used before it are not checked.')
on conflict (config_key) do nothing;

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
  select count(*), max(r.id) into v_reads, v_receipt
    from public.image_pipeline_stages s
    join public.image_stage_receipts r on r.stage = s.stage and r.observed_at > now() - interval '1 day' and r.observed_at < now() - interval '30 minutes'
    join public.vehicle_images i on i.id = r.image_id and i.user_id is not null
   where s.uses_model and public.stage_receipt_usage_outcome(r.stage, r.outcome, r.error_class, r.detail) is not null
     and not exists (select from public.api_usage_logs l where l.receipt_id = r.id);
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
comment on function public.assay_agent_usage(boolean) is
  'Is every piece of agent work a row in api_usage_logs? Fails when a key was used and no row says so, when calls stop reporting a result, or when a photo read has no usage row. Job agent-usage-watch, hourly.';
revoke all on function public.assay_agent_usage(boolean) from public, anon, authenticated;
grant execute on function public.assay_agent_usage(boolean) to service_role;

select cron.schedule('agent-usage-watch', '43 * * * *', $job$SET statement_timeout = '20s'; SELECT public.assay_agent_usage();$job$);

-- ---------------------------------------------------------------- what was asked, by its whole name
-- One line of a reader that 20261215131500_agent_usage.sql defines: the rest of it stays that file's.
do $names$
declare
  v_fn constant regprocedure := 'public.my_agent_usage(integer, text)'::regprocedure;
  v_from constant text := $t$select l.agent, l.action, l."timestamp" as at,$t$;
  v_to constant text := $t$select l.agent, case when l.action = 'call' then l.resource when l.resource in ('photo', 'mcp-connector', 'ingest-observation') then l.action else l.resource || ' ' || l.action end as action, l."timestamp" as at,$t$;
  v_def constant text := pg_get_functiondef(v_fn);
begin
  if position(v_to in v_def) > 0 then return; end if;
  if length(v_def) - length(replace(v_def, v_from, '')) <> length(v_from) then
    raise exception 'my_agent_usage drifted from 20261215131500_agent_usage.sql; rebuild this step on it';
  end if;
  execute replace(v_def, v_from, v_to);
end $names$;
commit;

-- ---------------------------------------------------------------- usage by key
-- Its own transaction: photo receipts write to this table all day. Wait 2 s, let the queue behind us through, try again.
set lock_timeout = '2s';
do $index$ begin
  for attempt in 1..10 loop
    begin
      create index if not exists api_usage_logs_key_time_idx on public.api_usage_logs (api_key_id, "timestamp" desc) where api_key_id is not null;
      comment on table public.api_usage_logs is
        'What AI agents and API keys did for a person, one row per unit of work (a call, or one photo read). Photo reads: receipt_id names the image_stage_receipts row (writer file_stage_receipt_usage). Calls: opened by check_api_key_rate_limit when it lets a key through and finished by the function that served it (finish_api_usage); units 0 is a step of a call, not a call. A signed-in person''s own API request has no agent (logApiUsage). Rows from before 2026-12-15 carry no agent, outcome or payer. Readers: my_agent_usage, my_agent_outputs.';
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $index$;
reset lock_timeout;
