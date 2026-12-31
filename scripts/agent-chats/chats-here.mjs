// The chats a person had with agents on this computer: which cars each one is about, and what was said in it.
//
// Three places hold them: Claude Code's files, Codex's files, and an older search index that still has the text of chats whose files are gone.
// Which car, strongest reason first: wrote (known only from a hand-checked list), read (a tool was called with the car's id or VIN), named
// (their own words name it). A chat is ABOUT a car when they named it, or when it was called for by itself, more than the other cars, and not
// mostly to time a page. Everything else only touched it.
// Their own words are the ones typed by a person. Left out: messages of other sessions and of programs, prompts one chat wrote for another,
// and pasted blocks. The older desktop chats carry no mark for a person (promptSource says sdk there), so their unmarked messages count.
import { closeSync, existsSync, openSync, readFileSync, readSync, readdirSync, statSync, writeFileSync, renameSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, join } from 'node:path';
import { cutOld } from './secrets.mjs';
import { turnId } from './session.mjs';

const AUTO = ['Another Claude session sent', 'Caveat:', 'This session is being continued', '[Request interrupted', 'Base directory for this skill', 'Tool loaded', '# AGENTS.md', '[SYSTEM NOTIFICATION', '[Image: ', '[Image source',
  '[Cross-session', '[result', '[OwnershipService'];
