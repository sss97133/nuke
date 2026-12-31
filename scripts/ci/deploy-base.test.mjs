import { test } from 'node:test';
import assert from 'node:assert/strict';
import { selectBase, isAncestorStatus, resolveBase, missingRunNumbers } from './deploy-base.mjs';

const run = (id, sha, conclusion, extra = {}) => ({ id, head_sha: sha, conclusion, status: 'completed', event: 'push', head_branch: 'main',
  created_at: `2026-11-25T10:${String(id).padStart(2, '0')}:00Z`, ...extra });
const applied = (conclusion = 'success') => [{ name: 'Checkout (with previous commit for diff)', status: 'completed', conclusion: 'success', started_at: 't' },
  { name: 'Apply migrations (psql, in filename order)', status: 'completed', conclusion, started_at: 't' }];
const steps = (map) => async (id) => (id in map ? map[id] : []);

test('a run replaced while pending is skipped, so its commit rides the next run (2026-11-25 #3918)', async () => {
  const runs = [run(3, 'c3', 'cancelled'), run(2, 'c2', 'success')];
  const out = await selectBase(runs, steps({ 2: applied() }), { currentRunId: 4 });
  assert.equal(out.sha, 'c2');
  assert.deepEqual(out.skipped.map((s) => s.id), [3]);
});

test('the newest run that reached its apply step is the base, whatever its conclusion', async () => {
  for (const c of ['success', 'failure', 'cancelled']) {
    const out = await selectBase([run(5, 'c5', c), run(2, 'c2', 'success')], steps({ 5: applied(c), 2: applied() }), { currentRunId: 6 });
    assert.equal(out.sha, 'c5', c);
  }
});

test('a run that failed before its apply step applied nothing and is skipped', async () => {
  const early = [{ name: 'Validate secrets', status: 'completed', conclusion: 'failure', started_at: 't' },
    { name: 'Apply migrations (psql, in filename order)', status: 'completed', conclusion: 'skipped', started_at: null }];
  const out = await selectBase([run(5, 'c5', 'failure'), run(2, 'c2', 'success')], steps({ 5: early, 2: applied() }), { currentRunId: 6 });
  assert.equal(out.sha, 'c2');
});

test('the current run, dispatches, other branches and runs that have not started applying are never the base', async () => {
  const runs = [run(10, 'c10', null, { status: 'pending' }), run(9, 'c9', 'success'), run(8, 'c8', 'success', { event: 'workflow_dispatch' }),
    run(7, 'c7', 'success', { head_branch: 'x' }), run(2, 'c2', 'success')];
  const all = { 10: [], 9: applied(), 8: applied(), 7: applied(), 2: applied() };
  assert.equal((await selectBase(runs, steps(all), { currentRunId: 9 })).sha, 'c2');
});

test('a run the API still lists in progress, with its apply step started, is the base (its files are not re-applied)', async () => {
  const lagging = [{ name: 'Apply migrations (psql, in filename order)', status: 'completed', conclusion: 'success', started_at: 't' }];
  const out = await selectBase([run(5, 'c5', null, { status: 'in_progress' }), run(2, 'c2', 'success')],
    steps({ 5: lagging, 2: applied() }), { currentRunId: 6 });
  assert.equal(out.sha, 'c5');
});

test('unreadable steps or no qualifying run give no base (the caller fails the step)', async () => {
  assert.equal((await selectBase([run(2, 'c2', 'success')], async () => null, { currentRunId: 3 })).sha, null);
  assert.equal((await selectBase([run(2, 'c2', 'cancelled')], steps({}), { currentRunId: 3 })).sha, null);
});

test('a re-run of an old commit diffs from the run created before it, not from newer runs', async () => {
  const runs = [run(9, 'c9', 'success'), run(5, 'c5', 'failure', { run_attempt: 2 }), run(3, 'c3', 'success')];
  const out = await selectBase(runs, steps({ 9: applied(), 5: applied('failure'), 3: applied() }),
    { currentRunId: 5, currentCreatedAt: run(5).created_at });
  assert.equal(out.sha, 'c3');
});

