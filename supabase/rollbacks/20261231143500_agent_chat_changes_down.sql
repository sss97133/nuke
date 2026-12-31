-- Takes 20261231143500_agent_chat_changes.sql away. Refuses while a chat's changes are entered on a car: chat_changes_take_back undoes those, forwards.
-- The lines go with their table; the lists they came from stay in the chats' folders on the person's computer.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.agent_chat_changes WHERE state = 'entered') THEN
    RAISE EXCEPTION 'A chat''s changes are entered: take them back first (chat_changes_take_back)' USING ERRCODE = '55000';
  END IF;
END $guard$;
DELETE FROM public.done_checks WHERE key = 'chat-wire-ends-cited';
DROP TRIGGER chat_retired_stays_out ON public.harness_endpoints;
DROP TRIGGER chat_retired_stays_out ON public.vehicle_custom_circuits;
DROP TRIGGER chat_rows_stand ON public.harness_endpoints;
DROP TRIGGER chat_rows_stand ON public.vehicle_custom_circuits;
DROP TRIGGER chat_rows_stand ON public.wire_termination_specs;
DROP FUNCTION public.harness_chat_rows_stand();
DROP FUNCTION public.chat_changes(uuid, integer, integer);
DROP FUNCTION public.chat_changes_take_back(uuid, uuid, boolean);
DROP FUNCTION public.chat_changes_enter(uuid, uuid, boolean);
DROP FUNCTION public.chat_changes_land(uuid, uuid, jsonb);
DROP FUNCTION public._chat_change_parent(text, uuid);
DROP FUNCTION public._harness_worse(jsonb, jsonb);
DROP FUNCTION public._chat_change_apply();
DROP FUNCTION public._chat_change_open(uuid);
DROP FUNCTION public._harness_stands(uuid);
DROP FUNCTION public.harness_refold(uuid, jsonb, text, jsonb);
DROP FUNCTION public.harness_piece_marks(uuid);
DROP FUNCTION public.harness_splice_list(uuid);
DROP FUNCTION public._chat_may_change(uuid, uuid);
DROP TABLE public.agent_chat_changes;
DROP TABLE public.agent_chat_change_targets;
ALTER TABLE public.harness_endpoints DROP COLUMN chat_id;
ALTER TABLE public.vehicle_custom_circuits DROP COLUMN chat_id;
ALTER TABLE public.wire_termination_specs DROP COLUMN chat_id;
ALTER TABLE public.harness_topology_nodes DROP COLUMN chat_id;
ALTER TABLE public.vehicle_harness_landmarks DROP COLUMN chat_id;
ALTER TABLE public.pdm_units DROP COLUMN chat_id;
ALTER TABLE public.pdm_channels DROP COLUMN chat_id;
ALTER TABLE public.wiring_decisions DROP COLUMN chat_id;
ALTER TABLE public.vehicle_build_manifest DROP COLUMN chat_id;
ALTER TABLE public.wiring_design_issues DROP COLUMN chat_id;
COMMIT;
