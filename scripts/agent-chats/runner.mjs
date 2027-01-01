// Answers, on this computer and on the person's own Claude login, what they write to an agent on a car's page in Nuke, and goes on working
// between their messages when they asked for that.
//
// A round (tick) says that this computer is there, takes what waits, and starts or goes on with sessions. What a session says goes back in
// order and more than once if need be: every turn has a fixed id, so it lands once. Whoever ends this program loses nothing: the messages not
// yet heard still wait in the database, a chat it was working on is still marked so, and the session itself is resumed.
import { constants, cpSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { GO_ON, MARBLE, TAKE_UP, briefFor, marbleSays, personSays, planNote } from './brief.mjs';
import { args, environment } from './fence.mjs';
import { startSession, turnId } from './session.mjs';
import { serveMarble, serveTools } from './tools.mjs';

// What the person asks is answered as long as their plan allows it. Work on its own stops earlier, so that their week is not gone when they
// come back: at 80% of the plan's fullest window, or after a tenth of it since they last wrote.
export const LIMITS = { share: 0.8, alone: 0.1, warmMs: 5 * 60_000, falls: 3, waitMs: 20_000 };

const COPY = { recursive: true, mode: constants.COPYFILE_FICLONE };  // takes no space on this disk until a copy is changed
const percent = (x) => `${Math.round(x * 100)}%`;
const read = (file) => { try { return readFileSync(file, 'utf8'); } catch { return null; } };
const parsed = (file, none) => { try { return JSON.parse(readFileSync(file, 'utf8')); } catch { return none; } };

// home: the runner's own folder. home/<chat>/work is where a session works; home/cars/<car> holds what every session about that car is given:
// notes.md (rulings, where things are), reference/ (papers), and papers.json (paths in the repository to copy). home/python, when it is there,
// is the Python the sessions use. earlier(chat) gives the text of a chat that is on this computer.
export function createRunner({ person, name, home, repo, nuke, earlier = async () => null, start = startSession, serve = serveTools, marble = serveMarble, now = Date.now, limits = LIMITS, model, log = () => {} }) {
  const chats = new Map(); let plan = null; let closing = false;
  const planNow = () => (plan && (!plan.resetsAt || Date.parse(plan.resetsAt) > now()) ? plan : null);
  const iso = () => new Date(now()).toISOString();

  function open(row) {
    let s = chats.get(row.id);
    if (!s) {
      const dir = join(home, row.id); mkdirSync(join(dir, 'work'), { recursive: true });
      s = { id: row.id, session: row.external_id, car: row.cars?.[0] ?? null, marble: row.door === 'marble', dir, folder: join(dir, 'work'), memory: { open: {}, falls: [], ...parsed(join(dir, 'memory.json'), {}) }, proc: null, tools: null,
        busy: false, alone: false, stopping: false, steps: 0, asked: 0, since: [], given: new Set(), out: [], taken: [], tokens: 0, state: null, doing: null, told: null, lastAt: now(), telling: null, timer: null, dirty: false };
      chats.set(row.id, s);
    }
    s.row = row; return s;
  }
  const keep = (s) => { const f = join(s.dir, 'memory.json'); writeFileSync(`${f}.new`, JSON.stringify(s.memory, null, 1)); renameSync(`${f}.new`, f); };

  // ---- what goes back to the chat
  const changed = (s) => { s.dirty = true; s.timer ??= setTimeout(() => { s.timer = null; tell(s); }, 400); };
  const add = (s, kind, body, detail, key) => { const id = key ?? turnId(s.session, kind, body, iso(), s.out.length); s.out.push({ id, kind, body, ...(detail ? { detail } : {}), said_at: iso() }); changed(s); return id; };
  function tell(s) {
    s.telling ??= (async () => {
      while (s.dirty) {
        s.dirty = false; const turns = s.out.slice(0, 50); const taken = s.taken.slice(); const { tokens } = s;
        try {
          await nuke.tell({ p_chat: s.id, p_turns: turns, p_state: s.state, p_doing: s.doing, p_taken: taken.length ? taken : null, p_tokens: tokens });
          s.out.splice(0, turns.length); s.taken.splice(0, taken.length); s.tokens -= tokens; if (s.out.length) s.dirty = true;
        } catch (e) { s.dirty = true; log(`${s.id} not told yet: ${e.message}`); break; }  // the next round tries again
      }
    })().finally(() => { s.telling = null; });
    return s.telling;
  }

  // ---- what a session does
  // Anything from the session proves that it has the messages it was given.
  const taken = (s) => { for (const m of s.since) if (!m.heard) { m.heard = true; s.taken.push(m.id); } };
  const heard = (s) => { s.lastAt = now(); if (!s.memory.started) { s.memory.started = true; keep(s); } taken(s); };
  const settle = (s) => { s.state = Object.keys(s.memory.open).length && (s.memory.nothingLeft || !s.row.goes_on) ? 'waiting' : 'resting'; s.doing = null; s.told = null; keep(s); changed(s); };
  const hold = (s, until, words) => { s.memory.until = until; s.state = 'working'; s.doing = words; keep(s); changed(s); };
  function broke(s, why) {
    log(`${s.id} broke off: ${why}`); s.busy = false;
    if (/already in use/i.test(why)) s.memory.started = true; else if (/no conversation found/i.test(why)) s.memory.started = false;
    s.memory.falls = s.memory.falls.filter((t) => t > now() - 3_600_000).concat(now());
    if (s.memory.falls.length <= limits.falls) return hold(s, now() + limits.waitMs * s.memory.falls.length, 'Starting again');
    s.memory.falls = []; s.memory.nothingLeft = true; taken(s); s.since = []; add(s, 'step', `It broke off ${limits.falls + 1} times and stopped: ${why.replace(/\s+/g, ' ').slice(0, 200)}`); return settle(s);
  }
  function finished(s, d) {
    heard(s); s.tokens += d.tokens;
    if (d.queued && d.ok) return changed(s);  // a message came while it was finishing: it goes straight on with that one
    s.busy = false;
    if (closing) return changed(s);  // still marked as working: the next start goes on with it
    if (s.braked) { s.since = []; return settle(s); }  // the next round says why
    if (s.stopping) { s.since = []; add(s, 'step', 'Stopped'); return settle(s); }
    if (d.limit) { const p = planNow(); return hold(s, p?.resetsAt ? Date.parse(p.resetsAt) + 60_000 : now() + 3_600_000, planNote(p)); }
    if (!d.ok) return broke(s, d.said || 'the session ended with an error');
    // two rounds on its own without a single step: there is nothing left, whatever it says
    s.memory.idle = s.alone && !s.steps ? (s.memory.idle ?? 0) + 1 : 0; if (s.memory.idle >= 2) s.memory.nothingLeft = true;
    s.memory.falls = []; s.since = []; return settle(s);
  }
  const hears = (s) => ({
    doing: (words) => { s.told = words; s.doing = words; changed(s); },
    ask: (q) => { s.asked += 1; const id = add(s, 'question', q.question, { choices: q.choices, ...(q.why ? { why: q.why } : {}), ...(q.photos ? { photos: q.photos, car: s.car } : {}) }, turnId(s.session, 'ask', q.question, iso(), s.asked)); s.memory.open[id] = q.question; if (q.photos) s.memory.shown = { ...s.memory.shown, [id]: q.photos.map((p) => p.id) }; keep(s); },
    file: async (f) => { const id = turnId(s.session, 'file', f.name, iso()); const path = await nuke.keep(s.id, id, f); add(s, 'file', f.title, { path, name: f.name, type: f.type, size: f.size }, id); },
    nothingLeft: () => { s.memory.nothingLeft = true; keep(s); },
  });

  async function prepare(s, given) {
    const reference = join(s.folder, 'reference'); mkdirSync(reference, { recursive: true }); mkdirSync(join(s.folder, 'proposals'), { recursive: true });
    if (existsSync(join(given, 'reference'))) cpSync(join(given, 'reference'), reference, COPY);
    for (const p of parsed(join(given, 'papers.json'), [])) { try { cpSync(join(repo, p), join(reference, p), COPY); } catch (e) { log(`${p} is not in the repository copy: ${e.message}`); } }
    if (s.row.continues && s.earlier === undefined) {
      const turns = await earlier(s.row.continues).catch(() => null); s.earlier = !!turns?.length;
      if (s.earlier) writeFileSync(join(reference, 'earlier-chat.md'), turns.map((t) => `## ${t.who === 'person' ? 'They' : 'Agent'}, ${t.said_at}\n\n${t.body}\n`).join('\n'));
    }
  }
  const over = (s, p) => (p.used >= limits.share ? `Paused: ${percent(p.used)} of your Claude plan is used. Write to it and it answers`
    : p.used - (s.memory.from ?? p.used) >= limits.alone ? `Paused: ${percent(p.used - s.memory.from)} of your Claude plan went by since you last wrote. Write to go on` : null);
  // One act for the person. Their rules decide in the database; what moves the screen also needs a screen that can. The turn has the act's own id.
  const acts = (s, abilities) => async (a) => {
    const known = abilities.find((x) => x.key === a.ability); if (!known) return { why: 'there is no such ability' };
    if (known.kind === 'show' && !s.screen?.can?.includes?.(a.ability)) return { why: 'the screen they are on cannot do that' };
    const id = randomUUID(); const { state } = await nuke.act(s.id, { ...a, id });
    add(s, 'step', { done: known.label, asked: `Asks you first: ${known.label}`, refused: `Turned off: ${known.label}` }[state] ?? known.label, { act: { id, ability: a.ability, kind: known.kind, car: a.car, args: a.args, state } }, id);
    return { state };
  };
  async function wake(s) {
    if (!s.tools) s.abilities = await nuke.abilities(s.id).catch((e) => { log(`no abilities: ${e.message}`); return null; }) ?? [];
    const may = { abilities: s.abilities, act: acts(s, s.abilities) };
    let brief = MARBLE; let python; let only = { builtIn: [], effort: 'low' };
    if (s.marble) s.tools ??= await marble({ query: nuke.query, show: (filter) => add(s, 'step', 'Changed the feed', { filter }), ...may });
    else {
      const given = join(home, 'cars', s.car); await prepare(s, given); only = {};
      s.tools ??= await serve({ car: s.car, folder: s.folder, nuke: nuke.forCar(s.car), on: hears(s), ...may });
      brief = briefFor({ car: await nuke.car(s.car), known: await nuke.known(s.car).catch((e) => { log(`nothing known of the ad: ${e.message}`); return null; }), notes: read(join(given, 'notes.md')) });
      if (existsSync(join(home, 'python', 'bin', 'python3'))) python = join(home, 'python');
    }
    const proc = start({ argv: args({ session: s.session, started: s.memory.started === true, brief, tools: s.tools, python, model, ...only }), folder: s.folder, env: environment(process.env, { python }), session: s.session, on: {
      turns: (list) => { heard(s); s.busy = true; for (const t of list) { if (t.kind === 'step') { s.steps += 1; if (!s.told) s.doing = t.body; } s.out.push({ ...t, said_at: iso() }); } changed(s); },
      plan: (p) => { plan = p; if (p.used !== null && s.alone && s.busy && !s.stopping && over(s, p)) { s.braked = true; s.stopping = true; s.proc.stop(); } },
      done: (d) => finished(s, d),
      end: (e) => { if (s.proc !== proc) return; s.proc = null; if (s.stopping && s.busy) finished(s, { ok: true, tokens: 0 }); else if (s.busy && !closing) broke(s, e.err || `the session ended with code ${e.code}`); s.busy = false; s.stopping = false; s.braked = false; },
    } });
    s.proc = proc;
  }
  // Where the photos of a question are when it is answered: a tap has put them on the car, typed words have not.
  async function placed(s, question) {
    const ids = s.memory.shown?.[question]; if (!ids) return null;
    const known = await nuke.forCar(s.car).photos(ids).catch(() => null); if (!known) return null;
    const on = new Set(known.filter((p) => p.vehicle_id === s.car).map((p) => p.id));
    return { on: ids.filter((i) => on.has(i)), off: ids.filter((i) => !on.has(i)) };
  }
  async function say(s, words, { ids = [], alone = false } = {}) {
    if (!s.proc) await wake(s);
    s.since.push(...(ids.length ? ids.map((id, i) => ({ id, words: words[i], heard: false })) : []));
    if (!s.busy) { s.steps = 0; s.told = null; s.doing = null; }
    s.alone = alone;
    s.busy = true; s.state = 'working'; s.lastAt = now(); s.memory.until = null; keep(s);
    s.proc.say([words].flat().join('\n\n')); changed(s);
  }

  // ---- one round
  const pause = (s, words) => { if (s.doing !== words) { s.state = 'resting'; s.doing = words; changed(s); } return false; };
  function mayGoOn(s) {
    if (s.memory.nothingLeft || closing) return false;
    const p = planNow(); if (!p || p.used === null) return true;
    if (!s.memory.from || p.used < s.memory.from) { s.memory.from = p.used; keep(s); }
    const why = over(s, p); return why ? pause(s, why) : true;
  }
  async function take(row) {
    if (!row.cars?.length && row.door !== 'marble') return; const s = open(row);
    if (row.stopped_at && row.stopped_at !== s.memory.stoppedAt) {
      s.memory.stoppedAt = row.stopped_at; const waits = s.memory.until; s.memory.until = null; keep(s);
      if (s.busy) { s.stopping = true; s.proc.stop(); return; }
      if (waits || (s.state ?? row.state) === 'working') { s.since = []; settle(s); }
    }
    if (s.stopping) return;
    if (row.goes_on && !s.memory.goesOn) { s.memory.nothingLeft = false; s.memory.idle = 0; s.memory.from = planNow()?.used ?? null; }
    if (row.goes_on !== s.memory.goesOn) { s.memory.goesOn = row.goes_on; keep(s); }

    const fresh = row.waiting.filter((m) => !s.given.has(m.id));
    if (fresh.length) {
      if (!s.proc) await wake(s);
      s.screen = fresh.findLast((m) => m.detail?.screen)?.detail.screen ?? s.screen;
      const words = await Promise.all(fresh.map(async (m, i) => (s.marble ? marbleSays({ body: m.body, screen: m.detail?.screen }) : personSays({ body: m.body, question: s.memory.open[m.detail?.answers], photos: await placed(s, m.detail?.answers), earlier: i === 0 && row.continues && !s.memory.started ? { ...row.continues, here: s.earlier } : null }))));
      await say(s, words, { ids: fresh.map((m) => m.id) });
      for (const m of fresh) { s.given.add(m.id); delete s.memory.open[m.detail?.answers]; }
      // what they write without tapping a question answers it too, when it is the only one
      if (Object.keys(s.memory.open).length === 1 && !fresh.some((m) => m.detail?.answers)) s.memory.open = {};
      Object.assign(s.memory, { nothingLeft: false, idle: 0, from: planNow()?.used ?? null }); keep(s); return;
    }
    if (s.busy || (s.memory.until && now() < s.memory.until)) return;
    const state = s.state ?? row.state;
    if (state === 'working' || (state === 'new' && !row.waiting.length)) await say(s, TAKE_UP(s.since.map((m) => m.words)), { alone: s.alone });
    else if (state === 'resting' && row.goes_on && mayGoOn(s)) await say(s, GO_ON, { alone: true });
  }

  return {
    chats,
    busy: () => [...chats.values()].some((s) => s.busy),
    plan: () => plan,
    // Rounds never overlap. A chat that fails does not hold up the others.
    async tick() {
      const beat = await nuke.beat('claude', name, planNow());
      for (const row of beat.chats) { try { await take(row); } catch (e) { log(`${row.id} not started: ${e.message}`); } }
      for (const s of chats.values()) {
        if (s.dirty && !s.timer) await tell(s);
        if (s.proc && !s.busy && now() - s.lastAt > limits.warmMs) s.proc.rest();
        if (!s.proc && !s.busy && !s.dirty && s.tools && now() - s.lastAt > limits.warmMs) { await s.tools.close(); chats.delete(s.id); }
      }
      return beat;
    },
    // Ends the sessions and hands in what they said. What they were on stays marked, so the next start goes on with it.
    async close() {
      closing = true; for (const s of chats.values()) if (s.busy) s.proc?.stop(); else s.proc?.rest();
      for (let i = 0; i < 40 && [...chats.values()].some((s) => s.proc); i += 1) await new Promise((r) => { setTimeout(r, 250); });
      for (const s of chats.values()) { clearTimeout(s.timer); s.timer = null; if (s.dirty) await tell(s); await s.tools?.close(); }
    },
  };
}
