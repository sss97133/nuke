-- A person's connected agent (the MCP connector's OAuth sign-in) may ask for draft:content, so the key
-- exchange_mcp_oauth_credential mints can draft through api-v1-content-drafts (20261217170000). The person still
-- approves each draft from their own session; the scope only lets the agent save drafts.
-- The function's live body is edited in place, one literal, so nothing else in it can be reverted by this migration.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $guard$
DECLARE
  v_def text := pg_get_functiondef('public.exchange_mcp_oauth_credential(text,text,text,text,text,text,text)'::regprocedure);
  v_old constant text := $l$'accounting:correct','events:read:all','events:write:all')$l$;
BEGIN
  IF (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'exchange_mcp_oauth_credential scope allowlist is not the one this migration edits: rebuild it on the live body';
  END IF;
END
$guard$;

DO $edit$
DECLARE
  v_def text := pg_get_functiondef('public.exchange_mcp_oauth_credential(text,text,text,text,text,text,text)'::regprocedure);
  v_old constant text := $l$'accounting:correct','events:read:all','events:write:all')$l$;
BEGIN
  EXECUTE replace(v_def, v_old, $l$'accounting:correct','events:read:all','events:write:all','draft:content')$l$);
  IF position($l$'draft:content'$l$ IN pg_get_functiondef('public.exchange_mcp_oauth_credential(text,text,text,text,text,text,text)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'draft:content did not land in exchange_mcp_oauth_credential';
  END IF;
END
$edit$;
