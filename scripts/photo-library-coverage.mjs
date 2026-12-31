#!/usr/bin/env node
/**
 * Photo library coverage report: the completion metric for photo sorting.
 *
 * Reads capture_library_coverage_v1 (service role) and prints, per capture month:
 * the library census count L (or "unknown" until a census exists), the Nuke-side ledger states, inventory
 * drain states, unowned-but-linked rows, and coverage. "unsorted = 0" alone is not completion. Done means
 * every month has a fresh full census, pending = 0, in_nuke_unsorted = 0 and unowned_linked = 0.
 *
 * Usage:
 *   dotenvx run -- node scripts/photo-library-coverage.mjs [--user <uuid>] [--from 2017-01-01] [--to YYYY-MM-DD] [--json]
 *   node scripts/photo-library-coverage.mjs --analysis --user <uuid> --checkpoint <private-absolute-path>
 *     [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--all | --status] [--small] [--backlog]
 *   node scripts/photo-library-coverage.mjs --legacy-sources --help
 * Analysis mode reads a single page by default via scripts/data/q.sh. --all resumes to the end.
 * --backlog also asks image_stage_gaps about approved frames. Stage counts can overlap.
 * --small cuts pages from 1,000 to 200 (from 200 to 50 with --backlog) at the same cursor.
 * --status only reads the checkpoint. Use one writer per checkpoint and a new file to refresh.
 * Dates in analysis mode refer to UTC arrivals, inclusive start and exclusive end. The inventory
 * is always account-wide. Reconciled means every expected frame was counted, including holds.
 * See the counter definitions below for the scope of each evidence count.
 *
 * Monthly RPC env: SUPABASE_URL (or VITE_SUPABASE_URL), SUPABASE_SERVICE_ROLE_KEY (or SUPABASE_SECRET_KEY). Never printed.
 */
import { pathToFileURL } from 'node:url';
const args = process.argv.slice(2);

async function monthlyCoverage() {
  const arg = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
  const URL_ = (process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL || '').replace(/\/$/, '');
  const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY;
  if (!URL_ || !KEY) { console.error('SUPABASE_URL and a service key are required'); process.exit(2); }
  const body = {
    p_uid: arg('--user', process.env.NUKE_USER_ID || '0b9f107a-d124-49de-9ded-94698f63c1c4'),
    p_tz: arg('--tz', 'America/Los_Angeles'),
    p_from: arg('--from', '2017-01-01'),
    p_to: arg('--to', null),
  };

  const res = await fetch(`${URL_}/rest/v1/rpc/capture_library_coverage_v1`, {
    method: 'POST',
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(300_000),
  });
  if (!res.ok) { console.error(`coverage RPC failed: HTTP ${res.status} ${(await res.text()).slice(0, 300)}`); process.exit(1); }
  const rows = await res.json();
  if (args.includes('--json')) { console.log(JSON.stringify(rows, null, 2)); process.exit(0); }

  const sum = (rs, k) => rs.reduce((a, r) => a + Number(r[k] ?? 0), 0);
  const fmt = (v) => (v === null || v === undefined ? '?' : String(v));
  const census = rows[0]?.library_count_status ?? 'unknown_no_census';
  console.log(`Photo library coverage: capture months in ${body.p_tz}`);
  if (census === 'unknown_no_census') {
    console.log('LIBRARY COUNT UNKNOWN: no census has been reported yet (phone app #3033 + census, or the Mac Photos census script).');
    console.log('The Nuke-side numbers below only cover photos that reached Nuke. They are not a share of the library.');
  } else {
    console.log(`Library census: ${census}, ${rows[0].census_origins} origin(s), oldest ${rows[0].census_oldest_finished_at} (${rows[0].census_age_hours} h old)`);
  }
  const cols = ['month', 'library_count', 'nuke_rows', 'sorted', 'held_for_review', 'in_nuke_unsorted', 'kept_as_evidence',
    'counted_elsewhere', 'pending', 'gave_up', 'unowned_linked_rows', 'coverage_pct'];
  const head = ['month', 'L', 'nuke', 'sorted', 'held', 'unsorted', 'kept_ev', 'elsewhere', 'pending', 'gave_up', 'unowned', 'cov%'];
  console.log(head.map((h) => h.padStart(9)).join(''));
  for (const r of rows) console.log(cols.map((c) => fmt(r[c]).padStart(9)).join(''));

  const byYear = new Map();
  for (const r of rows) { const y = r.month.slice(0, 4); if (!byYear.has(y)) byYear.set(y, []); byYear.get(y).push(r); }
  console.log('\nBy year:');
  for (const [y, rs] of byYear) {
    console.log(`  ${y}: nuke ${sum(rs, 'nuke_rows')}, sorted ${sum(rs, 'sorted')}, held ${sum(rs, 'held_for_review')}, ` +
      `unsorted ${sum(rs, 'in_nuke_unsorted')}, unowned ${sum(rs, 'unowned_linked_rows')}` +
      (rs.every((r) => r.library_count === null) ? ', library ?' : `, library ${sum(rs, 'library_count')}`));
  }
  const thin = rows.filter((r) => r.month !== 'undated' && Number(r.nuke_rows) <= 10).map((r) => `${r.month}(${r.nuke_rows})`);
  console.log(`\nMonths with 10 or fewer photos in Nuke: ${thin.join(' ') || 'none'}`);
  const backlog = sum(rows, 'in_nuke_unsorted') + sum(rows, 'pending') + sum(rows, 'gave_up') + sum(rows, 'unowned_linked_rows');
  console.log(`Backlog (unsorted + pending + gave_up + unowned linked): ${backlog}; held for review: ${sum(rows, 'held_for_review')}`);
  const done = census !== 'unknown_no_census' && !String(census).startsWith('limited') && backlog === 0 &&
    rows.every((r) => Number(r.census_age_hours ?? 1e9) < 24);
  console.log(`Done by the coverage definition: ${done ? 'YES' : 'NO'}`);
}

