#!/usr/bin/env node
// One bounded fire of the fact-doubt loop, run by subscription-reader-batch.sh on every full fire, so doubts are raised
// after ingestion and answered on the owner's subscription without an agent starting either script.
//   1. raise: raise-fact-doubts.mjs's main for up to --vehicles of the owner's vehicles, newest photo landings first, then
//      the rest round-robin (cursor in ~/nuke/logs/.fact-doubt-cursor). Raising is idempotent on the evidence state, so a
//      vehicle whose evidence did not change raises nothing.
//   2. answer: answer-fact-doubts.mjs's main, department-wide (--all-vehicles), up to --answer-limit pending doubts, on the
//      subscription reader (`claude -p`, no key). Each blind task is built from its own question row, so answering across
//      vehicles reads nothing of another question.
//   3. land: land-fact-doubt-readings.mjs's main posts every answered value doubt not yet landed (this fire's and any
//      earlier one's) to ingest-observation as a keyed reading with its photo as witness (fact_doubt_reread_v1). The fact
//      reader then counts it as one more reader: a second lineage establishes, a different value is a conflict.
//   4. words: answer-ownership-statements.mjs's main reads up to --words-limit statements like "I owned this car" that an auction comment
//      makes without a time, in one call. A rule found them and is often wrong there, so they are filed only after this answer.
// Writes only through the scripts' writers (raise_evidence_judgment, retire_evidence_judgment, claim_evidence_judgments,
// answer_evidence_judgment, ingest-observation). Prints one JSON summary line (counts and ids only, never a value or a reader's words).
//   dotenvx run -q -f ~/nuke/.env -- node scripts/doubts/fact-doubt-cycle.mjs --owner <uuid> [--vehicles 3]
//        [--answer-limit 6] [--land-limit 50] [--words-limit 30] [--window-hours 24] [--out file.json] [--dry-run]
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { client, arg } from './db.mjs';
import { main as raiseMain } from './raise-fact-doubts.mjs';
import { main as answerMain } from './answer-fact-doubts.mjs';
import { main as landMain } from './land-fact-doubt-readings.mjs';
import { main as wordsMain } from './answer-ownership-statements.mjs';
import { isUsageLimit } from './readers.mjs';

const UUID36 = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** Vehicles to raise this fire: recent landings first, then round-robin after the cursor, no repeats, at most n. */
export function pickVehicles({ recent, all, cursor, n }) {
  const out = [];
  const add = (id) => { if (out.length < n && UUID36.test(id ?? '') && !out.includes(id)) out.push(id); };
  for (const id of recent) add(id);
  const sorted = [...new Set(all)].filter((id) => UUID36.test(id)).sort();
  const start = cursor ? sorted.findIndex((id) => id > cursor) : 0;
  const order = start < 0 ? sorted : [...sorted.slice(start), ...sorted.slice(0, start)];
  let next = cursor ?? null;
  for (const id of order) {
    if (out.length >= n) break;
    if (!out.includes(id)) { add(id); next = id; }
  }
  return { vehicles: out, cursor: next };
}

