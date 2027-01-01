UPDATE public.assistant_platforms SET checked_on = DATE '2026-12-15', connect_steps = ARRAY[
    'Press the plus, then Add custom MCP server.',
    'Name it Nuke and paste the Nuke address.',
    'Set authentication (Nuke uses OAuth), accept the warning, then Create as a plugin.',
    'Sign in to Nuke.']
 WHERE key = 'chatgpt';
