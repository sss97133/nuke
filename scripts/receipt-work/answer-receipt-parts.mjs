#!/usr/bin/env node
// Answerer for receipt_part_visible questions (department receipt_work_reconciliation, raised by reconcile-receipt-work.mjs).
// A reader looks at the candidate frames of one receipt line BLIND and answers the closed question: is the part on the line
// visible, and is it installed on this vehicle. Claimed through claim_evidence_judgments, which orders by priority (the
// line's amount, highest first), so a capped run spends its reads on the most money first. Answers land only through
// answer_evidence_judgment, which re-checks eligibility and the answer shape; nothing else is written.
//
// Blind: the task carries the line's words (description, part number) and the photo zone the reconciliation inferred, never
// the vendor, the price, the dates, an earlier answer or the asker's conclusion (BLIND_FIELDS). The reader is the
// subscription CLI (`claude -p`, the owner's login, cost 0) with the frames inside the question, in one turn and without
// tools (runClaudeDirect); the answer records the model id the CLI reports.
//
//   cd ~/nuke && dotenvx run -q -- node scripts/receipt-work/answer-receipt-parts.mjs [--limit 6] [--reclaim-minutes 30]
//        [--budget-seconds 240] [--dry-run] [--out file.json] [--owner <uuid>]   (--owner/--out come from the batch)
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { writeFileSync } from 'node:fs';
import { producerVersion } from '../garage/derivation-evidence.mjs';
import { client, arg } from '../doubts/db.mjs';
import { runClaudeDirect, readCliResult, answerJsonFrom, isUsageLimit, DIRECT_MODEL } from '../doubts/readers.mjs';
import { DEPARTMENT, QUESTION, ANSWER_SCHEMA } from './reconcile-receipt-work.mjs';

export const SCRIPT = 'scripts/receipt-work/answer-receipt-parts.mjs';
export const AGENT = 'receipt-part-reader';
export const MAX_LIMIT = 20;
export const IMAGE_EDGE = 1600;
// The only fields of a question's params a reader is shown.
export const BLIND_FIELDS = ['description', 'part_number', 'zone', 'end_hint'];
export const SYSTEM = 'You look at photographs and answer one closed question about them. You return one JSON object and nothing else.';

const RULES = [
  'You are a blind reader. Use ONLY the frames above and the receipt line words here.',
  'visible: "yes" when the part the line names can be seen in at least one frame; "no" when the frames show the area where it would be and it is not there or not shown; "cannot_tell" when the frames do not let you decide.',
  'installed: "yes" only when it is mounted on this vehicle; "no" when it is loose, boxed, on a bench or on another vehicle, and also when it is mounted on an engine, gearbox or axle that is itself out of the vehicle (on a stand, a hoist, a bench or the floor); "cannot_tell" otherwise, and always when visible is not "yes".',
  'frame: the file name of the frame that shows it best, for example "frame-2.jpg" (required when visible is "yes"); bbox: [x1,y1,x2,y2] on that frame, 0-999, or null.',
  'confidence 0..1. quote: one sentence on what in the frame shows it. Never guess: cannot_tell is an answer.',
];

// The blind task for one question: whitelisted line words, the frames as files, the closed answer format.
export function buildTask(params, frames) {
  const line = {};
  for (const k of BLIND_FIELDS) if (params[k] != null && params[k] !== '') line[k] = params[k];
  return {
    question: 'Is the part on this receipt line visible, installed on this vehicle, in any of these frames?',
    receipt_line: line,
    frames: frames.map((f) => f.file),
    rules: RULES,
    answer_format: { visible: 'yes|no|cannot_tell', installed: 'yes|no|cannot_tell', frame: 'one of the frame file names, or null',
      bbox: '[x1,y1,x2,y2] 0-999, or null', confidence: '0..1', quote: 'one sentence' },
  };
}

// Only the schema's keys survive; nothing else a model wrote reaches the store. The reader names the frame by its file, and this turns
// the file into the photo's id: when it copied the id itself, some answers cited a photo they were not describing.
export function closedAnswer(a, frames = []) {
  const out = {};
  for (const k of Object.keys(ANSWER_SCHEMA.properties)) if (k !== 'image_id' && a?.[k] !== undefined) out[k] = a[k];
  const named = a?.frame == null ? null : String(a.frame).trim().split('/').pop();
  out.image_id = named ? (frames.find((f) => f.file === named)?.image_id ?? `no such frame: ${named}`.slice(0, 80)) : null;
  if (typeof out.confidence === 'string' && out.confidence.trim() !== '' && Number.isFinite(Number(out.confidence))) out.confidence = Number(out.confidence);
  // "Not installed" is a word about a part in view. Of a part out of sight a photo can't tell: receipt_work_judgment_qualification drops
  // the other pair, and the answer with it.
  if (out.installed === 'no' && out.visible !== 'yes') out.installed = 'cannot_tell';
  return out;
}