// Analysis mode is read-only. The existing scoped
// capture ledger supplies each disposition. Usage above.
//
// Each counter below counts distinct frames once per source or disposition. The
// on_vehicle ledger state, a non-retired row and an HTTP(S) URL are required
// for the reading and key counters. A URL alone says nothing about byte access.
// completed is the existing processing flag. receipt means the latest keyed_values
// attempt succeeded. reading means a witnessed current image_deep_byok reading.
// keyed means a witnessed property or descriptor. keyed_from_reading additionally
// requires a typed parent and witnesses for both rows on this frame and vehicle.
// legacy_link_only is a matching JSON parent without a typed path on this frame.
// successful_receipt_without_link calls for investigation of that receipt's parent.
// None of these counters asserts independent agreement, correct filing, or proof.
//
// inventory_local_id_matches counts distinct device local IDs for this user, even
// when multiple rows share a frame. It is not a cross-device or byte identity.
// Arrival cutoff is fixed, each page observes live evidence, and a completed
// checkpoint is never silently moved forward. Keep checkpoints outside the repo.
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, lstatSync, realpathSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { IMAGE_PROPERTIES } from './lib/image-property-projection.mjs';
import { parseArgs } from 'node:util';
import { setTimeout as pause } from 'node:timers/promises';

const sql = readFileSync(new URL('./photo-library-analysis.sql', import.meta.url), 'utf8');
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const time = /^\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(?:\.\d{1,6})?(?:Z|[+-]\d\d(?::?\d\d)?)$/;
const digest = s => createHash('sha256').update(s).digest('hex');
const ensure = (ok, reason) => { if (!ok) throw Error(reason); };
const bump = (m, k) => { m[k] = (m[k] ?? 0) + 1; };
const group = (m, k) => {
  ensure(typeof k === 'string' && k.length > 0 && !Object.hasOwn(Object.prototype,k) && k.length < 200, 'invalid group');
  return m[k] ??= {};
};
const day = s => /^\d{4}-\d\d-\d\d$/.test(s) && Number.isFinite(Date.parse(s))
  && new Date(s).toISOString().slice(0,10) === s;

