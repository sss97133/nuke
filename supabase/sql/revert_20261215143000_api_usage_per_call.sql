-- Undoes 20261215143000_api_usage_per_call.sql: the limiter goes back to the body it had before it, and what the migration
-- added goes away. Usage rows already written stay: they are what happened. Functions that report a result find nothing to
-- report to and carry on (_shared/apiUsage.ts treats it as best effort).
begin;
set local statement_timeout = '60s';
set local lock_timeout = '2s';

select cron.unschedule(jobname) from cron.job where jobname = 'agent-usage-watch';
-- The live body on 2026-12-15 (prosrc md5 712d683e0b5586bbfef0b0f0833a534e).
CREATE OR REPLACE FUNCTION public.check_api_key_rate_limit(p_key_hash text, p_endpoint text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    );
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
  );
END;
$function$;
comment on function public.check_api_key_rate_limit(text, text) is
  'Atomic rate-limit check + decrement. Contract matches _shared/apiKeyAuth.ts: error codes invalid_key|key_inactive|key_expired|rate_limit_exceeded; success returns allowed/remaining/reset_at/scopes/user_id/agent_registration_id/key_id; rate_limit_exceeded includes retry_after seconds.';
do $names$ begin
  if to_regprocedure('public.my_agent_usage(integer, text)') is not null then
    execute replace(pg_get_functiondef('public.my_agent_usage(integer, text)'::regprocedure),
      $t$select l.agent, case when l.action = 'call' then l.resource when l.resource in ('photo', 'mcp-connector', 'ingest-observation') then l.action else l.resource || ' ' || l.action end as action, l."timestamp" as at,$t$,
      $t$select l.agent, l.action, l."timestamp" as at,$t$);
  end if;
end $names$;
drop function if exists public.assay_agent_usage(boolean);
drop function if exists public.finish_api_usage(uuid, text, text, text, text, integer, integer, text, integer);
drop function if exists public.open_api_usage(uuid, text);
drop function if exists public.api_key_agent(uuid);
delete from public.platform_config where config_key = 'agent_usage';
drop index if exists public.api_usage_logs_key_time_idx;
commit;
