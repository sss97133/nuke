/**
 * Who answers a question to the marble. First the person's own agent: the computer that answers their cars' chats (scripts/agent-chats), on their own
 * Claude login. Without one that is there now, the agent-chat function on their saved key or balance; when that refuses, its own words say why.
 */
import { supabase } from '../../lib/supabase';
import type { Filter } from './readAsk';

export type Agent = { name: string; seen_at: string | null; answers: boolean };
export type Turn = { who: 'me' | 'it'; text: string };
export type Ran = { tool: string; sql?: string; rows?: number; error?: string };
export type Answer = { text: string; filter?: Filter; ran: Ran[]; by: 'own' | 'key'; failed?: string };
type Message = { id: string; seq: number; who: string; kind: string; body: string; detail?: { filter?: Filter } | null };

const CHAT = 'nuke_marble_chat', EVERY = 1500, MOST = 180_000;
const kept = () => { try { return sessionStorage.getItem(CHAT); } catch { return null; } };
const keep = (id: string | null) => { try { if (id) sessionStorage.setItem(CHAT, id); else sessionStorage.removeItem(CHAT); } catch { /* the next question opens a new chat */ } };
const wait = (ms: number) => new Promise(r => setTimeout(r, ms));

export async function myAgent(): Promise<Agent | null> {
  const { data } = await supabase.rpc('marble_agent'); return (data as Agent | null) ?? null;
}

async function own(words: string, screen: unknown, onDoing?: (words: string) => void): Promise<Answer> {
  const turn = crypto.randomUUID(), say = (chat: string | null) => supabase.rpc('marble_say', { p_chat: chat, p_turn: turn, p_words: words, p_screen: screen ?? null });
  let said = await say(kept()); if (said.error && kept()) { keep(null); said = await say(null); }
  if (said.error) throw said.error;
  const chat = (said.data as { chat: string }).chat; keep(chat);
  for (const end = Date.now() + MOST; Date.now() < end;) {
    await wait(EVERY);
    const { data, error } = await supabase.rpc('chat_read', { p_chat: chat, p_limit: 40 }); if (error) continue;
    const read = data as { state: string; doing: string | null; messages: Message[] }, mine = read.messages.find(m => m.id === turn);
    if (read.state === 'new' || read.state === 'working') { if (read.doing) onDoing?.(read.doing); continue; }
    const after = read.messages.filter(m => m.who === 'agent' && m.seq > (mine?.seq ?? 0)), text = after.filter(m => m.kind === 'text').map(m => m.body).join('\n\n');
    const filter = after.filter(m => m.detail?.filter).pop()?.detail?.filter;
    return { text: text || after.pop()?.body || 'It ended without an answer. Ask again.', filter, ran: after.filter(m => m.kind === 'step').map(m => ({ tool: m.body })), by: 'own', failed: text ? undefined : 'no_text' };
  }
  return { text: 'Your computer is still working on it. Ask again in a minute.', ran: [], by: 'own', failed: 'slow' };
}

type Call = { tool: string; input?: { filter?: Filter; sql?: string }; result?: { rows?: unknown[]; error?: string } };
async function key(turns: Turn[], screen: unknown): Promise<Answer> {
  const { data, error } = await supabase.functions.invoke('agent-chat', { body: { messages: turns.slice(-12).map(t => ({ role: t.who === 'me' ? 'user' : 'assistant', content: t.text })), context: { surface: 'feed', on_screen: screen } } });
  // a refusal carries its reason in the body of the answer, which the client only hands over as the error's context
  const held = error ? await (error as { context?: Response }).context?.json?.().catch(() => null) : data;
  const calls = (held?.actions ?? []) as Call[], filter = calls.filter(c => c.tool === 'shape_feed').pop()?.input?.filter;
  const why = held?.source === 'user_api_key' ? 'The Anthropic key saved in your settings was refused.' : 'The answer didn’t come back.';
  return { text: held?.reply || why, filter, by: 'key', failed: error ? String(held?.error ?? 'no answer') : undefined,
    ran: calls.map(c => ({ tool: c.tool, sql: c.input?.sql, rows: c.result?.rows?.length, error: c.result?.error })) };
}

export async function askMarble(turns: Turn[], screen: unknown, agent: Agent | null, onDoing?: (words: string) => void): Promise<Answer> {
  return agent?.answers ? own(turns[turns.length - 1].text, screen, onDoing) : key(turns, screen);
}
