#!/usr/bin/env node
// Department: receipt-to-work evidence reconciliation. Producer for every vehicle with linked receipts.
//
// Deterministic, no model calls (it does read and write the database over the Supabase REST API). For each vehicle it reads
// public.receipt_work_lines (migration 20261111210000: receipt lines x EXIF-dated, eligible photos by zone x work_sessions x
// timeline_events), writes one signed garage_derivation_evidence row (kind receipt_work_correlation) per line, and — the
// trigger — raises a parameterized evidence_judgment_requests row wherever a photographed zone after purchase needs a visual
// judgment. Every row is a proposed contextual relationship, never proof; nothing here claims an installation.
//
// Lifecycle (append-only, every change signed with this run):
//   - unchanged subject (same content hash): skipped; changed: new row written, prior superseded (superseded_by = new row)
//   - vanished subject (line removed, receipt removed/superseded/duplicate, link retired): a 'source_withdrawn' retraction
//     row is written and the prior row superseded by it. Vehicles are discovered from active links AND from active
//     evidence or live judgments, so retiring a vehicle's last link still reaches it.
//   - judgments: identity is the question content (question_hash over the params); raise_evidence_judgment inserts new
//     content, revives identical content that was cancelled/withdrawn, and leaves open or answered identical content alone.
//     Any pending, claimed or answered question this run no longer asks is retired (cancelled / withdrawn, answer kept),
//     with the reason: content_changed (superseded_by the new question), frame_withdrawn, source_withdrawn or not_asked.
//   - next photos (--next-photos <n>, off by default): a bought part no photo has shown yet is asked again, or for the first time
//     when its words name no photo area, on photos not tried whose own stored reading names it (receipt_part_next_frames,
//     migration 20261230231700). At most n such questions a run, highest amount first, from one vehicle: the named one, or each
//     in turn by the clock, and never more than is left of the day's cap for all vehicles (evidence_judgment_cap_left, a row in
//     platform_config). The question carries round and chosen_because; an open one stands until the database's check
//     finds something against it, so a reading that lands meanwhile does not re-ask it.
// Undo a run: rollback_garage_derivation_run(run_id, reason, false) and rollback_evidence_judgment_run(run_id, reason, false).
//
//   node scripts/receipt-work/reconcile-receipt-work.mjs --user-id <uuid> [--vehicle-id <uuid> ...] [--window-days 90]
//        [--run-id <uuid>] [--no-db] [--keep-answered] [--next-photos <n>] [--out scratch.jsonl]
import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { fromReceiptWorkLine, retractionFromReceiptWork, canonical, sha256, producerVersion, PRODUCER_AGENT, RECEIPT_WORK_RELATIONSHIP } from '../garage/derivation-evidence.mjs';

export const SCRIPT = 'scripts/receipt-work/reconcile-receipt-work.mjs';
export const DEPARTMENT = 'receipt_work_reconciliation';
export const QUESTION = 'receipt_part_visible';
const PROJECT_URL = 'https://qkgaybvrernstplzjaam.supabase.co';

export const ANSWER_SCHEMA = {
  type: 'object', required: ['visible', 'installed', 'confidence'],
  properties: {
    visible: { enum: ['yes', 'no', 'cannot_tell'], description: 'the part named on the receipt line is visible in at least one cited frame' },
    installed: { enum: ['yes', 'no', 'cannot_tell'], description: 'it is mounted on this vehicle (not loose, boxed, or on a bench)' },
    image_id: { type: ['string', 'null'], description: 'the cited frame that shows it best (must be one of candidate_image_ids)' },
    bbox: { type: ['array', 'null'], description: '[x1,y1,x2,y2] 0-999 on that frame' },
    confidence: { type: 'number', minimum: 0, maximum: 1 },
    quote: { type: 'string', description: 'what in the frame shows it, in a sentence' },
  },
};