test('a run whose first attempt applied and whose re-run is queued still counts as applied (steps of all attempts)', async () => {
  const attempts = [...applied('failure'), { name: 'Apply migrations (psql, in filename order)', status: 'queued', conclusion: null, started_at: null }];
  const out = await selectBase([run(5, 'c5', null, { status: 'queued', run_attempt: 2 }), run(3, 'c3', 'success')],
    steps({ 5: attempts, 3: applied() }), { currentRunId: 6, currentCreatedAt: run(6).created_at });
  assert.equal(out.sha, 'c5');
});

test('a base is usable only when it is an ancestor of the run commit (compare ahead or identical)', () => {
  assert.equal(isAncestorStatus('ahead'), true);
  assert.equal(isAncestorStatus('identical'), true);
  assert.equal(isAncestorStatus('behind'), false);   // base is a descendant: a re-run would apply nothing and stay green
  assert.equal(isAncestorStatus('diverged'), false);
});

test('a base run that failed while applying is still the base and is reported as not successful', async () => {
  const out = await selectBase([run(5, 'c5', 'failure'), run(2, 'c2', 'success')], steps({ 5: applied('failure'), 2: applied() }), { currentRunId: 6 });
  assert.equal(out.sha, 'c5');
  assert.equal(out.applied, 'failure');
});

// resolveBase over a fake GitHub API: runs (newest first), steps by run id, compare status by base sha.
const H = 'f'.repeat(40);
// Runs are numbered down from the current one (#1000) unless a run states its run_number.
const fakeApi = ({ runs = [], stepMap = {}, compare = {}, pages = null }) => async (path) => {
  if (/\/actions\/runs\/\d+$/.test(path)) return { created_at: '2026-11-25T11:00:00Z', run_number: 1000 };
  const jm = path.match(/\/actions\/runs\/(\d+)\/jobs/);
  if (jm) return { jobs: [{ steps: stepMap[jm[1]] || [] }] };
  const pm = path.match(/[?&]page=(\d+)/);
  if (path.includes('/workflows/')) {
    const p = Number(pm[1]) - 1;
    const list = pages ? (pages[p] || []) : runs;
    return { workflow_runs: list.map((r, i) => ({ run_number: 999 - p * 100 - i, ...r })) };
  }
  const cm = path.match(/\/compare\/([0-9a-z]+)\.\.\./);
  if (cm) return { status: compare[cm[1]] || 'ahead' };
  throw new Error(`unexpected ${path}`);
};
const ENV = { GITHUB_REPOSITORY: 'o/r', GITHUB_RUN_ID: '99', GITHUB_SHA: H };

test('main path: a base that is not an ancestor fails, naming the compare status', async () => {
  const r = await resolveBase(fakeApi({ runs: [run(5, 'c5', 'success')], stepMap: { 5: applied() }, compare: { c5: 'behind' } }), ENV);
  assert.match(r.error, /not an ancestor.*behind/);
});

test('main path: no run applied in any page fails and names the DEPLOY_BASE_SHA escape', async () => {
  const full = Array.from({ length: 100 }, (_, i) => run(i + 1, `x${i}`, 'cancelled'));
  const r = await resolveBase(fakeApi({ pages: [full, full, full, full] }), ENV);
  assert.match(r.error, /newest 300 runs.*DEPLOY_BASE_SHA/);
});

test('main path: the base is found on a later page', async () => {
  const p1 = Array.from({ length: 100 }, (_, i) => run(50, `x${i}`, 'cancelled', { id: 1000 + i }));
  const r = await resolveBase(fakeApi({ pages: [p1, [run(3, 'c3', 'success')]], stepMap: { 3: applied() } }), ENV);
  assert.equal(r.sha, 'c3');
});