const BLOCK = /<(pasted_content|system-reminder|launch-selected-element|ide_\w+|local-command[\w-]*|command-[\w-]+|bash-[\w-]+|task-notification|cross-session-message|teammate-message|agent-message|image|attachment|artifact-[\w-]+)\b[\s\S]*?(?:<\/\1[^>]*>|$)/g;
const MID = 'The user sent a new message while you were working:';
const BRIEF = /```|`[^`\n]+`|^#+ |\*\*|===|\/Users\/|→|^\s*[-•] .+\n\s*[-•] /m;  // written like a brief for an agent, not typed on the way
const TIMING = /time_total|logged-out-live|lighthouse/;

export const plain = (c) => (typeof c === 'string' ? c : Array.isArray(c) ? c.filter((b) => b && ['text', 'input_text', 'output_text', 'Text'].includes(b.type)).map((b) => b.text ?? '').join('\n') : '');
export function ownWords(t) {
  let w = String(t ?? '').trim(); if (w.startsWith(MID)) w = w.slice(MID.length).split('\n\nThis is how Claude Code surfaces')[0].trim();
  return AUTO.some((a) => w.startsWith(a)) ? '' : w.replace(BLOCK, ' ').trim();
}
// What a person typed in one line of a Claude Code file, or ''.
export function typedIn(d) {
  if (d.forkedFrom) return '';
  if (d.type === 'attachment') { const a = d.attachment ?? {}; return a.type === 'queued_command' && (a.origin?.kind === 'human' || a.humanTurn) ? ownWords(plain(a.prompt)) : ''; }
  if (d.type !== 'user') return '';
  const kind = d.origin && typeof d.origin === 'object' ? d.origin.kind : d.origin;
  const unmarked = (kind === undefined || kind === null) && ['cli', 'claude-desktop', 'claude-vscode'].includes(d.entrypoint) && !d.isMeta && !d.isSidechain;
  return kind === 'human' || unmarked ? ownWords(plain(d.message?.content)) : '';
}

// Lines of a file from an offset, as buffers: looking for a word in a buffer is many times faster than reading a gigabyte as text.
function* linesOf(path, from = 0) {
  const fd = openSync(path, 'r'); const part = Buffer.allocUnsafe(8 << 20); let rest = Buffer.alloc(0); let at = from;
  try {
    for (let n; (n = readSync(fd, part, 0, part.length, at + rest.length)) > 0;) {
      const buf = rest.length ? Buffer.concat([rest, part.subarray(0, n)]) : Buffer.from(part.subarray(0, n)); let start = 0;
      for (let i; (i = buf.indexOf(10, start)) >= 0; start = i + 1) yield { line: buf.subarray(start, i), end: at + i + 1 };
      rest = Buffer.from(buf.subarray(start)); at += start;
    }
  } finally { closeSync(fd); }
}
const json = (line) => { try { return JSON.parse(line); } catch { return null; } };
const later = (a, b) => (!a || (b && b > a) ? b : a); const sooner = (a, b) => (!a || (b && b < a) ? b : a);

const EVERYDAY = /^(thing|coupe|sedan|wagon|truck|pickup|van|roadster|convertible|hot rod|special|custom|bus|one|other|unknown)$/i;  // "this thing" is not a Volkswagen
// How a person names each of their cars: by year and model, by "the" or "my" and the model when only one of their cars is that, and by the words
// in more[car] = { names: [...], not: [...] }, patterns of its own; not: words that mean another car, taken out first.
export function namesOf(cars, more = {}) {
  const safe = (x) => String(x).toLowerCase().trim().replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+'); const same = (a, b) => String(a ?? '').toLowerCase().trim() === String(b ?? '').toLowerCase().trim();
  return cars.map((c) => {
    const p = [...(more[c.id]?.names ?? [])]; const model = c.model ? safe(c.model) : null;
    if (model && c.year) p.push(`(?:${Math.floor(c.year / 100)}|['’])?${String(c.year % 100).padStart(2, '0')}\\s+(?:${safe(c.make ?? '')}\\s+|chevy\\s+)?${model}`);
    if (model && String(c.model).length > 2 && !EVERYDAY.test(c.model.trim()) && cars.filter((o) => same(o.model, c.model)).length === 1) p.push(`(?:the|my|that|this)\\s+(?:${safe(c.make ?? '')}\\s+)?${model}`);
    return { ...c, names: p, not: more[c.id]?.not ?? [] };
  });
}
const wordsLike = (list) => (list?.length ? new RegExp(`(?<![\\w-])(?:${list.join('|')})(?!\\w)`, 'gi') : null);
const CARLIKE = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g;

// cars: what namesOf gave, with vin. What one more stretch of a file adds to what is known about its chat. worker: the file of a helper, whose
// calls count and whose messages do not.
export function addTo(known, path, from, cars, worker = false) {
  const k = known ?? { typed: 0, turns: 0, title: null, first: null, last: null, calls: 0, cars: {}, others: {} }; let end = from; const codex = path.includes('/.codex/'); let person = k.person ?? true;
  const names = cars.map((c) => [wordsLike(c.names), wordsLike(c.not)]);
  const count = (id, key) => { k.cars[id] ??= { named: 0, calls: 0, alone: 0, timing: 0, first: null, last: null }; k.cars[id][key] += 1; };
  const seen = (id, ts) => { const c = k.cars[id]; c.first = sooner(c.first, ts); c.last = later(c.last, ts); };
  const words = (w, ts) => {
    k.typed += 1; k.turns += 1; k.title ??= w.replace(/\s+/g, ' ').slice(0, 160);
    if (BRIEF.test(w) || w.length > 6000) return;
    cars.forEach((c, i) => { const [is, not] = names[i]; if ((is && (not ? w.replace(not, ' ') : w).search(is) >= 0) || (c.vin && w.includes(c.vin))) { count(c.id, 'named'); seen(c.id, ts); } });
  };
  const call = (input, ts) => {
    const hit = cars.filter((c) => input.includes(c.id) || (c.vin && input.includes(c.vin)));
    // a call for something else: whether one of its ids is a car is asked later, and only for a chat that called for one of these cars
    if (!hit.length) { const of = [...new Set(input.match(CARLIKE) ?? [])].slice(0, 8).sort().join(' '); if (of) k.others[of] = (k.others[of] ?? 0) + 1; return; }
    k.calls += 1;
    for (const c of hit) { count(c.id, 'calls'); if (hit.length === 1) count(c.id, 'alone'); if (TIMING.test(input)) count(c.id, 'timing'); seen(c.id, ts); }
  };
  for (const { line, end: e } of linesOf(path, from)) {
    end = e; const stamp = line.indexOf('"timestamp":"20'); const ts = stamp >= 0 ? line.toString('utf8', stamp + 13, stamp + 37) : null;
    if (ts && /^20\d\d-\d\d-\d\dT[\d:.]+Z$/.test(ts)) { k.first = sooner(k.first, ts); k.last = later(k.last, ts); }
    if (codex) {
      if (k.first === null || line.includes('"session_meta"')) { const p = json(line)?.payload; if (p && (p.originator || p.source)) person = typeof p.source !== 'object' && p.source !== 'exec' && p.originator !== 'codex_exec'; }
      if (line.includes('"UserMessage"') || line.includes('"user_message"')) { const d = json(line); const w = person && d?.type === 'event_msg' ? ownWords(d.payload?.item?.type === 'UserMessage' ? plain(d.payload.item.content) : d.payload?.type === 'user_message' ? d.payload.message : '') : ''; if (w) words(w, ts); }
      else if (line.includes('_call"')) { const p = json(line)?.payload; if (['function_call', 'custom_tool_call', 'local_shell_call'].includes(p?.type)) call(JSON.stringify(p.arguments ?? p.input ?? p.action ?? ''), ts); }
      else if (line.includes('"AgentMessage"') || line.includes('"agent_message"')) k.turns += 1;
      continue;
    }
    const user = line.includes('"type":"user"') && !line.includes('"tool_result"'); const queued = line.includes('queued_command') && (line.includes('"kind":"human"') || line.includes('"humanTurn":true'));
    if (worker && !line.includes('"type":"tool_use"')) continue;
    if (user || queued) { const d = json(line); const w = d ? typedIn(d) : ''; if (w) words(w, ts); } else if (line.includes('"type":"assistant"')) {
      if (!worker && line.includes('"type":"text"')) k.turns += 1;
      if (line.includes('"type":"tool_use"')) for (const b of json(line)?.message?.content ?? []) if (b?.type === 'tool_use') call(JSON.stringify(b.input ?? ''), ts);
    }
  }
  k.person = person; return { known: k, end };
}

// The cars of a chat as chats_land takes them. isCar: which of the other ids are cars. checked: { car: { basis, about } } from a hand-checked
// list, which stands over what is derived.
export function carsOf(k, isCar = () => true, checked = {}) {
  const elsewhere = {}; let calls = k.calls; for (const [of, n] of Object.entries(k.others)) { const are = of.split(' ').filter(isCar); if (are.length) calls += n; for (const id of are) elsewhere[id] = (elsewhere[id] ?? 0) + n; }
  const most = Math.max(0, ...Object.values(k.cars).map((c) => c.calls), ...Object.values(elsewhere));
  return Object.entries(k.cars).map(([id, c]) => ({ id, basis: checked[id]?.basis === 'wrote' ? 'wrote' : c.calls ? 'read' : 'named', mentions: c.calls + c.named, first_at: c.first ?? k.first, last_at: c.last ?? k.last,
    about: checked[id]?.about ?? (c.named > 0 || (c.alone > 0 && c.calls === most && c.calls * 2 >= calls && c.timing < c.calls * 0.6)) }));
}

export function chatsHere({ root = homedir(), store }) {
  const projects = join(root, '.claude', 'projects'); const codex = join(root, '.codex', 'sessions'); const index = join(root, '.claude', 'session-index.db');
  const dirs = (d) => { try { return readdirSync(d, { withFileTypes: true }); } catch { return []; } };
  // Every file of every chat, the workers' files with the chat they worked for. The runner's own sessions are chats of the app already.
  function files() {
    const out = [];
    for (const p of dirs(projects)) {
      if (!p.isDirectory() || p.name.includes('-agent-chats-')) continue; const at = join(projects, p.name);
      for (const f of dirs(at)) {
        if (f.isFile() && f.name.endsWith('.jsonl')) out.push({ door: 'claude-code', chat: f.name.slice(0, -6), path: join(at, f.name), worker: false });
        if (f.isDirectory()) { const w = join(at, f.name, 'subagents'); if (existsSync(w)) for (const s of readdirSync(w, { recursive: true })) if (String(s).endsWith('.jsonl')) out.push({ door: 'claude-code', chat: f.name, path: join(w, String(s)), worker: true }); }
      }
    }
    for (const y of dirs(codex)) for (const m of dirs(join(codex, y.name))) for (const d of dirs(join(codex, y.name, m.name))) for (const f of dirs(join(codex, y.name, m.name, d.name))) if (f.name.endsWith('.jsonl')) out.push({ door: 'codex', chat: f.name.slice(-42, -6), path: join(codex, y.name, m.name, d.name, f.name), worker: false });
    return out;
  }

  // The chats that changed since the last pass and are about one of the cars, or touched one. since: skip files older than this on the first
  // pass. whichAreCars(ids) says which ids are cars; it is asked once for each. checked: { chat: { car: { basis, about } } }, or false for one that
  // reaches Nuke another way. Call keep() when the rows are where they belong: until then the next pass finds them again.
  async function changed(cars, { since = 0, checked = {}, whichAreCars = async (ids) => ids } = {}) {
    const file = join(store, 'chats.json'); let state = {}; try { state = JSON.parse(readFileSync(file, 'utf8')); } catch { /* first pass */ }
    const key = JSON.stringify(cars.map((c) => [c.id, c.vin, c.names])); if (state.key !== key) state = { key, files: {}, chats: {}, ids: state.ids ?? {} };  // another car or name: read again
    const moved = new Set();
    for (const f of files()) {
      let s; try { s = statSync(f.path); } catch { continue; } const was = state.files[f.path] ?? 0;
      if (s.size <= was || (was === 0 && s.mtimeMs < since)) continue;
      const at = `${f.door} ${f.chat}`; const before = state.chats[at]; const r = addTo(before, f.path, was, cars, f.worker); state.files[f.path] = r.end; state.chats[at] = r.known; moved.add(at);
    }
    const found = [...moved].filter((at) => checked[at.split(' ')[1]] !== false && Object.keys(state.chats[at].cars).length && state.chats[at].first);
    const ask = [...new Set(found.flatMap((at) => Object.keys(state.chats[at].others).flatMap((of) => of.split(' '))))].filter((id) => state.ids[id] === undefined);
    for (let i = 0; i < ask.length; i += 150) { const part = ask.slice(i, i + 150); const are = new Set(await whichAreCars(part)); for (const id of part) state.ids[id] = are.has(id) ? 1 : 0; }
    const keep = () => { writeFileSync(`${file}.new`, JSON.stringify(state)); renameSync(`${file}.new`, file); };
    return { keep, rows: found.map((at) => { const [door, chat] = at.split(' '); const k = state.chats[at];
      return { door, external_id: chat, title: k.title ? cutOld(k.title) : null, turns: k.turns, said: k.typed, started_at: k.first, last_at: k.last, cars: carsOf(k, (id) => state.ids[id] === 1, checked[chat]) }; }) };
  }

  // What was said in one chat, in order: the person's words and the agent's, without its steps, and without keys.
  async function text({ door, external_id: chat }) {
    const own = files().filter((f) => f.door === door && f.chat === chat); const out = [];
    const add = (who, body, at, id) => { const b = cutOld(body).trim().slice(0, 40_000); if (b) out.push({ id: turnId(chat, id ?? `${who} ${at} ${b.slice(0, 200)}`), who, kind: 'text', body: b, said_at: at }); };
    for (const f of own) for (const { line } of linesOf(f.path)) {
      if (door === 'codex') {
        if (!/"(UserMessage|user_message|AgentMessage|agent_message)"/.test(line.subarray(0, 400).toString())) continue; const d = json(line); const p = d?.payload ?? {}; if (d?.type !== 'event_msg') continue; const t = p.item?.type ?? p.type;
        if (t === 'UserMessage' || t === 'user_message') add('person', ownWords(p.message ?? plain(p.item?.content)), d.timestamp, p.item?.id); else if (t === 'AgentMessage' || t === 'agent_message') add('agent', p.message ?? plain(p.item?.content), d.timestamp, p.item?.id);
        continue;
      }
      const maybe = (line.includes('"type":"user"') && !line.includes('"tool_result"')) || line.includes('queued_command') || (!f.worker && line.includes('"type":"assistant"') && line.includes('"type":"text"')); if (!maybe) continue;
      const d = json(line); if (!d) continue;
      if (d.type === 'assistant') { if (!d.isSidechain && !d.forkedFrom) add('agent', plain(d.message?.content), d.timestamp, d.uuid); } else { const w = typedIn(d); if (w) add('person', w, d.timestamp, d.uuid); }
    }
    if (!out.length && door === 'claude-code' && existsSync(index)) {
      const { DatabaseSync } = await import('node:sqlite'); const db = new DatabaseSync(index, { readOnly: true });
      try {
        for (const r of db.prepare('select ts, role, body from messages where session_id = ? order by rowid').all(chat)) {
          if (r.role === 'assistant') add('agent', r.body.replace(/\[tool:?[\s\S]*?\}\](?=\s|$)/g, ' ').replace(/^\s*\[tool[\s\S]*$/, ' '), r.ts); else if (r.role === 'user') add('person', ownWords(r.body), r.ts);
        }
      } finally { db.close(); }
    }
    // the same words twice, as when a message is stored again where it was picked up
    const had = new Set(); return out.sort((a, b) => (a.said_at < b.said_at ? -1 : a.said_at > b.said_at ? 1 : 0)).filter((t) => { const k = `${t.who} ${t.body}`; if (had.has(k) && t.body.length > 12) return false; had.add(k); return true; });
  }
  return { files, changed, text, name: basename(root) };
}