// Local mirror of receipt_part_visible_answer_problems (the store refuses the same things).
export function answerProblems(params, a) {
  const p = []; const yn = ['yes', 'no', 'cannot_tell']; const cand = params.candidate_image_ids ?? [];
  if (!yn.includes(a.visible)) p.push('visible must be yes|no|cannot_tell');
  if (!yn.includes(a.installed)) p.push('installed must be yes|no|cannot_tell');
  if (typeof a.confidence !== 'number' || a.confidence < 0 || a.confidence > 1) p.push('confidence must be a number within 0..1');
  if (a.image_id != null) { if (typeof a.image_id !== 'string' || !cand.includes(a.image_id)) p.push('image_id must be one of candidate_image_ids'); }
  else if (a.visible === 'yes') p.push('visible = yes needs image_id');
  if (a.bbox != null) {
    const b = a.bbox;
    if (!Array.isArray(b) || b.length !== 4 || b.some((x) => typeof x !== 'number' || x < 0 || x > 999) || b[0] >= b[2] || b[1] >= b[3]) p.push('bbox must be [x1,y1,x2,y2] within 0..999, x1<x2, y1<y2');
    else if (a.image_id == null) p.push('bbox needs image_id');
  }
  if (a.quote != null && typeof a.quote !== 'string') p.push('quote must be text');
  if (a.installed === 'yes' && a.visible !== 'yes') p.push('installed = yes needs visible = yes');
  return p;
}

// What the model gets, in order: each frame under its file name, then the question.
export const questionParts = (params, frames) => [
  ...frames.flatMap((f) => [{ text: f.file }, { jpeg: f.data }]),
  { text: `${JSON.stringify(buildTask(params, frames))}\n\nReply with ONLY the answer JSON object, no other text.` },
];

async function readOne(db, q, env) {
  const ids = q.params.candidate_image_ids ?? [];
  if (!ids.length) throw new Error('no candidate frames');
  const { fetchImage } = await import('../photo-work-ledger/read-photos.mjs');
  const rows = await db.req(`vehicle_images?select=id,image_url&vehicle_id=eq.${q.vehicle_id}&id=in.(${ids.join(',')})`);
  const urls = new Map(rows.map((r) => [r.id, r.image_url]));
  const frames = [];
  for (const id of ids) {
    if (!urls.get(id)) continue;
    frames.push({ file: `frame-${frames.length + 1}.jpg`, image_id: id, data: (await fetchImage(urls.get(id), IMAGE_EDGE)).data });
  }
  if (!frames.length) throw new Error('no candidate frame could be fetched');
  let r;
  try { r = readCliResult(await runClaudeDirect({ system: SYSTEM, parts: questionParts(q.params, frames) }, env)); } catch (e) { r = { error: e.message }; }
  if (r.error) throw Object.assign(new Error(r.error), { stop: r.stop, photos: frames.length });  // photos: they were sent, answer or not
  return { ...r, frames };
}

// What a reading used, for the person's usage ledger (file_evidence_judgment_usage). Tokens in include the cached ones, as in its other rows.
export const usageRow = (q, claimedBy, { outcome, photos, model = null, usage = null, list_cost_usd = null }) => ({
  p_id: q.id, p_claimed_by: claimedBy, p_outcome: outcome, p_model: model ?? DIRECT_MODEL, p_photos: photos,
  p_input_tokens: usage ? usage.input_tokens + usage.cache_read + usage.cache_write : null, p_output_tokens: usage?.output_tokens ?? null, p_list_cost_usd: list_cost_usd });