// The trigger: which conclusions need a judgment, and the parameterized question for one. Identity is the question's content.
export function judgmentFor(row, evidence, { runId, version }) {
  if (!row.judgment_needed || !row.item_id || !(row.image_ids ?? []).length) return null;
  if (!row.question_context) throw new Error(`receipt_work_lines row for item ${row.item_id} has no question_context (reader older than this producer)`);
  const candidate_image_ids = [...row.image_ids];
  const params = {
    question: 'Is the part on this receipt line visible, installed on this vehicle, in any of the candidate frames?',
    receipt_item_id: row.item_id, receipt_id: row.receipt_id, vehicle_id: row.vehicle_id, vendor_name: row.vendor_name,
    description: row.description, part_number: row.part_number, total_price: row.total_price, purchase_date: row.anchor_date,
    anchor_source: row.anchor_source, zone: row.zone, end_hint: row.end_hint, candidate_image_ids, days_to_first_photo: row.days_to_first_photo,
    trigger_conclusion: row.conclusion, logic_version: row.logic_version,
    // what an answer may and may not mean: a model's visual reading of a proposed context, not an owner Sign or proof of payment
    relationship: RECEIPT_WORK_RELATIONSHIP(row.relationship_status),
    printed_claims: evidence.evidence.printed_claims, source_custody: evidence.evidence.source_custody,
    lineage: evidence.evidence.lineage, reader_ineligible: row.reader_ineligible ?? {},
    // the canonical context computed by receipt_work_lines; claims and answers recompute it and refuse on any change
    context: row.question_context ?? null,
  };
  const question_hash = questionHash(params);
  const dedupe_key = sha256(canonical({ d: DEPARTMENT, q: QUESTION, s: row.item_id, qh: question_hash }));
  return {
    department: DEPARTMENT, question_kind: QUESTION, subject_table: 'receipt_items', subject_id: row.item_id,
    vehicle_id: row.vehicle_id, user_id: row.user_id, params, answer_schema: ANSWER_SCHEMA,
    priority: Math.max(0, Math.min(10000, Math.round(Number(row.total_price) || 0))),
    trigger_evidence_dedupe_key: evidence.dedupe_key,
    producer_agent: PRODUCER_AGENT, producer_script: SCRIPT, producer_version: version, run_id: runId, dedupe_key, question_hash,
  };
}
export const questionHash = (params) => sha256(canonical({ params, answer_schema: ANSWER_SCHEMA }));

// The same question on the photos receipt_part_next_frames picked. The context stays the reader's own but for the photos, which is
// what keeps the answer qualified; round and why each photo was picked sit beside it, where the reader of the photos is not shown them.
export function nextPhotosJudgment(row, next, evidence, opts) {
  if (next?.state !== 'ask' || !(next.image_ids ?? []).length || !row.question_context) return null;
  const image_ids = [...next.image_ids];
  const jr = judgmentFor({ ...row, judgment_needed: true, image_ids, question_context: { ...row.question_context, candidate_image_ids: image_ids } }, evidence, opts);
  if (!jr) return null;
  const params = { ...jr.params, round: next.round, chosen_because: next.chosen_because };
  const question_hash = questionHash(params);
  return { ...jr, params, question_hash, dedupe_key: sha256(canonical({ d: DEPARTMENT, q: QUESTION, s: row.item_id, qh: question_hash })) };
}

// Which vehicle's next photos this run looks up: one a run, each in turn every ten minutes (the reader's full fire), so the lookup's
// cost does not grow with the fleet and no state is kept.
export function nextPhotosVehicle(vehicles, now = Date.now()) {
  const sorted = [...vehicles].sort();
  return sorted[Math.floor(now / 600000) % sorted.length] ?? null;
}

// Vehicles with a part question answered in the last minutes. An answer opens the vehicle's next questions on the next run, its turn or
// not, so a no moves on to other photos within about ten minutes. The window covers two runs; asking twice raises nothing new.
export async function justAnswered(db, userId, now = Date.now(), minutes = 25) {
  const rows = await db.req(`evidence_judgment_requests?select=vehicle_id&department=eq.${DEPARTMENT}&question_kind=eq.${QUESTION}&user_id=eq.${userId}`
    + `&status=eq.answered&answered_at=gte.${new Date(now - minutes * 60000).toISOString()}&limit=1000`);
  return [...new Set((rows ?? []).map((r) => r.vehicle_id).filter(Boolean))];
}

