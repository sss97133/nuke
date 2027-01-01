-- Closes the orb's abilities. The rows of what was done stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.orb_agent_act(uuid, uuid, text, uuid, jsonb), public.orb_agent_abilities(uuid), public.orb_did(uuid, text, uuid, jsonb), public.orb_settle(uuid, boolean, boolean, jsonb),
  public.orb_allow(text, text), public.orb_undo(uuid), public.orb_mine(integer), public.orb_run(uuid, text, uuid, jsonb), public.orb_check(uuid, text, uuid, jsonb), public.orb_rule(uuid, text);
COMMIT;
