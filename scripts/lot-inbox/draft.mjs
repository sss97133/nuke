#!/usr/bin/env node
// lot-inbox drafter: writes an evidence-bound draft reply for each open lot_inbox item that has none, or whose evidence
// changed (an owner answer landed, a receipt or reading was added). Reads lot_inbox_drafts_due_v1, asks the model on the
// owner's Claude subscription (`claude -p`, scripts/doubts/readers.mjs), and stores the result only through
// lot_inbox_draft_record_v1, which refuses any citation not in the evidence bundle, a stale bundle, a dollar figure, or a
// draft that is not postable (lot_inbox_draft_postable: <= 280 characters, at most one [confirm: ...] at the end).
// Nothing is posted anywhere: the seller reads the draft and posts it himself.
//
//   dotenvx run -q -- node scripts/lot-inbox/draft.mjs            # draft up to 6 due items
//   dotenvx run -q -- node scripts/lot-inbox/draft.mjs --limit 12 --dry-run
//
// Each run reports to job_assay_readings ('lot-inbox-drafter') through lot_inbox_drafter_gauge_v1. Scheduled on the Mac by
// launchd (ag.nuke.lot-inbox-drafter, every 10 min). Migration 20261202201500_lot_inbox.sql.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { scrubbedEnv, readCliResult } from '../doubts/readers.mjs';

const MODEL = 'claude-sonnet-5-5';
const TIMEOUT_MS = 180_000;
const MAX_CHARS = 280;
const TOPICS = ['body_paint', 'drivetrain', 'documents_title', 'interior', 'provenance', 'video_photos', 'general'];

export function buildPrompt(item) {
  return [
    'You draft one reply that a car seller will post himself in a Bring a Trailer auction comment thread.',
    `Vehicle: ${item.vehicle.year ?? ''} ${item.vehicle.make ?? ''} ${item.vehicle.model ?? ''}. The commenter is @${item.author}.`,
    `Kind of comment: ${item.kinds.join(', ')}. Topics: ${(item.topics.length ? item.topics : ['general']).join(', ')}.`,
    '',
    'Rules:',
    `- Start with "@${item.author} ". Two or three plain sentences, ${MAX_CHARS} characters at most in all. No marketing language.`,
    '- State only what the EVIDENCE items below say. Each item has a "ref". List every ref you relied on in "cited".',
    '- A receipt line shows a part was bought, not that it was installed or what was done to the car. Say "bought" or "on the receipts", never "replaced" or "installed", unless an owner_testimony item says so.',
    '- A code_reading is a number read off a photo; quote it as read. A gallery_photo is the photo the commenter cites; you may refer to it by its gallery number.',
    '- owner_testimony is the owner\'s own statement: you may use it, as his word.',
    '- Never write a price, a dollar amount, a bid, the reserve, or anything about money.',
    '- Write the reply so it can be posted as it stands. Never guess a fact the evidence does not give, and never leave a placeholder or a blank in the sentences.',
    '- If the reply rests on ONE fact only the owner can confirm, end the draft with exactly one "[confirm: <that fact, a few words>]" and put that same fact in "unknowns" as one short question, with one topic from: ' + TOPICS.join(', ') + '. Otherwise "unknowns" is []. Never more than one.',
    '- Do not repeat what the seller already said in SELLER_REPLIES; build on it.',
    '',
    'Reply with ONLY a JSON object: {"draft": string, "cited": [ref, ...], "unknowns": [] or [{"topic": string, "question": string}]}',
    '',
    `COMMENT (${item.posted_at}): ${JSON.stringify(item.comment)}`,
    `SELLER_REPLIES: ${JSON.stringify(item.seller_replies.map((s) => s.text))}`,
    `ANSWERED_OWNER_QUESTIONS: ${JSON.stringify(item.answered_owner_questions)}`,
    `EVIDENCE: ${JSON.stringify(item.evidence.items)}`,
  ].join('\n');
}

// The shape lot_inbox_draft_postable enforces in the database; checked here first so a bad draft is retried, not refused.
export function draftProblem(d) {
  const t = d.draft;
  if (t.length > MAX_CHARS) return `${t.length} characters (max ${MAX_CHARS})`;
  if (/[⟨⟩]/.test(t)) return 'placeholder in the text';
  if (!/^[^\][]*(\[confirm: [^\][]+\])?$/.test(t)) return 'a [confirm: ...] slot must be single and at the very end';
  const slot = /\[confirm: /.test(t);
  if (d.unknowns.length > 1) return `${d.unknowns.length} unknowns (max 1)`;
  if (slot !== (d.unknowns.length === 1)) return 'the [confirm: ...] slot and the unknown must come together';
  const sentences = t.replace(/\[confirm: [^\]]+\]$/, '').split(/(?<=[.!?])\s+/).filter((x) => x.trim()).length;
  if (sentences > 3) return `${sentences} sentences (max 3)`;
  return null;
}

export function parseDraft(text) {
  const t = String(text ?? '').trim();
  const m = t.match(/\{[\s\S]*\}/);
  if (!m) throw new Error('no JSON in the model reply');
  const o = JSON.parse(m[0]);
  if (typeof o.draft !== 'string' || !o.draft.trim()) throw new Error('draft missing');
  const cited = Array.isArray(o.cited) ? o.cited.filter((x) => typeof x === 'string') : [];
  const unknowns = (Array.isArray(o.unknowns) ? o.unknowns : [])
    .filter((u) => u && typeof u.question === 'string' && u.question.trim())
    .map((u) => ({ topic: TOPICS.includes(u.topic) ? u.topic : 'general', question: u.question.trim().slice(0, 480) }));
  return { draft: o.draft.trim().replace(/\s+/g, ' '), cited, unknowns };
}

