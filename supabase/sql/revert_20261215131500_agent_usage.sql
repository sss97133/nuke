-- Revert 20261215131500_agent_usage.sql. The usage rows, their columns, the agent list and the folds stay: they are
-- records, and nothing reads them once the functions below are gone. The profile strip lists API keys as before.
begin;
set local statement_timeout = '60s';
set local lock_timeout = '2s';

select cron.unschedule(jobname) from cron.job where jobname = 'agent-usage-tick';

-- The view as 20260611211000_v_user_connections.sql left it.
CREATE OR REPLACE VIEW public.v_user_connections
WITH (security_invoker = true) AS

-- api_key: personal API keys (non-agent)
SELECT
  ak.user_id,
  'api_key'::text AS kind,
  ak.name AS counterparty_name,
  ak.id::text AS counterparty_id,
  array_to_string(ak.scopes, ' ') AS scope,
  CASE
    WHEN NOT ak.is_active THEN 'revoked'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() THEN 'expired'
    ELSE 'active'
  END AS status,
  ak.created_at AS granted_at,
  ak.expires_at,
  CASE
    WHEN NOT ak.is_active THEN 'dead'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() THEN 'dead'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() + INTERVAL '7 days' THEN 'expiring'
    WHEN ak.last_used_at IS NULL THEN 'never_used'
    WHEN ak.last_used_at < NOW() - INTERVAL '30 days' THEN 'stale'
    ELSE 'ok'
  END AS health
FROM public.api_keys ak
WHERE ak.agent_registration_id IS NULL
  AND ak.user_id = (SELECT auth.uid())

UNION ALL

-- agent: registered agents reachable through the caller's API keys
SELECT
  ak.user_id,
  'agent'::text,
  COALESCE(ar.name, ak.name),
  COALESCE(ar.id, ak.agent_registration_id),
  array_to_string(ak.scopes, ' '),
  CASE
    WHEN NOT ak.is_active THEN 'revoked'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() THEN 'expired'
    ELSE COALESCE(ar.status, 'active')
  END,
  ak.created_at,
  ak.expires_at,
  CASE
    WHEN NOT ak.is_active THEN 'dead'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() THEN 'dead'
    WHEN ak.expires_at IS NOT NULL AND ak.expires_at < NOW() + INTERVAL '7 days' THEN 'expiring'
    WHEN COALESCE(ar.last_seen_at, ak.last_used_at) IS NULL THEN 'never_used'
    WHEN COALESCE(ar.last_seen_at, ak.last_used_at) < NOW() - INTERVAL '30 days' THEN 'stale'
    ELSE 'ok'
  END
FROM public.api_keys ak
LEFT JOIN public.agent_registrations ar ON ar.id = ak.agent_registration_id
WHERE ak.agent_registration_id IS NOT NULL
  AND ak.user_id = (SELECT auth.uid())

UNION ALL

-- external_account: linked platform identities (BaT, IG, ...)
SELECT
  uep.user_id,
  'external_account'::text,
  uep.platform || ':' || uep.username,
  uep.platform || ':' || uep.username,
  uep.platform,
  CASE WHEN uep.verified THEN 'verified' ELSE 'unverified' END,
  uep.created_at,
  NULL::timestamptz,
  CASE WHEN uep.verified THEN 'ok' ELSE 'unverified' END
FROM public.user_external_profiles uep
WHERE uep.user_id = (SELECT auth.uid())

UNION ALL

-- organization: org membership/contributor edges
SELECT
  oc.user_id,
  'organization'::text,
  COALESCE(o.business_name, o.name, 'organization ' || LEFT(oc.organization_id::text, 8)),
  oc.organization_id::text,
  oc.role,
  COALESCE(oc.status, 'active'),
  oc.created_at,
  NULL::timestamptz,
  CASE WHEN COALESCE(oc.status, 'active') = 'active' THEN 'ok' ELSE COALESCE(oc.status, 'ok') END
FROM public.organization_contributors oc
LEFT JOIN public.organizations o ON o.id = oc.organization_id
WHERE oc.user_id = (SELECT auth.uid())

UNION ALL

-- vehicle: per-vehicle permission grants
SELECT
  vup.user_id,
  'vehicle'::text,
  NULLIF(TRIM(CONCAT_WS(' ', v.year::text, v.make, v.model)), ''),
  vup.vehicle_id::text,
  vup.role,
  CASE
    WHEN vup.revoked_at IS NOT NULL THEN 'revoked'
    WHEN vup.expires_at IS NOT NULL AND vup.expires_at < NOW() THEN 'expired'
    WHEN COALESCE(vup.is_active, true) THEN 'active'
    ELSE 'inactive'
  END,
  COALESCE(vup.granted_at, vup.created_at),
  vup.expires_at,
  CASE
    WHEN vup.revoked_at IS NOT NULL THEN 'dead'
    WHEN vup.expires_at IS NOT NULL AND vup.expires_at < NOW() THEN 'dead'
    WHEN vup.expires_at IS NOT NULL AND vup.expires_at < NOW() + INTERVAL '7 days' THEN 'expiring'
    ELSE 'ok'
  END
FROM public.vehicle_user_permissions vup
LEFT JOIN public.vehicles v ON v.id = vup.vehicle_id
WHERE vup.user_id = (SELECT auth.uid())

UNION ALL

-- site: confirmed/suggested work sites (user_sites, T0 item 5)
SELECT
  us.user_id,
  'site'::text,
  us.name,
  us.id::text,
  ROUND(us.lat::numeric, 4) || ',' || ROUND(us.lon::numeric, 4) || ' r' || COALESCE(us.radius_m::text, '?') || 'm',
  CASE WHEN us.confirmed_at IS NOT NULL THEN 'confirmed' ELSE 'suggested' END,
  us.created_at,
  NULL::timestamptz,
  CASE WHEN us.confirmed_at IS NOT NULL THEN 'ok' ELSE 'pending_confirm' END
FROM public.user_sites us
WHERE us.user_id = (SELECT auth.uid())

UNION ALL

-- platform_login: stored platform credentials (BaT login etc.)
SELECT
  pc.user_id,
  'platform_login'::text,
  pc.platform,
  pc.id::text,
  NULL::text,
  COALESCE(pc.status, 'unknown'),
  pc.created_at,
  pc.session_expires_at,
  CASE
    WHEN COALESCE(pc.status, '') NOT IN ('', 'active', 'valid') THEN COALESCE(pc.status, 'unknown')
    WHEN pc.session_expires_at IS NOT NULL AND pc.session_expires_at < NOW() THEN 'session_expired'
    WHEN pc.validation_error IS NOT NULL THEN 'error'
    ELSE 'ok'
  END
FROM public.platform_credentials pc
WHERE pc.user_id = (SELECT auth.uid());

drop function if exists public.my_agent_outputs(text, bigint, integer);
drop function if exists public.my_agent_usage(integer, text);
drop function if exists public.disconnect_assistant(text);
drop function if exists public.connected_assistants();
drop function if exists public.agent_usage_tick(integer, integer);
drop trigger if exists image_stage_receipts_usage on public.image_stage_receipts;
drop function if exists public.image_stage_receipts_usage();
drop function if exists public.file_stage_receipt_usage(bigint[]);
drop function if exists public.stage_receipt_usage_outcome(text, text, text, jsonb);
drop function if exists public.assistant_platform_key(text, text, text);
commit;