test('main path: DEPLOY_BASE_SHA is used only when no run qualifies, and only as an ancestor', async () => {
  const esc = 'a'.repeat(40);
  const none = fakeApi({ runs: [run(3, 'c3', 'cancelled')] });
  const used = await resolveBase(none, { ...ENV, DEPLOY_BASE_SHA: esc });
  assert.equal(used.sha, esc);
  assert.match(used.warnings.join(), /DEPLOY_BASE_SHA/);
  const behind = await resolveBase(fakeApi({ runs: [run(3, 'c3', 'cancelled')], compare: { [esc]: 'behind' } }), { ...ENV, DEPLOY_BASE_SHA: esc });
  assert.match(behind.error, /DEPLOY_BASE_SHA .* not an ancestor/);
  const short = await resolveBase(none, { ...ENV, DEPLOY_BASE_SHA: 'abc' });
  assert.match(short.error, /full commit sha/);
  const ignored = await resolveBase(fakeApi({ runs: [run(5, 'c5', 'success')], stepMap: { 5: applied() } }), { ...ENV, DEPLOY_BASE_SHA: esc });
  assert.equal(ignored.sha, 'c5');
  assert.match(ignored.warnings.join(), /set but unused/);
});

test('main path: an unreadable API or missing environment fails', async () => {
  const broken = async () => { throw new Error('HTTP 403'); };
  assert.match((await resolveBase(broken, ENV)).error, /403/);
  assert.match((await resolveBase(broken, { GITHUB_REPOSITORY: 'o/r' })).error, /missing/);
});

test('a run created in the same second is earlier only by its smaller id', async () => {
  const same = '2026-11-25T10:30:00Z';
  const runs = [run(8, 'c8', 'success', { created_at: same }), run(6, 'c6', 'success', { created_at: same })];
  const out = await selectBase(runs, steps({ 8: applied(), 6: applied() }), { currentRunId: 7, currentCreatedAt: same });
  assert.equal(out.sha, 'c6');
});

test('main path: an unreadable run fails even with DEPLOY_BASE_SHA set (a stale escape is never used on a 5xx)', async () => {
  const esc = 'a'.repeat(40);
  const base = fakeApi({ runs: [run(5, 'c5', 'success')], stepMap: { 5: applied() } });
  const flaky = async (path) => { if (/\/runs\/5\/jobs/.test(path)) throw new Error('HTTP 502'); return base(path); };
  const r = await resolveBase(flaky, { ...ENV, DEPLOY_BASE_SHA: esc });
  assert.match(r.error, /steps of run 5 unreadable/);
  assert.equal(r.sha, undefined);
});

test('a run list with runs missing before the base is read again, and never yields an old base (run 51268835593)', async () => {
  const old = run(2, 'old', 'success', { run_number: 900 });
  const near = run(5, 'near', 'success', { run_number: 999 });
  const stepMap = { 2: applied(), 5: applied() };
  const stale = fakeApi({ runs: [old], stepMap });
  const waits = [];
  const wait = async (ms) => { waits.push(ms); };
  const bad = await resolveBase(stale, ENV, { wait });
  assert.match(bad.error, /missing 99 run\(s\) before #1000 \(#999, #998.*nothing is applied/);
  assert.equal(bad.sha, undefined);
  assert.equal(waits.length, 2);
  const good = fakeApi({ runs: [near, old], stepMap });
  let reads = 0;
  const heals = async (path) => (path.includes('/workflows/') && ++reads === 1 ? stale(path) : (path.includes('/workflows/') ? good(path) : stale(path)));
  const r = await resolveBase(heals, ENV, { wait });
  assert.equal(r.sha, 'near');
  assert.match(r.notes.join('\n'), /read 1 of 3/);
});

test('an empty run list is a gap, not a first deploy', async () => {
  const r = await resolveBase(fakeApi({ runs: [] }), { ...ENV, DEPLOY_BASE_SHA: 'a'.repeat(40) }, { wait: async () => {} });
  assert.match(r.error, /missing 999 run/);
});

test('missingRunNumbers names each hole down to the base', () => {
  assert.deepEqual(missingRunNumbers(new Set([10, 9, 7, 5]), 11, 5), [8, 6]);
  assert.deepEqual(missingRunNumbers(new Set([10, 9]), 11, 9), []);
  assert.deepEqual(missingRunNumbers(new Set([10, 9]), 11), []);
});