// PostgREST RPC with the service key (no client library: the launchd checkout has no node_modules).
function rpcClient(url, key) {
  return async (name, args) => {
    const r = await fetch(`${url}/rest/v1/rpc/${name}`, { method: 'POST', signal: AbortSignal.timeout(60_000),
      headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }, body: JSON.stringify(args ?? {}) });
    const text = await r.text();
    if (!r.ok) { let m = text; try { m = JSON.parse(text).message ?? text; } catch { /* raw */ } return { data: null, error: { message: String(m) } }; }
    return { data: text ? JSON.parse(text) : null, error: null };
  };
}

function runModel(prompt) {
  return new Promise((resolve, reject) => {
    // The comment text is a stranger's words: the model runs with no tools, no MCP servers, no settings or hooks, from an
    // empty directory, one turn. (Measured 2026-12-02: num_turns 1, tools [], model claude-sonnet-5-5 on the subscription.)
    const dir = mkdtempSync(join(tmpdir(), 'lot-inbox-draft-'));
    const child = spawn('claude', ['-p', '--output-format', 'json', '--model', MODEL, '--tools', '', '--strict-mcp-config',
      '--setting-sources', '', '--no-session-persistence', '--system-prompt', 'You draft auction comment replies and return JSON only.'],
      { cwd: dir, env: scrubbedEnv(process.env), stdio: ['pipe', 'pipe', 'pipe'] });
    const done = () => { try { rmSync(dir, { recursive: true, force: true }); } catch { /* temp */ } };
    child.on('close', done);
    let out = ''; let err = '';
    const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('model timed out')); }, TIMEOUT_MS);
    child.stdout.on('data', (d) => { out += d; }); child.stderr.on('data', (d) => { err += d; });
    child.on('error', (e) => { clearTimeout(timer); reject(e); });
    child.on('close', () => {
      clearTimeout(timer);
      try { resolve(readCliResult(out)); } catch (e) { reject(new Error(`claude: ${(err || out).slice(0, 200)}`)); }
    });
    child.stdin.end(prompt);
  });
}

async function main() {
  const args = process.argv.slice(2);
  const limit = args.includes('--limit') ? Number(args[args.indexOf('--limit') + 1]) : 6;
  const dry = args.includes('--dry-run');
  const url = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error('run under dotenvx: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are needed');
  const rpc = rpcClient(url, key);
  const started = Date.now();
  const tally = { due: 0, drafted: 0, refused: 0, failed: 0, stopped: null, errors: [] };

  const { data: due, error } = await rpc('lot_inbox_drafts_due_v1', { p_limit: limit });
  if (error) throw new Error(`lot_inbox_drafts_due_v1: ${error.message}`);
  tally.due = due.items.length;
  for (const item of due.items) {
    try {
      // one retry with the reason when the draft is not postable (lot_inbox_draft_postable would refuse it)
      let res = await runModel(buildPrompt(item));
      if (res.stop) { tally.stopped = res.error; break; }
      if (res.error) throw new Error(res.error);
      let d = parseDraft(res.text);
      let problem = draftProblem(d);
      if (problem) {
        res = await runModel(`${buildPrompt(item)}\n\nYour previous draft was refused: ${problem}. Previous draft: ${JSON.stringify(d.draft)}. Write it again within the rules.`);
        if (res.stop) { tally.stopped = res.error; break; }
        if (res.error) throw new Error(res.error);
        d = parseDraft(res.text);
        problem = draftProblem(d);
      }
      if (problem) { tally.refused += 1; tally.errors.push(`${item.inbox_id}: not postable: ${problem}`); continue; }
      if (dry) { console.log(JSON.stringify({ inbox_id: item.inbox_id, ...d }, null, 1)); continue; }
      const { error: wErr } = await rpc('lot_inbox_draft_record_v1', {
        p_inbox_id: item.inbox_id, p_evidence_hash: item.evidence.hash, p_draft_text: d.draft, p_cited_refs: d.cited,
        p_unknowns: d.unknowns, p_model: res.model ?? MODEL, p_drafted_by: 'scripts/lot-inbox/draft.mjs' });
      if (wErr) { tally.refused += 1; tally.errors.push(`${item.inbox_id}: ${wErr.message.slice(0, 160)}`); continue; }
      tally.drafted += 1;
    } catch (e) {
      tally.failed += 1; tally.errors.push(`${item.inbox_id}: ${String(e.message ?? e).slice(0, 160)}`);
    }
  }
  const reading = { status: tally.failed || tally.refused || tally.stopped ? 'failed' : 'passed', ...tally, dry_run: dry,
    elapsed_ms: Date.now() - started, run_at: new Date().toISOString(), error: tally.stopped ?? (tally.errors[0] ?? null) };
  if (!dry) {
    const { error: gErr } = await rpc('lot_inbox_drafter_gauge_v1', { p_reading: reading });
    if (gErr) console.error(`gauge: ${gErr.message}`);
  }
  console.log(JSON.stringify(reading));
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((e) => { console.error(String(e.message ?? e)); process.exit(1); });
}