function query(statement) {
  let result;
  try {
    result = JSON.parse(execFileSync(fileURLToPath(new URL('./data/q.sh', import.meta.url)), [statement],
      { timeout: 65000, encoding: 'utf8', stdio: ['ignore','pipe','pipe'] }));
  } catch { throw Error('library query unavailable, resume from last checkpoint'); }
  if (typeof result?.message === 'string' && /statement timeout/.test(result.message)) {
    throw Error('statement timeout, resume with --small for a smaller page');
  }
  ensure(Array.isArray(result) && result.length === 1, 'library query failed, resume from last checkpoint');
  return result[0];
}

export function header(user, from, to) {
  ensure(uuid.test(user) && (!from || day(from)) && (!to || day(to))
    && (!from || !to || from < to), 'expected owner UUID and optional UTC dates [from,to)');
  // The account inventory is always reported separately, including for a short arrival window.
  return `WITH limits AS (SELECT '${user}'::uuid uid, '${from ? from + 'T00:00:00Z' : '-infinity'}'::timestamptz AS since,
      least(now(),'${to ? to + 'T00:00:00Z' : 'infinity'}'::timestamptz) AS cutoff),
    inventory AS MATERIALIZED (SELECT drain_state,gate_verdict,count(*) AS n FROM library_inventory,limits
      WHERE user_id=uid AND media_type='image' GROUP BY drain_state,gate_verdict)
    SELECT now() AS started_at,cutoff, (SELECT count(*) FROM vehicle_images
       WHERE user_id=uid AND created_at>=since AND created_at<cutoff) AS expected,
      (SELECT count(*) FROM vehicle_images WHERE user_id=uid AND created_at IS NULL) AS undated,
      coalesce((SELECT jsonb_object_agg(drain_state,total) FROM
        (SELECT drain_state,sum(n) AS total FROM inventory GROUP BY 1) i),'{}') AS inventory,
      coalesce((SELECT jsonb_object_agg(gate_verdict,n) FROM inventory
        WHERE drain_state='pending'),'{}') AS pending_by_gate,
      (SELECT max(finished_at) FROM library_inventory_census
       WHERE user_id=uid AND media_type='image') AS last_census
    FROM limits`;
}

// Ask the scheduler which stages remain for these approved frames, including
// jobs outside the current queue. Use the same page, ledger and MVCC snapshot
// as the evidence counters. Only stage lists leave PostgreSQL, never image IDs.
const gapCounts = `(
  SELECT coalesce(jsonb_agg(per_frame.stages),'[]'::jsonb) FROM (
    SELECT g.image_id,jsonb_agg(DISTINCT g.stage ORDER BY g.stage) AS stages
    FROM image_stage_gaps(ARRAY(
      SELECT id FROM measured WHERE state='on_vehicle' AND filed AND url AND NOT retired
    )) g GROUP BY g.image_id
  ) per_frame
) AS outstanding`;

function template(backlog) {
  if (!backlog) return sql;
  const end = 'FROM measured m;';
  ensure(sql.trimEnd().endsWith(end), 'library query changed, review stage scope');
  return sql.trimEnd().slice(0,-end.length) + ', ' + gapCounts + ' ' + end;
}

export function pageQuery(user, from, state) {
  const { salt, cursor:[stamp,id], start:{cutoff} } = state;
  ensure(uuid.test(user) && (!from || day(from)) && /^[a-f0-9]{64}$/.test(salt)
    && uuid.test(id) && time.test(stamp) && time.test(cutoff), 'invalid checkpoint cursor');
  const args = { owner:user, since:from ? from + 'T00:00:00Z' : '-infinity', cursor:stamp, id, salt, cutoff };
  return template(state.backlog).replace(/:(owner|since|cursor|id|salt|cutoff)\b/g, (_,k) => "'" + args[k] + "'");
}