// The database compares these photo lists as sets. Their order is a presentation
// detail, so an old answer is not a new question merely because ordering changed.
export function equivalentQuestionParams(a, b) {
  if (!a || !b || typeof a !== 'object' || typeof b !== 'object') return false;
  const normalize = (p) => {
    const copy = structuredClone(p);
    for (const [object, key] of [[copy, 'candidate_image_ids'], [copy.context, 'candidate_image_ids'], [copy.lineage, 'image_ids']]) {
      if (object && Array.isArray(object[key]) && object[key].every((v) => typeof v === 'string')) {
        object[key] = [...new Set(object[key])].sort();
      }
    }
    return canonical(copy);
  };
  return normalize(a) === normalize(b);
}

// Photo discovery can alter a search window without changing the item, its
// source or the question asked. Keep the earlier answer as historical testimony;
// it is not a current answer for a different candidate set.
export function sameQuestionApartFromPhotoContext(a, b) {
  if (!a || !b || typeof a !== 'object' || typeof b !== 'object') return false;
  const normalize = (p) => {
    const copy = structuredClone(p);
    for (const key of ['candidate_image_ids', 'days_to_first_photo', 'trigger_conclusion']) delete copy[key];
    if (copy.context) for (const key of ['candidate_image_ids', 'zone_photos_total', 'zone_photos_in_window', 'first_photo_day', 'conclusion']) delete copy.context[key];
    if (copy.lineage) delete copy.lineage.image_ids;
    return canonical(copy);
  };
  return normalize(a) === normalize(b);
}

// Live questions (pending, claimed, answered) for a vehicle that this run did not ask again.
export function staleJudgments(open, wanted) {
  return (open ?? []).filter((j) => ['pending', 'claimed', 'answered'].includes(j.status ?? 'pending') && !wanted.has(j.dedupe_key));
}

// Why a stale question is retired: a withdrawn source wins, then a withdrawn frame, then replaced content, else not asked.
const SOURCE_PROBLEMS = ['receipt_removed', 'receipt_superseded', 'receipt_duplicate', 'link_retired', 'line_removed', 'context_missing'];
export function retireKind(problems, replacement) {
  const p = problems ?? [];
  if (p.some((x) => SOURCE_PROBLEMS.includes(x))) return { kind: 'source_withdrawn', reason: p.filter((x) => SOURCE_PROBLEMS.includes(x)).join(', ') };
  if (p.some((x) => x.startsWith('frame_ineligible:'))) return { kind: 'frame_withdrawn', reason: p.filter((x) => x.startsWith('frame_ineligible:')).join(', ') };
  if (replacement) return { kind: 'content_changed', reason: p.includes('line_changed') ? 'line changed; re-asked with the current content' : 're-asked with changed content' };
  return { kind: 'not_asked', reason: p.length ? p.join(', ') : 'no longer asked by this producer' };
}

// Vehicles to visit: those with active links, plus those that still carry this department's active evidence or live questions.
export async function discoverVehicles(db, userId) {
  const sets = await Promise.all([
    db.req(`receipt_vehicle_links?select=vehicle_id&status=eq.linked&retired_at=is.null&user_id=eq.${userId}&vehicle_id=not.is.null&limit=100000`),
    db.req(`garage_derivation_evidence?select=vehicle_id&kind=eq.receipt_work_correlation&user_id=eq.${userId}&superseded_at=is.null&limit=100000`),
    db.req(`evidence_judgment_requests?select=vehicle_id&department=eq.${DEPARTMENT}&user_id=eq.${userId}&status=in.(pending,claimed,answered)&limit=100000`),
  ]);
  return [...new Set(sets.flat().map((r) => r.vehicle_id).filter(Boolean))];
}

function client({ url, key }) {
  const h = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  const req = async (path, init = {}) => {
    for (let attempt = 0; ; attempt++) {
      const res = await fetch(`${url}/rest/v1/${path}`, { ...init, headers: { ...h, ...(init.headers ?? {}) }, signal: AbortSignal.timeout(120000) });
      if (res.ok) { const t = await res.text(); return t ? JSON.parse(t) : null; }
      if ((res.status === 429 || res.status >= 500) && attempt < 4) { await new Promise((r) => setTimeout(r, 2000 * 2 ** attempt)); continue; }
      throw new Error(`${init.method ?? 'GET'} ${path.split('?')[0]} ${res.status} ${(await res.text()).slice(0, 300)}`);
    }
  };
  return { req };
}

