#!/usr/bin/env node
// Merge train: merges open PRs whose checks are all green, oldest first, one at a time, and stops on a red deploy.
//
// Why (owner, 2026-12-02): "we need to ship those prs and merge them faster than what our md files state".
// 76 PRs sat open on 12-02, 57 of them green, 55 opened on 11-25. Agents opened them and ran out of context before
// merging. main has no required checks, so `gh pr merge --auto` merges at once, before CI (#4225, 05:15:01Z).
// This job is the merger of last resort: it runs on Skylar's laptop (launchd ag.nuke.merge-train) with his `gh` login,
// because a merge made with Actions' GITHUB_TOKEN does not fire the push workflows that deploy.
//
// A PR is merged when all of these hold:
//   - ready (not draft), no `hold` label, title not "do not merge" / "NOT APPLIED" / concept(...)
//   - idle: no commit other than a merge-from-main for IDLE_HOURS (a live session still owns a fresher PR)
//   - every check finished with success, skipped or neutral; none pending; none failed
//   - checks ran recently: when the PR is behind main and its newest check finished more than STALE_HOURS ago, the
//     train runs `gh pr update-branch` (CI runs again) and merges it on a later tick
//   - no SQL object it defines (function, policy, view, trigger) was redefined on main after the PR's first commit: the
//     PR's older body would replace the newer live one. Labelled `train:stale-object` for an agent to rebase.
//   - no CREATE INDEX on a table without CONCURRENTLY pre-built: labelled `train:index` (120 s deploy timeout, auction
//     closes); an agent pre-builds it CONCURRENTLY and removes the label.
// After a merge touching supabase/, the train waits for that commit's Supabase Deploy run and the Logged-out live
// check it starts; a red one writes HALT and stops the train. Remove ~/nuke-logs/merge-train/HALT once the cause is fixed.
//
// Usage: node scripts/ci/merge-train.mjs [--dry-run] [--max N] [--update-stale] [--only 3875,3877]
// Log: ~/nuke-logs/merge-train/train.log (one JSON line per decision).

import { execFileSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, writeFileSync, readFileSync, unlinkSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const args = process.argv.slice(2);
const flag = (n) => args.includes(n);
const opt = (n, d) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : d; };
const DRY = flag('--dry-run');
const MAX = Number(opt('--max', 8));
// Deploy PRs merged before one wait: each run applies every file merged since the last applied run
// (deploy-base.mjs), so waiting once per batch costs one deploy instead of four (2026-12-02: 34 deploy PRs at
// 10-15 min each was a 7 h serial queue). A failure halts the train naming the whole batch.
const BATCH = Number(process.env.TRAIN_BATCH ?? 4);
const ONLY = opt('--only', '') ? new Set(opt('--only', '').split(',').map(Number)) : null;
// CI finishes in ~10 min (iOS ~45); 6 h left green PRs from dead sessions sitting a working day (2026-12-02).
const IDLE_HOURS = Number(process.env.TRAIN_IDLE_HOURS ?? 0);
const STALE_HOURS = Number(process.env.TRAIN_STALE_HOURS ?? 24);
const REPO_DIR = process.env.TRAIN_REPO_DIR ?? join(homedir(), '.worktrees', 'merge-train-runner');
const LOG_DIR = process.env.TRAIN_LOG_DIR ?? join(homedir(), 'nuke-logs', 'merge-train');
const HALT = join(LOG_DIR, 'HALT');
const LOCK = join(LOG_DIR, 'LOCK');
mkdirSync(LOG_DIR, { recursive: true });