export function measure(state, page, limit = 1000) {
  const { frames, classified_states, ledger_rows, expected, cursor } = page;
  ensure(Array.isArray(frames) && frames.length === expected && expected <= limit
    && classified_states === expected && ledger_rows === expected, 'missing or repeated ledger rows');
  if (expected) {
    ensure(Array.isArray(cursor) && time.test(cursor[0]) && uuid.test(cursor[1])
      && JSON.stringify(cursor) !== JSON.stringify(state.cursor), 'cursor failed to advance');
    state.cursor = cursor;
  }
  let activeOnPage = 0;
  for (const f of frames) {
    ensure(['url','filed','reading','completed','retired','receipt','receipt_link'].every(k => typeof f[k] === 'boolean')
      && ['subjects','keys','derived','legacy'].every(k => Number.isSafeInteger(f[k]) && f[k] >= 0)
      && f.derived + f.legacy <= f.keys && (!(f.derived || f.legacy) || f.reading), 'invalid frame');
    // Keep distinct frames, not a sum of joined observations. URL presence cannot prove byte recovery.
    const active = f.state === 'on_vehicle' && !f.retired && f.url && f.filed;
    if (active) activeOnPage++;
    for (const counts of [state.total, group(state.sources,f.source), group(state.dispositions,f.state)]) {
      bump(counts,'frames');
      for (const k of ['url','filed','completed','retired','receipt']) if (f[k]) bump(counts,k);
      if (active) {
        bump(counts,'approved_linked');
        if (f.reading) bump(counts,'reading');
        if (f.keys) bump(counts,'keyed');
        if (f.derived) bump(counts,'keyed_from_reading');
        if (f.legacy && !f.derived) bump(counts,'legacy_link_only');
        if (f.subjects) bump(counts,'components');
        if (f.subjects > 1) bump(counts,'multiple_positions');
        if (f.receipt && !f.receipt_link) bump(counts,'successful_receipt_without_link');
      }
    }
    if (f.asset !== null) {
      ensure(/^[a-f0-9]{64}$/.test(f.asset), 'invalid inventory key');
      const asset = group(state.assets,f.asset);
      if (asset.drain && asset.drain !== f.drain) asset.drain = 'changed_during_pass';
      asset.drain ??= f.drain;
      bump(asset,'frames');
      if (f.source === 'capture_relay_ios') asset.relay = true;
      if (active && f.derived) asset.keyed = true;
    }
  }
  if (state.backlog) {
    const outstanding = page.outstanding;
    ensure(Array.isArray(outstanding) && outstanding.length <= activeOnPage, 'missing or excessive backlog');
    for (const stages of outstanding) {
      ensure(Array.isArray(stages) && stages.length > 0 && new Set(stages).size === stages.length,
        'invalid stage list');
      for (const stage of stages) {
        ensure(typeof stage === 'string' && /^[a-z][a-z0-9_]{0,62}$/.test(stage)
          && !Object.hasOwn(Object.prototype,stage), 'invalid stage name');
        bump(state.backlog.stages,stage);
      }
    }
    state.backlog.approved_frames += activeOnPage;
    state.backlog.frames_with_work += outstanding.length;
  }
  state.pages++;
  state.exhausted = expected < limit;
}

export function report(state) {
  const { start, total, dispositions, sources, pages, exhausted, sampled_at, from, to } = state;
  const matches = {};
  for (const a of Object.values(state.assets)) {
    const m = group(matches,a.drain);
    bump(m,'assets');
    if (a.frames > 1) bump(m,'multiple_frames');
    if (a.relay) bump(m,'relay');
    if (a.keyed) bump(m,'keyed_from_reading');
  }
  return { start, from, to, pages, sampled_at, exhausted,
    ...(state.backlog ? { backlog:state.backlog } : {}),
    reconciled: exhausted && start.undated === 0 && start.expected === (total.frames ?? 0),
    total, dispositions, sources, inventory_local_id_matches:matches };
}

