-- Undo of 20270101053000_marble_asks_own_agent: the marble's questions have no door any more. Chats already held stay, and so do the door's name and the
-- door in agent_runner_beat, which nothing else reads.
SET lock_timeout = '3s';
DROP FUNCTION IF EXISTS public.marble_query_for(uuid, text);
DROP FUNCTION IF EXISTS public.marble_say(uuid, uuid, text, jsonb);
DROP FUNCTION IF EXISTS public.marble_agent();
