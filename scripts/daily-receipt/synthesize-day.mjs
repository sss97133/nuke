#!/usr/bin/env node
/**
 * The words of a work day, written from what its photographs were read to show.
 *
 * One model call for one day, text only: the rows read part by part (work_session_place_facts) and the setting out of the photographs'
 * notes. A note of a single photograph names the wrong part about half the time (a whole series can call a rusted rocker panel a roof
 * rail), so damage, repairs and new parts come from the rows alone, and the notes lose every word of that kind before the model sees them.
 * They are read signed out, through vehicle_images_public: a public page is written from what a visitor may see, and a private car's days
 * from their rows alone. The call runs under the owner's Claude login, in one turn and without tools (runClaudeDirect), never on a metered key.
 *
 * work_session_words_due names the days whose words were written without these rows, or with others. work_session_words_land takes the
 * new words, keeps the ones before them, and refuses words that go against the rows. The reason goes back to the model; after a
 * second refusal the database writes the day from its rows (20261231235953_day_words_follow_places).
 *
 *   dotenvx run -- node scripts/daily-receipt/synthesize-day.mjs --due 2 [--budget-seconds 240] [--out file]   step 7 of subscription-reader-batch.sh
 *   dotenvx run -- node scripts/daily-receipt/synthesize-day.mjs --vehicle-id <uuid> [--date YYYY-MM-DD] [--dry-run]   one car's due days; --dry-run lands nothing
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { client, arg } from '../doubts/db.mjs';
import { runClaudeDirect, readCliResult, answerJsonFrom, isUsageLimit } from '../doubts/readers.mjs';

export const MODEL = 'claude-opus-5-6';
export const PROMPT_VERSION = 'day-words-2026-12-31';
const CALL_TIMEOUT_MS = 150_000;
const WORK_TYPES = new Set(['labor', 'inspection', 'documentation', 'parts_sourcing', 'acquisition', 'mixed']);
// A note that says a part is damaged, worked on or new says it of the wrong part too often: such a label is left out whole.
export const SAYS_STATE = new RegExp('\\b(new|fresh|replac|renew|repro|aftermarket|repair|patch|weld|cut|remov|missing|strip|bare|raw|rust|perforat|pitt|corro|rot|hole|crack|dent|damag|torn'
  + '|tear|worn|wear|broken|bent|fray|fad|age|old|dirt|grim|expos|instal|fitted|fabricat|prime|coat|paint|sand|grind|ground|mask|tape|seal|solder|splice|loose|disconnect|detach|pull|peel|lift|fold|hang|dangl|open|partial'
  + '|incomplete|unfinish|restor|rebuil|refinish|polish|clean)[a-z]*\\b', 'i');
const here = (f) => readFileSync(new URL(f, import.meta.url), 'utf8').trim();
export const systemPrompt = () => `${here('day-synthesis-prompt.md')}\n${here('day-synthesis.schema.json')}`;

const known = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v != null && v !== 'unknown' && !(Array.isArray(v) && !v.length)));

// One photograph as the model gets it: the setting, in fields a visitor may read, and minutes instead of a time of day. Where a place row was
// read from it, the row alone tells it: the note of a close view of sheet metal calls the whole interior stripped with the seat still in it. No
// coat of paint either: bare metal and primer were told apart wrongly too often (2026-12-31, both checked against the photographs by eye).
const APART = { assembled: 'assembled', partial: 'partly apart', stripped: 'partly apart' };
export function noteOf(photo, i, firstAt, readAs = []) {
  const b = photo.note ?? {}; const at = { n: i + 1, min: Math.round((Date.parse(photo.taken_at) - firstAt) / 60000), scene: b.scene_type };
  if (readAs.length) return known({ ...at, read_as: readAs });
  return known({ ...at, phase: b.build_phase_guess, state: APART[b.state_observations?.completeness],
    in_view: (Array.isArray(b.components_seen) ? b.components_seen : []).map((c) => c?.label).filter((l) => typeof l === 'string' && !SAYS_STATE.test(l)).slice(0, 8) });
}

export function question({ vehicle = null, days = [], facts = {}, photos, refused = null }) {
  const firstAt = photos.length ? Date.parse(photos[0].taken_at) : 0; const places = facts?.places ?? [];
  const name = (r) => [places.find((p) => p.place_key === r.place_key)?.place ?? r.place_key, r.side].filter(Boolean).join(', ');
  const readAs = (id) => (facts?.readings ?? []).filter((r) => r.image_id === id).map((r) => `${name(r)}: ${r.state}`);
  return JSON.stringify(known({ VEHICLE: vehicle, DAY: days, PLACES: places, NOTES: photos.map((p, i) => noteOf(p, i, firstAt, readAs(p.id))), REFUSED: refused }));
}

// The model's answer as the row takes it, one line each. The operations under the words are the rows' own (work_session_words_land).
export function wordsFrom(a, frames, model, at = new Date().toISOString()) {
  const line = (v) => (typeof v === 'string' && v.trim() ? v.replace(/\s+/g, ' ').trim() : null);
  return { title: line(a?.title)?.replace(/\.$/, '') ?? null, work_description: line(a?.work_description), work_type: WORK_TYPES.has(a?.work_type) ? a.work_type : null,
    synthesis: { schema_version: 'day-synth-2', prompt_version: PROMPT_VERSION, synthesis_model: model, synthesized_at: at, frame_count: frames } };
}

// One call: { words }, or { why } when the answer held none. A call that did not end is thrown; limit says the plan had no room for it.
export async function askDay(day, { ask = runClaudeDirect, env = process.env } = {}) {
  let r;
  try { r = readCliResult(await ask({ system: systemPrompt(), parts: [{ text: question(day) }], model: MODEL }, env, { timeoutMs: CALL_TIMEOUT_MS })); } catch (e) { r = { error: e.message }; }
  if (r.error) throw Object.assign(new Error(r.error), { limit: Boolean(r.stop) || isUsageLimit(r.error) });
  try { return { words: wordsFrom(answerJsonFrom(r.text), day.photos.length, r.model ?? MODEL), usage: r.usage }; } catch { return { words: null, why: 'the answer held no JSON object', usage: r.usage }; }
}

// build-day.mjs, run by hand, holds the day in memory and writes the row itself.
export async function synthesizeDay({ photos, byok, DATE, vehicleLabel }, deps = {}) {
  if (!photos?.length) return { ok: false, reason: 'no_frames' };
  try {
    const { words, why } = await askDay({ vehicle: vehicleLabel, days: [DATE], photos: photos.map((p) => ({ id: p.id, taken_at: p.taken_at, note: byok(p) })) }, deps);
    if (!words?.title || !words.work_description) return { ok: false, reason: why ?? 'no title or description' };
    return { ok: true, title: words.title, work_type: words.work_type ?? 'mixed', work_description: words.work_description, metadata: { synthesis: words.synthesis } };
  } catch (e) { return { ok: false, reason: e.message }; }
}

const visitorEnv = (env) => ({ SUPABASE_URL: env.SUPABASE_URL ?? env.VITE_SUPABASE_URL, SUPABASE_SECRET_KEY: env.VITE_SUPABASE_ANON_KEY ?? env.SUPABASE_ANON_KEY });
const dayAfter = (d) => new Date(Date.parse(`${d}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);

export async function main(argv = process.argv.slice(2), env = process.env, { db = client(env), visitor = client(visitorEnv(env)), ask = runClaudeDirect, now = Date.now } = {}) {
  const car = arg(argv, '--vehicle-id', null); const on = arg(argv, '--date', null); const out = arg(argv, '--out'); const dry = argv.includes('--dry-run');
  if (!car && !argv.includes('--due')) throw new Error('--due <n> or --vehicle-id <uuid> required');
  const limit = Number(arg(argv, '--due', 50)); const budget = Number(arg(argv, '--budget-seconds', car ? 3600 : 240)); const t0 = now();
  const s = { cli: 'work-day-words', frames: 0, read: 0, due: 0, by_rows: 0, refused: 0, errors: 0, stopped: null, dry_run: dry,
    tokens: { input_tokens: 0, output_tokens: 0, cache_read: 0, cache_write: 0 } };
  const detail = []; const labels = new Map();
  // once an hour one more car takes its turn, whose readings are older than a day
  const turn = !car && new Date(t0).getUTCMinutes() < 10 ? Math.floor(t0 / 3_600_000) : null;
  const days = (await db.rpc('work_session_words_due', { p_vehicle_id: car, p_turn: turn, p_limit: limit }) ?? []).filter((d) => !on || d.session_date === on);
  s.due = days.length;
  for (const d of days) {
    if (s.stopped || (now() - t0) / 1000 >= budget) break;
    if (!labels.has(d.vehicle_id)) {
      const [v] = await db.req(`vehicles?select=year,make,model&id=eq.${d.vehicle_id}`) ?? [];
      labels.set(d.vehicle_id, v ? [v.year, v.make, v.model].filter(Boolean).join(' ') : null);
    }
    const photos = await visitor.req(`vehicle_images_public?select=id,taken_at,note:ai_scan_metadata->byok_deep_analysis&vehicle_id=eq.${d.vehicle_id}`
      + `&taken_at=gte.${d.session_date}T00:00:00Z&taken_at=lt.${dayAfter(d.session_date)}T00:00:00Z&vehicle_image_gallery_eligible=is.true&order=taken_at,id`) ?? [];
    s.frames++;  // in the heartbeat's terms (reader-heartbeat.mjs): days taken up, and days that got their words (read)
    let refused = d.refused ?? null;
    for (let tries = 0; tries < 2 && !s.stopped; tries++) {
      try {
        const r = await askDay({ vehicle: labels.get(d.vehicle_id), days: d.days, facts: d.facts, photos, refused }, { ask, env });
        for (const k of Object.keys(s.tokens)) s.tokens[k] += r.usage?.[k] ?? 0;
        if (dry) { s.read++; detail.push({ session_id: d.session_id, date: d.session_date, photos: photos.length, ...r }); break; }
        const l = await db.rpc('work_session_words_land', { p_session_id: d.session_id, p_facts_key: d.facts_key, p_words: r.words, p_why: r.why ?? null });
        detail.push({ session_id: d.session_id, date: d.session_date, photos: photos.length, title: r.words?.title ?? null, ...l });
        if (l.status === 'refused') { s.refused++; refused = l.why; continue; }
        if (l.status === 'landed') { s.read++; if (l.by === 'rows') s.by_rows++; } else s[l.status] = (s[l.status] ?? 0) + 1;
        break;
      } catch (e) {
        // no room in the plan: the day was not taken up and stays due. Any other failure counts, and both end this run.
        if (e.limit) s.frames--; else s.errors++;
        s.stopped = String(e.message).slice(0, 160); detail.push({ session_id: d.session_id, date: d.session_date, error: s.stopped });
      }
    }
  }
  s.seconds = Math.round((now() - t0) / 1000);
  if (out && detail.length) writeFileSync(out, JSON.stringify({ ...s, detail }, null, 1));
  return dry ? { ...s, detail } : s;
}

if (process.argv[1] && process.argv[1] === fileURLToPath(import.meta.url)) {
  // exit 0 whenever the run reported: a usage limit is a stop in the summary, not a silent reader
  main().then((s) => console.log(JSON.stringify(s))).catch((e) => { console.error(e.message); process.exitCode = 1; });
}