export async function run(args, read = query) {
  const { values: {user, from, to, checkpoint, all, status, small, backlog} } = parseArgs({args, options: {
    user:{type:'string'}, from:{type:'string'}, to:{type:'string'}, checkpoint:{type:'string'}, all:{type:'boolean'}, status:{type:'boolean'}, small:{type:'boolean'},
    backlog:{type:'boolean'},
  }});
  ensure(!(status && all), 'choose either --status or --all');
  const first = header(user,from,to);
  ensure(checkpoint && isAbsolute(checkpoint), 'provide an absolute --checkpoint in a private directory');
  const folder = lstatSync(dirname(checkpoint));
  ensure(folder.isDirectory() && folder.uid === process.getuid() && !(folder.mode & 0o077), 'owner-only directory required');
  const scope = digest(JSON.stringify([1,template(backlog),user,from,to]));
  let state;
  if (existsSync(checkpoint)) {
    const file = lstatSync(checkpoint);
    ensure(file.isFile() && file.uid === process.getuid() && !(file.mode & 0o077), 'private checkpoint required');
    state = JSON.parse(readFileSync(checkpoint,'utf8'));
    ensure(state.scope === scope && Boolean(state.backlog) === Boolean(backlog), 'use a fresh checkpoint for a different scope or query');
    if (status) return report(state);
  } else {
    ensure(!status, 'no checkpoint yet');
    const start = read(first);
    ensure(time.test(start.cutoff) && Number.isSafeInteger(start.expected) && start.expected >= 0
      && Number.isSafeInteger(start.undated) && start.inventory, 'invalid library baseline');
    state = {scope, start, from, to, ...(backlog ? {backlog:{approved_frames:0,frames_with_work:0,stages:{}}} : {}), total:{}, sources:{}, dispositions:{}, assets:{}, pages:0,
      cursor:[start.cutoff,'ffffffff-ffff-ffff-ffff-ffffffffffff'], salt:randomBytes(32).toString('hex')};
  }
  while (!state.exhausted) {
    const statement = pageQuery(user,from,state);
    const limit = backlog ? (small ? 50 : 200) : (small ? 200 : 1000);
    measure(state,read(statement.replace('LIMIT 1000','LIMIT ' + limit)),limit);
    state.sampled_at = new Date().toISOString();
    const out = report(state);
    const tmp = checkpoint + '.' + randomBytes(8).toString('hex');
    writeFileSync(tmp, JSON.stringify(state), { flag:'wx', mode:0o600, flush:true });
    renameSync(tmp,checkpoint);
    console.error(JSON.stringify({pages:out.pages, expected:out.start.expected, ...out.total, backlog:out.backlog}));
    if (!all || state.exhausted) break;
    await pause(1250);
  }
  const out = report(state);
  if (out.exhausted && !out.reconciled) process.exitCode = 1;
  return out;
}

const legacyHelp = `node scripts/photo-library-coverage.mjs --legacy-sources --user <uuid> --checkpoint <completed --analysis file>
  [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--backlog] [--small] [--manifest <new absolute path>]

Read-only preflight for legacy_link_only. Match the baseline options exactly.
Reads vehicle and property indexes, then only candidate frames. Maximum 50,000
filed frames, 500 vehicles and 2,000 candidate frames. --small uses 20 per page.
A vehicle passes only if every candidate of the existing vehicle-wide writer is
a validated legacy claim in this account and interval. A limit on successes
doesn't constrain which rows that writer can attempt. Counts are live at the
fixed arrival cutoff. Matching counts do not prove identical historical IDs.
The optional private manifest contains evidence IDs and prospective hashes for
passing vehicles only. Protect it like the checkpoint. No held IDs or values.
An ID and witness alone cannot verify current image bytes. The report counts
passing frames without either a source URL or a reading stamp separately.
This is evidence for review only. The reads do not lock rows, audit all
downstream consumers or authorize writes. Revalidate at any future write.`;

class LegacyError extends Error {}
function check(ok, reason) {
  if (!ok) throw new LegacyError(reason);
}

