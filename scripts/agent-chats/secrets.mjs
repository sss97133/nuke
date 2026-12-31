// Takes keys and passwords out of a chat's text before it leaves this computer. Shapes seen in real chats on 2026-12-30: database passwords
// typed on a command line and inside database addresses, Supabase, Google, Anthropic, OpenAI and GitHub keys, and signed tokens.
const SHAPES = [
  [/\b(PGPASSWORD\s*=\s*)("[^"\n]*"|'[^'\n]*'|[^\s"']+)/gi, '$1[key removed]'],
  [/\b((?:postgres(?:ql)?|mysql|redis|mongodb(?:\+srv)?|amqp|https?):\/\/[^\s:@/]+:)[^\s@/]+(@)/gi, '$1[key removed]$2'],
  [/\bsb_(?:secret|publishable)_[A-Za-z0-9_-]{10,}/g, '[key removed]'],
  [/\bAIza[0-9A-Za-z_-]{30,}/g, '[key removed]'],
  [/\bsk-[A-Za-z0-9_-]{16,}/g, '[key removed]'],
  [/\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,})/g, '[key removed]'],
  [/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g, '[key removed]'],
  [/\bxox[abprs]-[A-Za-z0-9-]{10,}/g, '[key removed]'],
  [/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g, '[key removed]'],
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g, '[key removed]'],
  [/\b(Bearer\s+)[A-Za-z0-9._~+/-]{20,}=*/g, '$1[key removed]'],
  [/\b((?:api[_-]?key|secret|token|password|passwd|pwd)["']?\s*[:=]\s*)("[^"\n]{8,}"|'[^'\n]{8,}'|[A-Za-z0-9._~+/-]{16,}=*)/gi, '$1[key removed]'],
];
export const cut = (text) => SHAPES.reduce((t, [shape, instead]) => t.replace(shape, instead), String(text ?? ''));
// Older chats were about everything on this computer, so the shape of a social security number goes too. Not in cut(): part numbers can have it.
export const cutOld = (text) => cut(text).replace(/\b\d{3}-\d{2}-\d{4}\b/g, '[number removed]');