export async function main(argv = process.argv.slice(2), env = process.env, deps = {}) {
  const owner = arg(argv, '--owner'); const n = Number(arg(argv, '--vehicles', 3));
  const answerLimit = Number(arg(argv, '--answer-limit', 6)); const windowHours = Number(arg(argv, '--window-hours', 24));
  const landLimit = Number(arg(argv, '--land-limit', 50)); const wordsLimit = Number(arg(argv, '--words-limit', 30));
  const dry = argv.includes('--dry-run'); const out = arg(argv, '--out');
  if (!UUID36.test(owner ?? '')) throw new Error('--owner <uuid> required');
  if (!(n >= 0 && n <= 20) || !(answerLimit >= 0 && answerLimit <= 50) || !(landLimit >= 0 && landLimit <= 200) || !(wordsLimit >= 0 && wordsLimit <= 30)) {
    throw new Error('--vehicles 0..20, --answer-limit 0..50, --land-limit 0..200, --words-limit 0..30');
  }
  const db = deps.db ?? client(env);
  const raise = deps.raise ?? raiseMain; const answer = deps.answer ?? answerMain; const land = deps.land ?? landMain; const words = deps.words ?? wordsMain;
  const cursorFile = deps.cursorFile ?? join(homedir(), 'nuke', 'logs', '.fact-doubt-cursor');
  const summary = { cli: 'fact-doubt-cycle', dry_run: dry, vehicles: [], raised: 0, existing: 0, retired: 0, skipped_no_frames: 0,
    answered: 0, answered_value: 0, failed: 0, pending_before: 0, landed: 0, land_duplicate: 0, land_refused: 0, land_failed: 0,
    words_asked: 0, words_answered: 0, words_tokens: 0,
    errors: 0, error_classes: {}, stopped: null };
  const err = (cls) => { summary.errors++; summary.error_classes[cls] = (summary.error_classes[cls] ?? 0) + 1; };

  // 1. raise
  const since = new Date(Date.now() - windowHours * 3600e3).toISOString();
  const owned = await db.req(`vehicles?select=id&or=(user_id.eq.${owner},owner_id.eq.${owner})&deleted_at=is.null&limit=2000`);
  const ownedSet = new Set(owned.map((v) => v.id));
  const landed = await db.req(`vehicle_images?select=vehicle_id&user_id=eq.${owner}&created_at=gte.${since}&vehicle_id=not.is.null&order=created_at.desc&limit=1000`);
  const recent = [...new Set(landed.map((r) => r.vehicle_id))].filter((id) => ownedSet.has(id));
  let cursor = null; try { cursor = readFileSync(cursorFile, 'utf8').trim() || null; } catch { /* first fire */ }
  const pick = pickVehicles({ recent, all: [...ownedSet], cursor, n });
  for (const vehicleId of pick.vehicles) {
    try {
      const s = await raise(['--vehicle', vehicleId, ...(dry ? ['--dry-run'] : [])], env);
      const actions = s.doubts.map((d) => String(d.action));
      const line = { vehicle_id: vehicleId, recent: recent.includes(vehicleId), doubts: s.doubts.length,
        raised: actions.filter((a) => a === 'inserted' || a === 'revived' || a === 'would_raise').length, retired: s.retired, skipped_no_frames: s.skipped_no_frames.length, errors: s.errors.length };
      summary.raised += line.raised; summary.existing += actions.filter((a) => a.startsWith('exists') || a === 'unchanged').length;
      summary.retired += s.retired; summary.skipped_no_frames += line.skipped_no_frames;
      if (s.errors.length) err('raise_item');
      summary.vehicles.push(line);
    } catch (e) { err('raise_vehicle'); summary.vehicles.push({ vehicle_id: vehicleId, error: String(e.message).slice(0, 120) }); }
  }
  if (!dry && pick.cursor) { try { mkdirSync(dirname(cursorFile), { recursive: true }); writeFileSync(cursorFile, pick.cursor); } catch { err('cursor'); } }

  // 2. answer (department-wide, subscription)
  if (answerLimit > 0) {
    try {
      const a = await answer(['--all-vehicles', '--limit', String(answerLimit), '--provider', 'subscription', ...(dry ? ['--dry-run'] : [])], env);
      summary.pending_before = a.pending_for_vehicle ?? 0;
      summary.answered = a.answered.filter((x) => x.outcome || x.would_ask).length;
      summary.answered_value = a.answered.filter((x) => x.outcome === 'value').length;
      summary.failed = a.failed.length;
      // why answers failed, as classes: the first words of an infrastructure error with ids and numbers removed, or
      // refused_locally for an answer the local validator refused (its problems can name a read value, so they stay out)
      for (const f of a.failed) {
        const cls = f.problems ? 'refused_locally' : `answer: ${String(f.error ?? 'unknown').replace(/[0-9a-f-]{36}|\d+/gi, '#').slice(0, 60)}`;
        summary.error_classes[cls] = (summary.error_classes[cls] ?? 0) + 1;
      }
      if (a.stopped) summary.stopped = String(a.stopped).slice(0, 120);
      // frames/read in the frame reader's terms: doubts taken up and doubts answered. reader-heartbeat.mjs carries a
      // zero-read run across fires on these, so a loop whose every answer fails is seen, not left green.
      summary.frames = summary.answered + summary.failed;
      summary.read = summary.answered;
    } catch (e) { err('answer'); summary.stopped = String(e.message).slice(0, 120); }
  }
  // 3. land readable answers as keyed readings (ingest-observation)
  if (landLimit > 0) {
    try {
      const l = await land(['--limit', String(landLimit), ...(dry ? ['--dry-run'] : [])], env);
      summary.landed = l.landed; summary.land_duplicate = l.duplicate; summary.land_refused = l.refused; summary.land_failed = l.failed + (l.link_failed ?? 0);
      for (const [cls, k] of Object.entries(l.refusal_classes ?? {})) summary.error_classes[`land ${cls}`] = (summary.error_classes[`land ${cls}`] ?? 0) + k;
      if (l.failed) err('land');
    } catch { err('land'); }
  }
  // 4. read the undated ownership statements: one call; none when the plan was at its limit a moment ago
  if (wordsLimit > 0 && !isUsageLimit(summary.stopped)) {
    try {
      const w = await words(['--limit', String(wordsLimit), ...(dry ? ['--dry-run'] : [])], env);
      summary.words_asked = w.claimed; summary.words_answered = w.answered; summary.words_tokens = w.tokens.input + w.tokens.output;
      for (const [cls, k] of Object.entries(w.error_classes)) summary.error_classes[`words: ${cls}`] = (summary.error_classes[`words: ${cls}`] ?? 0) + k;
      if (w.stopped) summary.stopped = w.stopped;
      // a call that brings nothing back counts as one that read nothing, as in step 2
      summary.frames = (summary.frames ?? 0) + w.claimed; summary.read = (summary.read ?? 0) + w.answered;
    } catch (e) { err(`words: ${String(e.message).replace(/[0-9a-f-]{36}|\d+/gi, '#').slice(0, 60)}`); }
  }
  // a receipt file only when the fire did something (the wrapper keeps no empty files)
  const did = summary.raised + summary.retired + summary.answered + summary.failed + summary.landed + summary.land_refused + summary.words_asked + summary.errors > 0;
  if (out && did) { try { writeFileSync(out, JSON.stringify(summary)); } catch { err('out'); } }
  return summary;
}

if (process.argv[1] && process.argv[1] === fileURLToPath(import.meta.url)) {
  main().then((s) => { console.log(JSON.stringify(s)); process.exitCode = s.errors ? 1 : 0; })
    .catch((e) => { console.error(String(e.message).slice(0, 200)); process.exitCode = 1; });
}
