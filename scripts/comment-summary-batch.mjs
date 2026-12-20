#!/usr/bin/env node
/**
 * Comment summaries for older lots through the Message Batches API (half price, asynchronous). One-off backfill: no
 * schedule uses it. batch-comment-discovery builds every prompt ("prepare") and checks and writes every answer
 * ("store", via "batch"), so a row is the same as the 10-minute job's row.
 *
 *   dotenvx run -- node scripts/comment-summary-batch.mjs prepare --dir <dir> --ids <owed.json> [--limit N]
 *   dotenvx run -- node scripts/comment-summary-batch.mjs submit  --dir <dir> --max-usd N [--limit N]
 *   dotenvx run -- node scripts/comment-summary-batch.mjs collect --dir <dir>
 *   dotenvx run -- node scripts/comment-summary-batch.mjs store   --dir <dir> [--limit N]
 *
 * <dir> holds prompts.jsonl, batches.jsonl, answers.jsonl and stored.jsonl, outside the repository: prompts carry
 * commenters' words. Each step skips what an earlier run finished. submit counts what earlier batches cost (measured
 * once collected, estimated until then) and stops before --max-usd.
 */
import { readFileSync, appendFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';

const step = process.argv[2];
const arg = (name, fallback) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : fallback;
};
const DIR = arg('dir');
const LIMIT = Number(arg('limit', Infinity));
const MODEL = 'claude-sonnet-5-5';
const PRICE = { input: 1, output: 5 }; // Batch dollars per million tokens, platform.claude.com pricing, 2026-12-20
const FN = 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/batch-comment-discovery';
if (!DIR) throw new Error('--dir is required');

const file = (name) => join(DIR, name);
const rows = (name) => (existsSync(file(name))
  ? readFileSync(file(name), 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line)) : []);
const add = (name, row) => appendFileSync(file(name), `${JSON.stringify(row)}\n`);
const cost = (usage) => (usage.input_tokens * PRICE.input + usage.output_tokens * PRICE.output) / 1e6;

