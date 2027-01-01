-- The orb offered ChatGPT to everyone. OpenAI lists custom MCP servers for Business, Enterprise and Edu, on the web
-- (https://help.openai.com/en/articles/12584461, read 2027-01-01), so the first step now says that.
BEGIN;
SET LOCAL lock_timeout = '5s';
UPDATE public.assistant_platforms SET checked_on = DATE '2027-01-01', connect_steps = ARRAY[
    'OpenAI lists this for Business, Enterprise and Edu plans, in ChatGPT on the web. On another plan, use Claude or Grok.',
    'Press the plus, then Add custom MCP server.',
    'Name it Nuke and paste the Nuke address.',
    'Set authentication (Nuke uses OAuth), accept the warning, then Create as a plugin.',
    'Sign in to Nuke.']
 WHERE key = 'chatgpt';
COMMIT;