// No call may hang a tick: 2026-12-02 16:43Z a gh call stalled on a dropped connection for 48 min, holding LOCK.
const sh = (cmd, a, o = {}) => execFileSync(cmd, a, { encoding: 'utf8', maxBuffer: 64 << 20, cwd: REPO_DIR, timeout: 120e3, killSignal: 'SIGKILL', ...o }).trim();
// The Mac's network drops now and then (2026-12-02 14:59Z: a TLS/connect error ended a tick mid-wait). Retry a
// transport or 5xx failure twice, 10 s then 30 s apart; any other gh error is real and is thrown at once.
const TRANSIENT = /ETIMEDOUT|error connecting to api\.github\.com|TLS handshake timeout|unexpected EOF|connection reset|i\/o timeout|HTTP 5\d\d|Get "https:\/\/api\.github\.com/i;
const gh = (...a) => {
  for (let attempt = 1; ; attempt++) {
    try { return sh('gh', a); } catch (e) {
      const msg = `${e.message || ''}\n${e.stderr || ''}`;
      if (attempt >= 3 || !TRANSIENT.test(msg)) throw e;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, attempt === 1 ? 10e3 : 30e3);
    }
  }
};
const git = (...a) => sh('git', a);
const log = (rec) => {
  const line = JSON.stringify({ at: new Date().toISOString(), ...rec });
  appendFileSync(join(LOG_DIR, 'train.log'), line + '\n');
  console.log(line);
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const hoursAgo = (iso) => (Date.now() - Date.parse(iso)) / 36e5;

const OWNER = process.env.TRAIN_OWNER ?? 'sss97133';
const OK = new Set(['SUCCESS', 'SKIPPED', 'NEUTRAL']);
const BAD = new Set(['FAILURE', 'ERROR', 'TIMED_OUT', 'CANCELLED', 'ACTION_REQUIRED', 'STARTUP_FAILURE', 'STALE']);
const HOLD_TITLE = /do not merge|not applied|^concept\(/i;
// Pushing a branch to this repository takes write access; opening a pull request from a fork takes a GitHub account. A
// stranger's workflows wait for approval, so an outside app's green status could be the only check there is. An answer that
// does not say where the branch lives counts as a fork.
export const isFork = (p) => p.isCrossRepository !== false;
// A commit that only brings main in (git's default message, or an agent's hand-written one after resolving a conflict:
// "merge origin/main; keep both ...") is upkeep, not new work: it never restarts the idle clock. 2026-12-02: a fixer
// agent's merge-from-main pushes at 06:00Z restarted the 6 h clock on 21 of 55 open PRs, so none could land until noon.
const MERGE_FROM_MAIN = /^merge\b.*\b(origin\/)?main\b/i;
// LOCK is "<ms> <pid>". A tick killed from outside (launchd, a sleeping Mac, SIGKILL) never reaches its finally, and the
// old 5 h age rule then froze the train: 2026-12-03 01:07Z a tick died holding LOCK and every tick until 01:40Z skipped.
// The lock holds while its process is alive (a tick can wait on deploy runs, so up to LOCK_LIVE_MIN) and is released at
// once when that process is gone; a lock without a pid (the old format) holds for LOCK_NOPID_MIN.
const LOCK_LIVE_MIN = 180, LOCK_NOPID_MIN = 45;
const alive = (pid) => { try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; } };
export function lockHeld(text, now = Date.now(), isAlive = alive) {
  const [msText, pidText] = String(text ?? '').trim().split(/\s+/);
  const ms = Number(msText), pid = pidText ? Number(pidText) : null;
  if (!Number.isFinite(ms)) return { held: false, pid, reason: 'unreadable' };
  const min = (now - ms) / 6e4, max = pid ? LOCK_LIVE_MIN : LOCK_NOPID_MIN;
  if (min >= max) return { held: false, pid, reason: `older than ${max} min` };
  if (pid && !isAlive(pid)) return { held: false, pid, reason: 'process gone' };
  return { held: true, pid };
}
export const isMergeFromMain = (headline) => MERGE_FROM_MAIN.test(headline ?? '');

// SQL objects a migration defines: a later file that defines the same one replaces it.
export function definedObjects(sql) {
  const out = new Set();
  const s = sql.replace(/--[^\n]*/g, '').toLowerCase();
  const name = (x) => x.replace(/"/g, '').replace(/^public\./, '');
  for (const m of s.matchAll(/create\s+(?:or\s+replace\s+)?function\s+([a-z0-9_."]+)/g)) out.add('function ' + name(m[1]));
  for (const m of s.matchAll(/create\s+(?:or\s+replace\s+)?(?:materialized\s+)?view\s+(?:if\s+not\s+exists\s+)?([a-z0-9_."]+)/g)) out.add('view ' + name(m[1]));
  for (const m of s.matchAll(/create\s+policy\s+("[^"]+"|[a-z0-9_]+)\s+on\s+([a-z0-9_."]+)/g)) out.add(`policy ${name(m[1])} on ${name(m[2])}`);
  for (const m of s.matchAll(/create\s+(?:or\s+replace\s+)?(?:constraint\s+)?trigger\s+([a-z0-9_"]+)[^;]*?\son\s+([a-z0-9_."]+)/g)) out.add(`trigger ${name(m[1])} on ${name(m[2])}`);
  return out;
}
export function plainIndexes(sql) {
  const s = sql.replace(/--[^\n]*/g, '').toLowerCase();
  return [...s.matchAll(/create\s+(?:unique\s+)?index\s+(?!concurrently)(?:if\s+not\s+exists\s+)?([a-z0-9_"]+)\s+on\s+(?:only\s+)?([a-z0-9_."]+)/g)]
    .map((m) => `${m[1]} on ${m[2]}`);
}

const INDEX_ROWS = Number(process.env.TRAIN_INDEX_ROWS ?? 2000000);
// Planner row estimate from the live database (read-only, scripts/data/q.sh); NaN when unknown, which holds the PR.
function tableRows(t) {
  const [schema, table] = t.includes('.') ? t.split('.') : ['public', t];
  if (!/^[a-z0-9_]+$/.test(schema) || !/^[a-z0-9_]+$/.test(table)) return NaN;
  try {
    const out = JSON.parse(sh('bash', [join(REPO_DIR, 'scripts/data/q.sh'),
      `select c.reltuples::bigint as n from pg_class c join pg_namespace s on s.oid = c.relnamespace where s.nspname = '${schema}' and c.relname = '${table}'`]));
    return out.length ? Math.max(Number(out[0].n), 0) : 0; // not there yet: the PR creates it elsewhere
  } catch { return NaN; }
}

// A migration's DO-block guards (anchors such as "vehicle_labor_appraisal is not at 20261125073000; rebase", or a
// dependency "needs X first") run in a READ ONLY transaction against live before the merge, through q.sh. P0001 is the
// guard refusing; 25006 (a write in a read-only transaction) and errors from objects the same file creates earlier are
// not refusals. 2026-12-02: #3875 and #3877 merged and their deploys refused on exactly these guards.
// Only blocks before the file's first DDL or DML statement are pre-apply guards; a $check$/$after$ block after the DDL
// verifies the migration's own result and always refuses before it has run (fix-red, 2026-12-02: 7 false refusals).
const DDL = /\b(create|alter|drop|grant|revoke|insert|update|delete|comment\s+on|truncate)\b/i;
export function doBlocks(sql) {
  const s = sql.replace(/--[^\n]*/g, '');
  const out = [];
  let rest = '';
  let last = 0;
  for (const m of s.matchAll(/\bdo\s+(\$[a-z0-9_]*\$)[\s\S]*?\1\s*;/gi)) {
    rest += s.slice(last, m.index);
    last = m.index + m[0].length;
    if (DDL.test(rest)) break;
    out.push(m[0]);
    // A block that writes (dynamic EXECUTE or DDL inside) is the change itself: blocks after it check its result
    // and must refuse before it lands (2026-12-02: #3996 `$check$`, #4016 `$chk$` refused as if their guards had).
    if (/\bexecute\b/i.test(m[0]) || DDL.test(m[0].replace(/'(?:[^']|'')*'/g, "''"))) break;
  }
  return out;
}
// Only the PR's first migration runs against live as it stands: a later file's guard expects the earlier files
// applied (2026-12-02: #4012's 110500 refused because its own 105000 was not live yet).
function guardRefusals(migs) {
  const out = [];
  const first = [...migs].sort((a, b) => a.path.localeCompare(b.path)).slice(0, 1);
  for (const m of first) for (const block of doBlocks(m.sql)) {
    let res = '';
    try {
      res = sh('bash', [join(REPO_DIR, 'scripts/data/q.sh'),
        `begin transaction read only; set local statement_timeout = '15s'; ${block} rollback;`]);
    } catch (e) { res = String(e.stdout || e.message); }
    const msg = (res.match(/ERROR:\s+P0001:\s+([^\n\\]+)/) || [])[1];
    if (msg) out.push(`${m.path.split('/').pop()}: ${msg}`);
  }
  return out;
}

function prFiles(n) {
  return JSON.parse(gh('pr', 'view', String(n), '--json', 'files')).files.map((f) => f.path);
}
function addedMigrations(n, headSha) {
  try { git('cat-file', '-e', `${headSha}^{commit}`); } catch { git('fetch', '-q', 'origin', `refs/pull/${n}/head`); }
  return prFiles(n).filter((p) => /^supabase\/migrations\/.*\.sql$/.test(p))
    .map((p) => { try { return { path: p, sql: git('show', `${headSha}:${p}`) }; } catch { return null; } })
    .filter(Boolean);
}
function mainMigrationsSince(iso, excludePaths) {
  const out = git('log', 'origin/main', `--since=${iso}`, '--diff-filter=AM', '--name-only', '--format=', '--', 'supabase/migrations/*.sql');
  return [...new Set(out.split('\n').filter(Boolean))].filter((p) => !excludePaths.has(p));
}

// The 45 min budget starts when the run starts: a run queued behind PR CI on shared runners is not failing
// (2026-12-02: #3875's deploy sat queued 45 min behind ~40 re-run PRs and the train halted on it). Queued waits up to 4 h.
async function waitForDeploy(sha) {
  const hardStop = Date.now() + 4 * 36e5;
  let deadline = null;
  while (Date.now() < hardStop && (deadline === null || Date.now() < deadline)) {
    const runs = JSON.parse(gh('run', 'list', '--workflow', 'supabase-deploy.yml', '--branch', 'main', '--event', 'push',
      '--limit', '20', '--json', 'databaseId,headSha,status,conclusion,updatedAt'));
    const r = runs.find((x) => x.headSha === sha);
    if (r && deadline === null && r.status === 'in_progress') deadline = Date.now() + 45 * 60e3;
    if (r && r.status === 'completed') return r.conclusion === 'success' ? { ok: true, run: r.databaseId, at: r.updatedAt }
      : r.conclusion === 'cancelled' ? { ok: true, run: r.databaseId, at: r.updatedAt, note: 'replaced; its files ride the next run (deploy-base.mjs)' }
      : { ok: false, run: r.databaseId, conclusion: r.conclusion };
    await sleep(30e3);
  }
  return { ok: false, conclusion: deadline === null ? 'still queued after 4 h' : 'running over 45 min' };
}

// A grant or policy change can deploy green and still break the public site (2026-10-19, #2293): wait for the
// Logged-out live check that the deploy's completion starts, and treat its failure like a red deploy.
// The workflow keeps one pending run and cancels it when a newer one arrives, so the run that answers is often not the
// one that was started: any event counts. 2026-12-13: the retry the train dispatched (49059839888) was cancelled by the
// next deploy's run (49060266070), which passed 6 min later; only workflow_dispatch was accepted and the train halted.
export function pickLoggedOut(runs, afterIso) {
  const live = runs.filter((x) => x.createdAt >= afterIso && !['cancelled', 'skipped'].includes(x.conclusion))
    .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
  return live.find((x) => x.status === 'completed') ?? live[0] ?? null;
}

// 25 min without a run, or with one in progress; a run waiting for a shared runner is not failing, up to 2 h.
async function waitForLoggedOut(afterIso) {
  const hardStop = Date.now() + 2 * 36e5;
  let deadline = Date.now() + 25 * 60e3;
  while (Date.now() < Math.min(deadline, hardStop)) {
    const r = pickLoggedOut(JSON.parse(gh('run', 'list', '--workflow', 'logged-out-live.yml', '--branch', 'main', '--limit', '40',
      '--json', 'databaseId,status,conclusion,createdAt')), afterIso);
    if (r && r.status === 'completed') return { ok: r.conclusion === 'success', run: r.databaseId, conclusion: r.conclusion };
    if (r && r.status !== 'in_progress') deadline = Date.now() + 25 * 60e3;
    await sleep(30e3);
  }
  return { ok: false, conclusion: Date.now() >= hardStop ? 'still queued after 2 h' : 'timeout 25 min' };
}

function label(n, name, comment) {
  if (DRY) return;
  try { gh('label', 'create', name, '--force', '--color', 'bfd4f2'); } catch {}
  const cur = JSON.parse(gh('pr', 'view', String(n), '--json', 'labels')).labels.map((l) => l.name);
  if (cur.includes(name)) return;
  gh('pr', 'edit', String(n), '--add-label', name);
  if (comment) gh('pr', 'comment', String(n), '--body', comment);
}

async function main() {
  if (existsSync(HALT)) { log({ halted: readFileSync(HALT, 'utf8').trim() }); return; }
  if (existsSync(LOCK)) {
    const held = lockHeld(readFileSync(LOCK, 'utf8'));
    if (held.held) { log({ skip: 'another tick holds the lock', pid: held.pid }); return; }
    log({ stale_lock: held.reason, pid: held.pid });
  }
  writeFileSync(LOCK, `${Date.now()} ${process.pid}`);
  try {
    if (!existsSync(REPO_DIR)) sh('git', ['-C', join(homedir(), 'nuke'), 'worktree', 'add', '--detach', REPO_DIR, 'origin/main'], { cwd: homedir() });
    git('fetch', '-q', 'origin', 'main');
    // The list query stays small (commits and checks across 200 PRs exceed GitHub's node limit); details per PR.
    const prs = JSON.parse(gh('pr', 'list', '--state', 'open', '--base', 'main', '--limit', '200', '--json', 'number,isDraft'))
      .filter((p) => !p.isDraft && (!ONLY || ONLY.has(p.number)))
      .sort((a, b) => a.number - b.number);
    let merged = 0;
    const batch = [];
    // Wait for every deploy run of the batch (a replaced run is fine: its files ride the last one), then the
    // Logged-out live check the last run starts. Returns false after writing HALT.
    const flush = async () => {
      if (!batch.length) return true;
      const prsIn = batch.map((b) => '#' + b.n).join(' ');
      let d = { ok: true }; let last = null;
      for (const b of batch) {
        const r = await waitForDeploy(b.sha);
        log({ pr: b.n, deploy: r });
        if (!r.ok) { d = { ...r, pr: b.n, sha: b.sha }; break; }
        if (!r.note) last = r;
      }
      if (d.ok && last) {
        // The check starts when the deploy run completes; allow for clock skew between the two runs' stamps.
        const after = new Date(Date.parse(last.at) - 90e3).toISOString();
        let l = await waitForLoggedOut(after);
        // One slow request answers 504 now and then (2026-12-02 09:28Z; the next run passed): run it once more first.
        if (!l.ok) { const again = new Date().toISOString(); gh('workflow', 'run', 'logged-out-live.yml'); await sleep(10e3); l = await waitForLoggedOut(again); }
        log({ batch: prsIn, logged_out: l });
        if (!l.ok) d = { ...l, pr: batch.at(-1).n, sha: batch.at(-1).sha, conclusion: 'logged-out live check ' + l.conclusion + ' twice' };
      }
      batch.length = 0;
      if (d.ok) return true;
      writeFileSync(HALT, `#${d.pr} ${d.sha} Supabase Deploy ${d.conclusion} (run ${d.run ?? '?'}) in batch ${prsIn} at ${new Date().toISOString()}\n`);
      log({ halt: `deploy red after #${d.pr} (batch ${prsIn})` });
      return false;
    };
    for (const { number: n } of prs) {
      if (merged >= MAX) break;
      const view = () => JSON.parse(gh('pr', 'view', String(n), '--json',
        'number,title,isDraft,isCrossRepository,labels,headRefOid,mergeable,commits,statusCheckRollup,createdAt,author'));
      // GitHub recomputes mergeability lazily after main moves: UNKNOWN until asked again.
      let p = view();
      for (let i = 0; i < 6 && p.mergeable === 'UNKNOWN'; i++) { await sleep(5e3); p = view(); }
      const skip = (why, extra = {}) => log({ pr: n, skip: why, ...extra });
      if (isFork(p)) { skip('from a fork'); continue; }
      if (p.isDraft) { skip('draft'); continue; }
      if (HOLD_TITLE.test(p.title)) { skip('title says hold'); continue; }
      const labels = p.labels.map((l) => l.name);
      const held = labels.find((l) => l === 'hold' || l.startsWith('train:'));
      if (held) { skip('label ' + held); continue; }
      if (p.mergeable !== 'MERGEABLE') { skip('conflicts with main: ' + p.mergeable); continue; }
      const own = p.commits.filter((c) => !isMergeFromMain(c.messageHeadline));
      const lastOwn = own.at(-1)?.committedDate ?? p.createdAt;
      if (hoursAgo(lastOwn) < IDLE_HOURS) { skip(`active: last commit ${hoursAgo(lastOwn).toFixed(1)} h ago`); continue; }
      // One entry per workflow/job, the newest run: a run cancelled because a newer one replaced it is not red
      // (2026-12-02: #4151 and #4062 carried a CANCELLED and a SUCCESS `comment`).
      const latest = new Map();
      for (const c of p.statusCheckRollup) {
        const key = `${c.workflowName || ''}/${c.name || c.context}`;
        const at = c.startedAt || c.completedAt || '';
        if (!latest.has(key) || at > latest.get(key).at) latest.set(key, { c, at });
      }
      const checks = [...latest.values()].map(({ c }) => ({ name: c.name || c.context, state: (c.conclusion || c.state || 'PENDING').toUpperCase(), done: c.completedAt }));
      if (!checks.length) { skip('no checks ran'); continue; }
      const bad = checks.filter((c) => BAD.has(c.state));
      if (bad.length) { skip('red', { checks: bad.map((c) => c.name) }); continue; }
      const pending = checks.filter((c) => !OK.has(c.state));
      if (pending.length) { skip('pending', { checks: pending.map((c) => c.name) }); continue; }

      const migs = addedMigrations(n, p.headRefOid);
      // A version checked unique when CI ran can be taken by a PR merged since (#4501/#4504, 2026-12-04): check at merge.
      const onMain = git('ls-tree', '--name-only', 'origin/main', 'supabase/migrations/').split('\n').filter(Boolean);
      const ver = (q) => q.split('/').pop().split('_')[0];
      const taken = migs.map((m) => m.path).filter((q) => onMain.some((o) => o !== q && ver(o) === ver(q)));
      if (taken.length) {
        label(n, 'train:migration-version', `Merge train: main already has a migration with this version: ${taken.map((q) => '`' + q + '`').join(', ')}. Rename to a free version, push, and remove the \`train:migration-version\` label.`);
        skip('migration version on main', { taken }); continue;
      }
      // An index on a table the same PR creates is built empty; only an existing table's index can hit the timeout.
      const created = new Set(migs.flatMap((m) => [...m.sql.toLowerCase().matchAll(/create\s+table\s+(?:if\s+not\s+exists\s+)?([a-z0-9_."]+)/g)]
        .map((x) => x[1].replace(/"/g, '').replace(/^public\./, ''))));
      // A small table builds in well under the 120 s deploy timeout: hold only tables over INDEX_ROWS (or unknown).
      const idx = migs.flatMap((m) => plainIndexes(m.sql)).filter((i) => !created.has(i.split(' on ')[1].replace(/^public\./, '')))
        .filter((i) => !(tableRows(i.split(' on ')[1]) < INDEX_ROWS));
      if (idx.length) {
        label(n, 'train:index', `Merge train: this PR builds ${idx.join(', ')} inside the deploy (120 s timeout). Pre-build it CONCURRENTLY, then remove the \`train:index\` label.`);
        skip('plain index', { idx }); continue;
      }
      // Only the owner's own PRs run their SQL against production, even read-only (the repo is public).
      if (migs.length && p.author?.login === OWNER) {
        const refused = guardRefusals(migs);
        // No label: a refusal is often a prerequisite PR not yet merged (#3985 needs #3982), which clears by itself.
        if (refused.length) { skip('guard refuses on live', { refused }); continue; }
      } else if (migs.length) { skip('migration from a non-owner author'); continue; }
      // `stale-checked`: an agent rebuilt the PR's bodies on main's current definitions and compared them
      // (#3994, 2026-12-02). Merging main into the branch alone never updates the PR's own migration files.
      if (migs.length && !labels.includes('stale-checked')) {
        const mine = new Set(migs.map((m) => m.path));
        const since = own[0]?.committedDate ?? p.createdAt;
        const theirs = new Map();
        for (const path of mainMigrationsSince(since, mine)) {
          let sql = ''; try { sql = git('show', `origin/main:${path}`); } catch { continue; }
          for (const o of definedObjects(sql)) theirs.set(o, path);
        }
        const clash = migs.flatMap((m) => [...definedObjects(m.sql)]).filter((o) => theirs.has(o));
        if (clash.length) {
          const list = [...new Set(clash)].map((o) => `- \`${o}\` (newer: \`${theirs.get(o)}\`)`).join('\n');
          label(n, 'train:stale-object', `Merge train: main redefined objects this PR also defines after it was written. Merging would put the older body back live:\n${list}\nRebuild the change on the current definitions, push, and remove the \`train:stale-object\` label.`);
          skip('stale object', { clash }); continue;
        }
      }
      const behind = Number(gh('api', `repos/{owner}/{repo}/compare/${p.headRefOid}...main`, '--jq', '.ahead_by'));
      const newest = checks.map((c) => c.done).filter(Boolean).sort().at(-1);
      if (behind > 0 && newest && hoursAgo(newest) > STALE_HOURS) {
        if (!DRY) gh('pr', 'update-branch', String(n));
        log({ pr: n, updated: `behind ${behind}, checks ${hoursAgo(newest).toFixed(0)} h old: CI re-runs, merge on a later tick` });
        continue;
      }
      if (DRY) { log({ pr: n, would_merge: p.title, migrations: migs.map((m) => m.path) }); merged++; continue; }
      gh('pr', 'merge', String(n), '--squash', '--match-head-commit', p.headRefOid);
      const sha = JSON.parse(gh('pr', 'view', String(n), '--json', 'mergeCommit')).mergeCommit?.oid;
      merged++;
      // Later PRs in this tick check stale objects against main as it now stands, this merge included.
      git('fetch', '-q', 'origin', 'main');
      // The paths that start supabase-deploy.yml; any other supabase/ file (sql tests, docs) starts no run to wait for.
      // Read them from the squash commit, the diff the push filter sees: the PR's file list can still carry a file
      // main already took from another PR (2026-12-09: #4577 listed #4582's migration, merged iOS only, and the
      // train halted after 4 h waiting for a deploy run that never starts).
      const touchesSupabase = !!sha && git('diff-tree', '--no-commit-id', '--name-only', '-r', sha)
        .split('\n').some((f) => /^supabase\/(migrations|functions)\//.test(f));
      log({ pr: n, merged: sha, title: p.title, migrations: migs.map((m) => m.path), touchesSupabase });
      if (touchesSupabase && sha) {
        batch.push({ n, sha });
        if (batch.length >= BATCH && !(await flush())) return;
      }
    }
    if (!(await flush())) return;
    log({ tick: 'done', merged });
  } finally {
    if (existsSync(LOCK)) unlinkSync(LOCK);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) main().catch((e) => { log({ error: String(e.message || e).slice(0, 500) }); process.exit(1); });