function privateDestination(path) {
  check(isAbsolute(path) && !existsSync(path), 'manifest requires a new absolute path');
  const folder = lstatSync(dirname(path));
  check(folder.isDirectory() && folder.uid === process.getuid() && !(folder.mode & 0o077), 'use a private directory');
  for (let dir = realpathSync(dirname(path)); dir !== dirname(dir); dir = dirname(dir)) {
    check(!existsSync(join(dir,'.git')), 'keep the manifest outside version control');
  }
}

const holds = new Set(['scope','privacy','filing','duplicate_key','witness','source_changed','indirect','review',
  'prior','cited','provenance','hash','payload']);
const hash = /^[a-f0-9]{64}$/;
const id = value => typeof value === 'string' && uuid.test(value);

export async function legacySources(args, read = query) {
  const { values: {user, from, to, checkpoint, backlog, small, manifest} } = parseArgs({args, options:{
    user:{type:'string'}, from:{type:'string'}, to:{type:'string'}, checkpoint:{type:'string'},
    backlog:{type:'boolean'}, small:{type:'boolean'}, manifest:{type:'string'},
  }});
  if (manifest !== undefined) privateDestination(manifest);
  const baseline = await run(['--status','--user',user,'--checkpoint',checkpoint,
    ...(from ? ['--from',from] : []), ...(to ? ['--to',to] : []), ...(backlog ? ['--backlog'] : [])], read);
  const cutoff = baseline.start.cutoff;
  const expected = baseline.total.legacy_link_only ?? 0;
  check(baseline.reconciled && typeof cutoff === 'string' && time.test(cutoff)
    && Number.isSafeInteger(expected) && expected >= 0, 'use a complete reconciled checkpoint');
  const statement = name => readFileSync(new URL(name,import.meta.url),'utf8')
    .replaceAll(':owner', "'" + user + "'").replaceAll(':cutoff', "'" + cutoff + "'")
    .replaceAll(':since', "'" + (from ? from + 'T00:00:00Z' : '-infinity') + "'");
  const discovery = statement('./photo-library-legacy.sql');
  const detail = statement('./photo-library-legacy-claims.sql')
    .replace(':props', "'" + JSON.stringify(IMAGE_PROPERTIES).replaceAll("'","''") + "'");
  const discover = () => {
    const {checked_at,writer,guards,notifies,properties,vehicles,owned,scopes} = read(discovery);
    check(writer === '834c1203211d4733d2e8b084c696235a' && guards === 2 && notifies === false && properties === 3,
      'review changed writer, triggers or registry');
    check(Number.isSafeInteger(owned) && owned >= 0 && owned <= 50000 && Number.isSafeInteger(vehicles)
      && vehicles >= 0 && vehicles <= 500 && Array.isArray(scopes) && scopes.length <= vehicles,
      'discovery bounds exceeded or incomplete');
    check(typeof checked_at === 'string' && time.test(checked_at), 'missing discovery clock');
    return {checked_at,owned,scopes};
  };
  const first = discover();
  const byFrame = new Map(), byVehicle = new Map();
  for (const {vehicle,candidate_rows,fingerprint,images} of first.scopes) {
    check(id(vehicle) && !byVehicle.has(vehicle) && Number.isSafeInteger(candidate_rows)
      && candidate_rows > 0 && candidate_rows <= 501 && (candidate_rows === 501 ? fingerprint === null : hash.test(fingerprint))
      && Array.isArray(images) && images.length > 0, 'invalid vehicle span');
    byVehicle.set(vehicle,[]);
    for (const image of images) {
      check(id(image) && !byFrame.has(image), 'invalid or repeated candidate');
      byFrame.set(image,vehicle);
    }
  }
  check(byFrame.size <= first.owned && byFrame.size <= 2000, 'candidate bounds exceeded');
  const images = [...byFrame.keys()], children = new Set(), frames = new Set();
  const row_holds = {}, scope_holds = {}, passing = [], heldFrames = new Set(), unbound = new Set();
  const size = small ? 20 : 60;
  for (let i=0; i<images.length; i+=size) {
    if (i) await pause(1250);
    const page = images.slice(i,i+size);
    const {sampled,classified,distinct_frames,claims} = read(detail.replace(':frames', "'{" + page.join(',') + "}'"));
    check(sampled === page.length && classified === sampled && distinct_frames === sampled && Array.isArray(claims),
      'frame scope or ledger changed');
    for (const {vehicle,image,child,parent,witness,parent_witness,successor_hash,no_url_or_stamp,hold} of claims) {
      check(page.includes(image) && byFrame.get(image) === vehicle && id(child) && !children.has(child) && id(parent)
        && typeof no_url_or_stamp === 'boolean' && (holds.has(hold) || (hold === null && id(witness) && id(parent_witness)
          && typeof successor_hash === 'string' && hash.test(successor_hash))), 'invalid or repeated legacy evidence');
      children.add(child);
      frames.add(image);
      if (hold) { bump(row_holds,hold); heldFrames.add(image); }
      byVehicle.get(vehicle).push({image,child,parent,witness,parent_witness,successor_hash,no_url_or_stamp,hold});
    }
  }
  const last = discover();
  check(first.owned === last.owned && JSON.stringify(first.scopes) === JSON.stringify(last.scopes),
    'vehicle spans changed while sampling');
  const matches = frames.size === expected && first.owned === (baseline.total.filed ?? 0);
  let cleanFrames = 0, cleanRows = 0;
  for (const {vehicle,candidate_rows,fingerprint} of first.scopes) {
    const claims = byVehicle.get(vehicle);
    // Compare the entire writer span, including rows excluded by *any* benchmark predicate.
    if (!matches) bump(scope_holds,'baseline_changed');
    else if (candidate_rows > 500) bump(scope_holds,'over_limit');
    else if (candidate_rows !== claims.length || digest(claims.map(c=>c.child).sort().join(',')) !== fingerprint)
      bump(scope_holds,'other_candidates');
    else if (claims.some(c=>c.hold)) bump(scope_holds,'claim_hold');
    else {
      passing.push({vehicle,fingerprint,claims});
      cleanFrames += new Set(claims.map(c=>c.image)).size;
      cleanRows += claims.length;
      for (const c of claims) if (c.no_url_or_stamp) unbound.add(c.image);
    }
  }
  const summary = {cutoff,checked_at:last.checked_at,baseline_legacy_frames:expected,baseline_counts_match:matches,
    candidate_frames:images.length,legacy_frames:frames.size,legacy_claims:children.size,row_holds,
    frames_with_row_holds:heldFrames.size,passing_frames_without_url_or_stamp:unbound.size,
    vehicles:first.scopes.length,scope_holds,passing_vehicles:passing.length,passing_frames:cleanFrames,
    passing_claims:cleanRows,held_frames:frames.size-cleanFrames,held_claims:children.size-cleanRows,
    manifest_written:Boolean(manifest && passing.length)};
  if (summary.manifest_written) {
    writeFileSync(manifest, JSON.stringify({version:1,summary,passing}), {flag:'wx',mode:0o600,flush:true});
  }
  return summary;
}

// Owner analysis by arrival time. The existing monthly report below uses capture time.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (args[0] === '--legacy-sources') {
    try {
      if (args.length === 2 && args[1] === '--help') console.log(legacyHelp);
      else {
        const result = await legacySources(args.slice(1));
        console.log(JSON.stringify(result,null,2));
        if (!result.baseline_counts_match) process.exitCode = 1;
      }
    } catch (e) {
      // Parser, filesystem and DB diagnostics can include private arguments.
      console.error(e instanceof LegacyError ? e.message : 'legacy preflight failed, check options and private files or retry with --small');
      process.exitCode = 1;
    }
  } else if (args[0] === '--analysis') {
    try {
      const result = await run(args.slice(1));
      process.stdout.write(JSON.stringify(result, null, 2) + '\n');
    } catch (e) {
      console.error(e.message);
      process.exitCode = 1;
    }
  } else {
    await monthlyCoverage();
  }
}
