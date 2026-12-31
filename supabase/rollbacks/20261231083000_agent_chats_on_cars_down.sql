-- Takes 20261231083000_agent_chats_on_cars.sql away. The chats themselves stay where they were held, on the person's computer;
-- the messages written in the app go with the tables.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.done_checks WHERE key = 'chat-messages-reach-the-agent';
DROP FUNCTION IF EXISTS public.chats_land(uuid, text, text, jsonb);
DROP FUNCTION IF EXISTS public.chat_tell(uuid, jsonb, text, text, text, uuid[], bigint, boolean);
DROP FUNCTION IF EXISTS public.agent_runner_beat(uuid, text, text, numeric, timestamptz);
DROP FUNCTION IF EXISTS public.chat_keep_working(uuid, boolean);
DROP FUNCTION IF EXISTS public.chat_say(uuid, uuid, uuid, text, uuid);
DROP FUNCTION IF EXISTS public.chat_read(uuid, integer, integer, integer);
DROP FUNCTION IF EXISTS public.vehicle_chats(uuid, boolean);
DROP FUNCTION IF EXISTS public.agent_runner_of(uuid);
DROP TABLE IF EXISTS public.agent_chat_turns, public.agent_chat_cars, public.agent_chats, public.agent_runners;
COMMENT ON TABLE public.session_topic IS 'Classification of Claude Code session JSONLs by primary topic. Agent-layer metadata. Lets vehicle profiles surface a chronological feed of sessions that discussed them. Built by session-classifier agent.';
COMMIT;