async function post(body) {
  const r = await fetch(FN, {
    method: 'POST',
    headers: { Authorization: `Bearer ${process.env.SUPABASE_SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(150000),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`function ${r.status}: ${JSON.stringify(j).slice(0, 300)}`);
  return j;
}

async function anthropic(path, init = {}) {
  const url = path.startsWith('http') ? path : `https://api.anthropic.com/v1/messages/batches${path}`;
  const r = await fetch(url, {
    ...init,
    headers: { 'x-api-key': process.env.NUKE_ANTHROPIC_API_KEY, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
  });
  if (!r.ok) throw new Error(`Anthropic ${r.status}: ${(await r.text()).slice(0, 300)}`);
  return r;
}

async function pool(items, size, work) {
  const queue = [...items];
  await Promise.all(Array.from({ length: size }, async () => {
    while (queue.length) await work(queue.shift());
  }));
}

async function prepare() {
  const have = new Set([...rows('prompts.jsonl'), ...rows('refused.jsonl')].map((r) => r.vehicle_id));
  const ids = JSON.parse(readFileSync(arg('ids'), 'utf8')).map((r) => r.vehicle_id).filter((id) => !have.has(id)).slice(0, LIMIT);
  const chunks = [];
  for (let i = 0; i < ids.length; i += 25) chunks.push(ids.slice(i, i + 25));
  let ok = 0;
  let refused = 0;
  await pool(chunks, 2, async (vehicleIds) => {
    const j = await post({ step: 'prepare', vehicle_ids: vehicleIds, batch_size: vehicleIds.length });
    for (const sample of j.samples ?? []) { add('prompts.jsonl', sample); ok += 1; }
    for (const e of j.error_details ?? []) { add('refused.jsonl', { vehicle_id: e.slice(0, 36), error: e.slice(38) }); refused += 1; }
  });
  console.log(`prepared ${ok}, refused ${refused}, of ${ids.length}`);
}

async function submit() {
  const cap = Number(arg('max-usd'));
  if (!(cap > 0)) throw new Error('--max-usd is required');
  const answers = rows('answers.jsonl');
  const measured = answers.filter((a) => a.usage);
  const spent = measured.reduce((sum, a) => sum + cost(a.usage), 0);
  const prompts = new Map(rows('prompts.jsonl').map((p) => [p.vehicle_id, p.prompt]));
  // Measured on the answers so far; before any, 3.2 characters a token and 4,000 output tokens, both on the high side.
  const tokensPerChar = measured.length
    ? measured.reduce((sum, a) => sum + a.usage.input_tokens, 0) / measured.reduce((sum, a) => sum + prompts.get(a.vehicle_id).length, 0)
    : 1 / 3.2;
  const outTokens = measured.length ? measured.reduce((sum, a) => sum + a.usage.output_tokens, 0) / measured.length : 4000;
  const estimate = (prompt) => cost({ input_tokens: prompt.length * tokensPerChar, output_tokens: outTokens });
  const answered = new Set(answers.map((a) => a.vehicle_id));
  const sent = new Set(rows('batches.jsonl').flatMap((b) => b.ids));
  let total = spent;
  for (const id of sent) if (!answered.has(id)) total += estimate(prompts.get(id));
  const take = [];
  for (const [vehicleId, prompt] of prompts) {
    if (sent.has(vehicleId)) continue;
    if (take.length >= LIMIT || total + estimate(prompt) > cap) break;
    total += estimate(prompt);
    take.push({ vehicleId, prompt });
  }
  for (let i = 0; i < take.length; i += 500) {
    const part = take.slice(i, i + 500);
    const requests = part.map((p) => ({
      custom_id: p.vehicleId,
      params: { model: MODEL, max_tokens: 12000, output_config: { effort: 'medium' }, messages: [{ role: 'user', content: p.prompt }] },
    }));
    const b = await (await anthropic('', { method: 'POST', body: JSON.stringify({ requests }) })).json();
    add('batches.jsonl', { id: b.id, at: new Date().toISOString(), ids: part.map((p) => p.vehicleId) });
    console.log(`submitted ${b.id}: ${part.length} lots`);
  }
  console.log(`${take.length} lots; projected total $${total.toFixed(2)} of $${cap} (measured so far $${spent.toFixed(2)}, ${Math.round(outTokens)} output tokens a lot)`);
}

async function collect() {
  const got = new Set(rows('answers.jsonl').map((a) => a.vehicle_id));
  let waiting = 0;
  for (const { id, ids } of rows('batches.jsonl')) {
    if (ids.every((v) => got.has(v))) continue;
    const b = await (await anthropic(`/${id}`)).json();
    if (b.processing_status !== 'ended') {
      waiting += 1;
      console.log(`${id}: ${JSON.stringify(b.request_counts)}`);
      continue;
    }
    const lines = (await (await anthropic(b.results_url)).text()).split('\n').filter(Boolean);
    for (const line of lines) {
      const { custom_id: vehicleId, result } = JSON.parse(line);
      if (got.has(vehicleId)) continue;
      const m = result.message;
      add('answers.jsonl', {
        vehicle_id: vehicleId,
        type: result.type,
        stop_reason: m?.stop_reason,
        usage: m?.usage && { input_tokens: m.usage.input_tokens, output_tokens: m.usage.output_tokens },
        text: (m?.content ?? []).filter((c) => c.type === 'text').map((c) => c.text).join(''),
      });
    }
  }
  const all = rows('answers.jsonl');
  const billed = all.filter((a) => a.usage);
  const usd = billed.reduce((sum, a) => sum + cost(a.usage), 0);
  console.log(`answers ${all.length} (${all.filter((a) => a.stop_reason === 'end_turn').length} complete), $${usd.toFixed(2)}, ${((100 * usd) / (billed.length || 1)).toFixed(2)} cents a lot; batches still running: ${waiting}`);
  if (waiting) process.exitCode = 3;
}

async function store() {
  const done = new Set(rows('stored.jsonl').filter((r) => r.ok).map((r) => r.vehicle_id));
  const todo = rows('answers.jsonl')
    .filter((a) => a.type === 'succeeded' && a.stop_reason === 'end_turn' && !done.has(a.vehicle_id)).slice(0, LIMIT);
  let ok = 0;
  await pool(todo, 3, async (a) => {
    const j = await post({ step: 'store', via: 'batch', vehicle_ids: [a.vehicle_id], model: MODEL, text: a.text }).catch((e) => ({ error: e.message }));
    const good = j.discovered === 1;
    if (good) ok += 1;
    add('stored.jsonl', { vehicle_id: a.vehicle_id, ok: good, error: good ? undefined : j.error ?? j.error_details });
  });
  console.log(`stored ${ok}, failed ${todo.length - ok}, of ${todo.length}`);
  if (ok < todo.length) process.exitCode = 1;
}

const steps = { prepare, submit, collect, store };
if (!steps[step]) throw new Error('step: prepare | submit | collect | store');
await steps[step]();