export async function main(argv = process.argv.slice(2), env = process.env, { db = client(env), read = readOne } = {}) {
  const limit = Number(arg(argv, '--limit', 6)); const reclaim = Number(arg(argv, '--reclaim-minutes', 30));
  if (!(limit >= 1 && limit <= MAX_LIMIT)) throw new Error(`--limit must be 1..${MAX_LIMIT}`);
  const dry = argv.includes('--dry-run'); const out = arg(argv, '--out'); const budget = Number(arg(argv, '--budget-seconds', 240));
  const version = producerVersion(SCRIPT); const runId = randomUUID(); const claimedBy = `${AGENT}:${runId}`;
  const s = { cli: 'answer-receipt-parts', claimed: 0, answered: 0, refused: 0, refused_problems: {}, errors: 0, stopped: null, by_outcome: {}, usd_covered: 0, run_id: runId, dry_run: dry,
    frames_shown: 0, tokens: { input_tokens: 0, output_tokens: 0, cache_read: 0, cache_write: 0 } };
  if (dry) {
    const pending = await db.req(`evidence_judgment_requests?select=id,priority&department=eq.${DEPARTMENT}&question_kind=eq.${QUESTION}&status=eq.pending&order=priority.desc,created_at&limit=${limit}`);
    return { ...s, would_claim: pending.length, usd_covered: pending.reduce((a, r) => a + (r.priority ?? 0), 0) };
  }
  // One claim at a time, highest amount first, until the limit or the wall-time budget: a fire never strands claims it
  // will not read (a stranded claim waits --reclaim-minutes), and six slow reads cannot hold the batch for 24 minutes.
  // The claim hands out no more than the day's cap for this kind of question allows (platform_config evidence_judgment_daily_caps).
  const t0 = Date.now(); const detail = [];
  const file = async (q, used) => {
    try { await db.rpc('file_evidence_judgment_usage', usageRow(q, claimedBy, used)); } catch (e) { s.usage_unfiled = (s.usage_unfiled ?? 0) + 1; detail.push({ id: q.id, usage_unfiled: String(e.message).slice(0, 200) }); }
  };
  while (s.claimed < limit && !s.stopped && (Date.now() - t0) / 1000 < budget) {
    const [q] = await db.rpc('claim_evidence_judgments', { p_department: DEPARTMENT, p_question_kind: QUESTION, p_limit: 1, p_claimed_by: claimedBy, p_stale_minutes: reclaim });
    if (!q) break;
    s.claimed++;
    let used = null;  // what the question cost, whether or not its answer is taken
    try {
      const r = await read(db, q, env);
      used = { outcome: 'failed', photos: r.frames.length, model: r.model, usage: r.usage, list_cost_usd: r.list_cost_usd };
      s.frames_shown += r.frames.length; for (const k of Object.keys(s.tokens)) s.tokens[k] += r.usage?.[k] ?? 0;
      const answer = closedAnswer(answerJsonFrom(r.text), r.frames);
      const problems = answerProblems(q.params, answer);
      if (problems.length) { s.refused++; for (const x of problems) s.refused_problems[x] = (s.refused_problems[x] ?? 0) + 1; detail.push({ id: q.id, problems, usage: r.usage }); continue; }
      await db.rpc('answer_evidence_judgment', { p_id: q.id, p_claimed_by: claimedBy, p_answer: answer, p_answer_agent: AGENT, p_answer_model: r.model ?? 'unknown', p_answer_version: version });
      used.outcome = 'done'; s.answered++; s.usd_covered += q.priority ?? 0;
      const k = `${answer.visible}/${answer.installed}`; s.by_outcome[k] = (s.by_outcome[k] ?? 0) + 1;
      detail.push({ id: q.id, outcome: k, model: r.model, frames: r.frames.length, usage: r.usage });
    } catch (e) {
      s.errors++; detail.push({ id: q.id, error: String(e.message).slice(0, 200) });
      // a usage limit ends the run; the unanswered claim becomes reclaimable after --reclaim-minutes
      if (e.stop || isUsageLimit(e.message)) s.stopped = String(e.message).slice(0, 120);
      if (!used && e.photos) used = { outcome: s.stopped ? 'plan_limit' : 'failed', photos: e.photos };
    } finally { if (used) await file(q, used); }
  }
  s.seconds = Math.round((Date.now() - t0) / 1000);
  // the heartbeat's terms (reader-heartbeat.mjs): questions taken up and answered, so a run of fires that answers none is seen
  s.frames = s.claimed; s.read = s.answered;
  if (out && (s.claimed || s.errors)) writeFileSync(out, JSON.stringify({ ...s, detail }, null, 1));
  return s;
}

if (process.argv[1] && process.argv[1] === fileURLToPath(import.meta.url)) {
  // exit 0 whenever the run reported, as fact-doubt-cycle does: a usage limit is a stop in the summary, not a silent reader
  main().then((s) => { console.log(JSON.stringify(s)); process.exitCode = 0; })
    .catch((e) => { console.error(e.message); process.exitCode = 1; });
}
