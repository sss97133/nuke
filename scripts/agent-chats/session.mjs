// One session at work: a claude process on the person's own login that takes messages while it runs, and what it reports as turns of a chat.
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { basename } from 'node:path';
import { USAGE_LIMIT } from '../photo-pipeline/stage-queue.mjs';
import { cut } from './secrets.mjs';


// The same words of the same event always get the same id, so a report that is sent again lands once.
export function turnId(...parts) {
  const h = createHash('sha256').update(parts.join('\n')).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-8${h.slice(13, 16)}-${((Number.parseInt(h.slice(16, 18), 16) & 0x3f) | 0x80).toString(16)}${h.slice(18, 20)}-${h.slice(20, 32)}`;
}

const place = (u) => { try { const x = new URL(u); return x.hostname.replace(/^www\./, ''); } catch { return 'a page'; } };
const file = (p) => basename(String(p ?? '')) || 'a file';
// A call to a tool in a few plain words, or null when the call speaks for itself (a question, a file, the line about what it is on).
export function stepWords(name, input = {}) {
  switch (name) {
    case 'Bash': return input.description ? String(input.description) : 'Ran a calculation';
    case 'Read': return `Read ${file(input.file_path)}`;
    case 'Write': return `Wrote ${file(input.file_path)}`;
    case 'Edit': return `Changed ${file(input.file_path)}`;
    case 'Glob': case 'Grep': return `Looked for ${String(input.pattern ?? 'a file').slice(0, 60)}`;
    case 'WebSearch': return `Searched the web for ${String(input.query ?? '').slice(0, 100)}`;
    case 'WebFetch': return `Read ${place(input.url)}`;
    case 'mcp__car__car_rows': return `Read ${String(input.table ?? 'rows').replaceAll('_', ' ')}`;
    case 'mcp__car__car_tables': return 'Looked at what is recorded about the car';
    case 'mcp__car__car_photo': return 'Looked at a photo';
    case 'mcp__car__query': return 'Looked it up';
    default: return name.startsWith('mcp__car__') || name === 'TodoWrite' ? null : `Used ${name}`;
  }
}

// How much of the plan is used, from the fullest of its windows (five hours, a week), and when that one starts over.
export function planOf(info = {}) {
  const windows = Object.entries(info.unifiedWindows ?? {}).map(([kind, w]) => ({ kind, used: w.utilization, at: w.resetsAt, status: w.status }));
  if (!windows.length) windows.push({ kind: info.rateLimitType ?? null, used: info.utilization, at: info.resetsAt, status: info.status });
  const full = windows.reduce((a, b) => ((b.used ?? 0) > (a.used ?? 0) ? b : a));
  return { used: full.used ?? null, resetsAt: full.at ? new Date(full.at * 1000).toISOString() : null, kind: full.kind, allowed: (info.status ?? 'allowed') !== 'rejected' };
}

// Events of the process in, turns out. Words the agent says before more work are a step when they are short; its last words are the message, and
// marked final: an agent that goes on by itself ends many rounds before the person speaks again, and each of those answers has to be found.
export function reading(session) {
  let held = null; let last = null; let words = 0;
  const step = (e, i, body) => { if (!body || body === last) return []; last = body; return [{ id: turnId(session, e.uuid, i), kind: 'step', body: cut(body).slice(0, 400) }]; };
  const release = (more) => {
    if (!held) return []; const { e, i, body } = held; held = null;
    if (more && body.length <= 240) return step(e, i, body);
    words += 1; last = null; return [{ id: turnId(session, e.uuid, i), kind: 'text', body: cut(body), ...(more ? {} : { detail: { final: true } }) }];
  };
  return (e) => {
    if (e.type === 'rate_limit_event') return { turns: [], plan: planOf(e.rate_limit_info) };
    if (e.type === 'assistant' && !e.parent_tool_use_id) {
      const turns = [];
      (e.message?.content ?? []).forEach((b, i) => {
        if (b.type === 'text' && b.text.trim()) { turns.push(...release(true)); held = { e, i, body: b.text.trim() }; }
        if (b.type === 'tool_use') { turns.push(...release(true)); turns.push(...step(e, i, stepWords(b.name, b.input))); }
      });
      return { turns };
    }
    if (e.type === 'result') {
      const said = String(e.result ?? ''); const limit = !!e.is_error && USAGE_LIMIT.test(said);
      if (limit) held = null;
      const turns = release(false); const n = words; words = 0; last = null;
      return { turns, done: { ok: !e.is_error, limit, said, spoke: n > 0, tokens: e.usage?.output_tokens ?? 0, queued: e.queued_turn_count ?? 0 } };
    }
    return { turns: [] };
  };
}

export const message = (text) => `${JSON.stringify({ type: 'user', message: { role: 'user', content: [{ type: 'text', text }] } })}\n`;

// on: { turns(list), plan(p), done(d), end({ code, err }) }. say(text) works before and while it runs; stop() ends it, the session itself stays.
export function startSession({ bin = 'claude', argv, folder, env, session, on }) {
  const child = spawn(bin, argv, { cwd: folder, env, stdio: ['pipe', 'pipe', 'pipe'] });
  const read = reading(session); let rest = ''; let err = ''; let ended = false;
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d) => {
    const lines = (rest + d).split('\n'); rest = lines.pop();
    for (const l of lines) {
      let e; try { e = JSON.parse(l); } catch { continue; }
      const r = read(e);
      if (r.turns.length) on.turns(r.turns);
      if (r.plan) on.plan(r.plan);
      if (r.done) on.done(r.done);
    }
  });
  child.stderr.on('data', (d) => { err = (err + d).slice(-2000); });
  const end = (code) => { if (!ended) { ended = true; on.end({ code, err: cut(err) }); } };
  child.on('error', (e) => { err += String(e.message); end(-1); });
  child.on('close', end);
  child.stdin.on('error', () => { /* it ended before taking the message: end() says so */ });
  return {
    pid: child.pid,
    say: (t) => !ended && child.stdin.writable && child.stdin.write(message(t)),
    rest: () => { if (!ended) child.stdin.end(); },
    stop: () => { if (ended) return; child.kill('SIGINT'); setTimeout(() => { if (!ended) child.kill('SIGKILL'); }, 8000).unref(); },
  };
}