export async function main(argv = process.argv.slice(2), env = process.env) {
  const opt = (n, d) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : d; };
  const many = (n) => argv.flatMap((a, i) => (a === n ? [argv[i + 1]] : []));
  const userId = opt('--user-id');
  if (!userId) throw new Error('--user-id required');
  const noDb = argv.includes('--no-db');
  const keepAnswered = argv.includes('--keep-answered');
  const nextPhotos = Number(opt('--next-photos', 0));
  if (!(Number.isInteger(nextPhotos) && nextPhotos >= 0 && nextPhotos <= 20)) throw new Error('--next-photos must be 0..20');
  const windowDays = Number(opt('--window-days', 90));
  const runId = opt('--run-id', randomUUID());
  const out = opt('--out');
  const key = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key) throw new Error('SUPABASE_SECRET_KEY required (reads go through the service role)');
  const db = client({ url: env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL, key });
  const version = producerVersion(SCRIPT);
  const ctx = { version };

  let vehicles = many('--vehicle-id');
  if (!vehicles.length) vehicles = await discoverVehicles(db, userId);
  const summary = { run_id: runId, producer_version: version, window_days: windowDays, dry_run: noDb, vehicles: {}, written: 0, unchanged: 0,
    superseded: 0, retracted: 0, judgments: 0, judgments_inserted: 0, judgments_revived: 0, judgments_unchanged: 0, judgments_kept_answered: 0, judgments_retired: {}, errors: [] };
  const scratch = [];
  const rpc = (fn, body) => db.req(`rpc/${fn}`, { method: 'POST', body: JSON.stringify(body) });
  // How many questions on next photos this run may raise, all vehicles together: what is left of the day's cap (a row, see
  // evidence_judgment_cap_left) less the questions already waiting. No cap to read, no question.
  let room = 0;
  const nextPhotosFor = new Set();
  if (nextPhotos > 0) {
    try { room = Number(await rpc('evidence_judgment_cap_left', { p_question_kind: QUESTION, p_less_open: true })) || 0; } catch (e) { summary.next_photos_cap_failed = e.message.slice(0, 200); }
    summary.next_photos_room = room;
  }
  if (room > 0) {
    nextPhotosFor.add(nextPhotosVehicle(vehicles));
    // without this list the vehicle in turn is still asked about, and every vehicle still gets its ordinary pass
    try { for (const v of await justAnswered(db, userId)) nextPhotosFor.add(v); } catch (e) { summary.just_answered_failed = e.message.slice(0, 200); }
  }
  const supersede = (priorId, newId, reason) => db.req(`garage_derivation_evidence?id=eq.${priorId}&superseded_at=is.null`, { method: 'PATCH',
    headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ superseded_at: new Date().toISOString(), superseded_by: newId, superseded_reason: reason }) });
  const insertEvidence = async (ev) => (await db.req('garage_derivation_evidence?on_conflict=dedupe_key&select=id', { method: 'POST',
    headers: { Prefer: 'resolution=ignore-duplicates,return=representation' }, body: JSON.stringify([ev]) }))?.[0];
  for (const vid of vehicles) {
    const vs = (summary.vehicles[vid] = { lines: 0, conclusions: {}, judgments: 0, withdrawn_subjects: {} });
    try {
      const rows = await rpc('receipt_work_lines', { p_vehicle_id: vid, p_window_days: windowDays });
      const withdrawals = await rpc('receipt_work_withdrawals', { p_vehicle_id: vid });
      // Fail before writing anything if the required database qualification is
      // unavailable. One vehicle-wide snapshot replaces a query per answer.
      const qualified = new Map();
      if (keepAnswered && !noDb) {
        const results = await rpc('receipt_work_judgment_qualification', { p_vehicle_id: vid });
        if (!Array.isArray(results)) throw new Error('receipt-work qualification returned an invalid result');
        for (const q of results) {
          if (!q.judgment_id || !q.receipt_item_id || !q.link_id || !['current', 'historical_photo_context'].includes(q.qualification) || qualified.has(q.judgment_id)) {
            throw new Error('receipt-work qualification returned an invalid or ambiguous judgment');
          }
          qualified.set(q.judgment_id, q);
        }
      }
      for (const w of withdrawals) vs.withdrawn_subjects[w.reason] = (vs.withdrawn_subjects[w.reason] ?? 0) + 1;
      const active = noDb ? [] : await db.req(`garage_derivation_evidence?select=id,subject_key,content_hash&kind=eq.receipt_work_correlation&vehicle_id=eq.${vid}&superseded_at=is.null&limit=100000`);
      const bySubject = new Map(active.map((a) => [a.subject_key, a]));
      const wanted = new Map();
      for (const row of rows) {
        vs.lines++; vs.conclusions[row.conclusion] = (vs.conclusions[row.conclusion] ?? 0) + 1;
        const ev = fromReceiptWorkLine(row, { runId }, ctx);
        const jr = judgmentFor(row, ev, { runId, version });
        scratch.push({ evidence: ev, judgment: jr });
        if (jr) { vs.judgments++; wanted.set(jr.dedupe_key, jr); }
        if (noDb) continue;
        const prior = bySubject.get(ev.subject_key);
        if (prior && prior.content_hash === ev.content_hash) { summary.unchanged++; continue; }
        const ins = await insertEvidence(ev);
        summary.written++;
        if (prior && ins?.id) { await supersede(prior.id, ins.id, `re-derived by run ${runId}`); summary.superseded++; }
      }
      // vanished subjects: a signed retraction supersedes the old conclusion
      for (const w of withdrawals) {
        const ret = retractionFromReceiptWork(w, { runId, vehicleId: vid, userId: w.user_id ?? userId }, ctx);
        scratch.push({ evidence: ret, judgment: null });
        if (noDb) continue;
        const ins = await insertEvidence(ret);
        if (ins?.id) { await supersede(w.evidence_id, ins.id, `source withdrawn (${w.reason}), run ${runId}`); summary.retracted++; }
      }
      if (noDb) continue;
      // Preserve a current answer or a historical reading when only the photo
      // search context changed. A historical reading is not promoted into a new answer.
      const retainedAnswerIds = new Set();
      const retainedAnswerKeys = new Set();
      const historicalAnswerIds = new Set();
      if (keepAnswered) {
        const wantedBySubject = new Map();
        for (const entry of wanted) {
          const subject = entry[1].subject_id;
          if (!wantedBySubject.has(subject)) wantedBySubject.set(subject, []);
          wantedBySubject.get(subject).push(entry);
        }
        const answered = await db.req(`evidence_judgment_requests?select=id,subject_id,dedupe_key,params&department=eq.${DEPARTMENT}&question_kind=eq.${QUESTION}&vehicle_id=eq.${vid}&status=eq.answered&limit=100000`);
        for (const a of answered) {
          if (a.params?.chosen_because) {
            // asked on photos picked by their readings: it answers no area pick, so only the database says whether it stands
            const q = qualified.get(a.id);
            if (q && q.receipt_item_id === a.subject_id && q.link_id === a.params.context?.link_id) {
              retainedAnswerIds.add(a.id);
              if (q.qualification === 'historical_photo_context') historicalAnswerIds.add(a.id);
            }
            continue;
          }
          const exact = wanted.get(a.dedupe_key);
          const match = exact?.subject_id === a.subject_id ? [a.dedupe_key, exact]
            : (wantedBySubject.get(a.subject_id) ?? []).find(([, jr]) => equivalentQuestionParams(a.params, jr.params)
              || sameQuestionApartFromPhotoContext(a.params, jr.params));
          if (match) {
            const q = qualified.get(a.id);
            if (q && q.receipt_item_id === a.subject_id && q.link_id === match[1].params.context?.link_id) {
              retainedAnswerIds.add(a.id);
              retainedAnswerKeys.add(match[0]);
              if (q.qualification === 'historical_photo_context') historicalAnswerIds.add(a.id);
            } else if (a.dedupe_key === match[0]) {
              // Inputs moved after this run read them. Do not re-raise the stale
              // key; retire it below and let the next run read the new context.
              wanted.delete(match[0]);
            }
          }
        }
      }
      for (const key of retainedAnswerKeys) wanted.delete(key);
      const raised = new Map();
      for (const jr of wanted.values()) {
        const [r] = await rpc('raise_evidence_judgment', { p_row: jr, p_run_id: runId });
        raised.set(jr.dedupe_key, r); if (r.action !== 'unchanged') room--;  // read under the same cap
        summary.judgments++; summary[`judgments_${r.action}`] = (summary[`judgments_${r.action}`] ?? 0) + 1;
      }
      const live = await db.req(`evidence_judgment_requests?select=id,dedupe_key,subject_id,status,round:params->round&department=eq.${DEPARTMENT}&question_kind=eq.${QUESTION}&vehicle_id=eq.${vid}&status=in.(pending,claimed,answered)&limit=100000`);
      const replacementFor = new Map([...wanted.values()].map((jr) => [jr.subject_id, raised.get(jr.dedupe_key)?.id]));
      for (const s of staleJudgments(live, wanted)) {
        // This is the same vehicle-wide snapshot used above. If the source moves
        // during the run, readers independently requalify and the next run can
        // retire the old answer; it cannot be promoted by retaining testimony.
        if (retainedAnswerIds.has(s.id)) {
          summary.judgments_kept_answered++;
          if (historicalAnswerIds.has(s.id)) summary.judgments_kept_historical = (summary.judgments_kept_historical ?? 0) + 1;
          continue;
        }
        const problems = await rpc('evidence_judgment_ineligibility', { p_id: s.id });
        // an open question on next photos is not this pass's to re-ask: it stands while the check has nothing against it
        if (s.round && s.status !== 'answered' && !(problems ?? []).length) { summary.next_photos_open = (summary.next_photos_open ?? 0) + 1; continue; }
        const replacement = replacementFor.get(s.subject_id) ?? null;
        const { kind, reason } = retireKind(problems, replacement);
        const to = await rpc('retire_evidence_judgment', { p_id: s.id, p_run_id: runId, p_kind: kind, p_reason: `${reason} (run ${runId})`,
          p_superseded_by: kind === 'content_changed' ? replacement : null });
        if (to !== 'unchanged') summary.judgments_retired[`${kind}:${to}`] = (summary.judgments_retired[`${kind}:${to}`] ?? 0) + 1;
      }
      if (room > 0 && nextPhotosFor.has(vid)) {
        const nexts = await rpc('receipt_part_next_frames', { p_vehicle_id: vid });
        vs.next_photos = {};
        for (const n of nexts) vs.next_photos[n.state] = (vs.next_photos[n.state] ?? 0) + 1;
        const rowFor = new Map(rows.filter((r) => r.item_id).map((r) => [`${r.item_id}|${r.link_id}`, r]));
        const asks = nexts.map((n) => ({ n, row: rowFor.get(`${n.item_id}|${n.link_id}`) })).filter((x) => x.row)
          .map(({ n, row }) => nextPhotosJudgment(row, n, fromReceiptWorkLine(row, { runId }, ctx), { runId, version })).filter(Boolean)
          .sort((a, b) => b.priority - a.priority || a.subject_id.localeCompare(b.subject_id)).slice(0, Math.min(nextPhotos, room));
        vs.next_photos_asked = [];
        for (const jr of asks) {
          const [r] = await rpc('raise_evidence_judgment', { p_row: jr, p_run_id: runId });
          summary.judgments++; summary[`judgments_${r.action}`] = (summary[`judgments_${r.action}`] ?? 0) + 1;
          if (r.action !== 'unchanged') room--;
          vs.next_photos_asked.push(r.id);
        }
      }
    } catch (e) { summary.errors.push(`${vid}: ${e.message}`); }
  }
  // a scheduled run that changed nothing leaves no scratch file (the subscription reader runs this every full fire)
  const changed = noDb || summary.written || summary.retracted || summary.judgments_inserted || summary.judgments_revived
    || Object.keys(summary.judgments_retired).length || summary.errors.length;
  if (out && changed) writeFileSync(out, scratch.map((x) => JSON.stringify(x)).join('\n') + '\n');
  summary.rollback = [`select * from rollback_garage_derivation_run('${runId}', '<reason>', false);`,
    `select * from rollback_evidence_judgment_run('${runId}', '<reason>', false);`];
  return summary;
}

if (process.argv[1] && process.argv[1] === fileURLToPath(import.meta.url)) {
  // one line: the subscription reader logs the last line of its readers' output
  main().then((s) => { console.log(JSON.stringify(s)); process.exitCode = s.errors.length ? 1 : 0; })
    .catch((e) => { console.error(e.message); process.exitCode = 1; });
}
