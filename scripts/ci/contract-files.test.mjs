import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { ofWorkflow, reads, touched } from './contract-files.mjs';

const repo = {
  'supabase/sql/test_a.sql': String.raw`-- see supabase/sql/test_far.sql
\ir test_base.sql
\set mig ../migrations/20260101000000_one.sql
\ir :mig
\set body ${'`'}sed -n '/^CREATE/,/;$/p' supabase/migrations/20260102000000_two.sql${'`'}
\! python3 scripts/ci/check.py "$PWD/scripts/ci/plan.json"
SELECT a.id, public.sql FROM a;`,
  'supabase/sql/test_base.sql': '\\i supabase/migrations/20260103000000_three.sql',
  'supabase/sql/test_far.sql': 'SELECT 1;',
  'supabase/sql/test_all.sql': "\\copy made FROM PROGRAM 'cat supabase/migrations/*.sql | grep table'",
  'supabase/sql/test_edge.sql': '\\! deno run supabase/functions/f/contract.ts',
  'supabase/functions/f/contract.ts': "import { x } from '../_shared/x.ts';\nimport './local.mjs';",
  'supabase/functions/_shared/x.ts': 'export const x = 1;',
  'supabase/functions/f/local.mjs': '',
  'supabase/migrations/20260101000000_one.sql': 'SELECT 1; -- replaces supabase/migrations/20260102000000_two.sql, tested by supabase/sql/test_far.sql',
  'supabase/migrations/20260102000000_two.sql': 'CREATE TABLE two ();',
  'supabase/migrations/20260103000000_three.sql': 'SELECT 3;',
  'scripts/ci/check.py': 'import helper\nfrom json import load\n',
  'scripts/ci/helper.py': '',
  'scripts/ci/plan.json': '{"reads": "supabase/sql/test_far.sql"}',
};
const files = new Set(Object.keys(repo));
const of = (contract, set = files) => reads(contract, set, (f) => repo[f] ?? '');

test('a contract reads itself, what it names in any way, and what those name', () => {
  assert.deepEqual([...of('test_a.sql').files].sort(), [
    'scripts/ci/check.py', 'scripts/ci/helper.py', 'scripts/ci/plan.json', 'supabase/migrations/20260101000000_one.sql',
    'supabase/migrations/20260102000000_two.sql', 'supabase/migrations/20260103000000_three.sql', 'supabase/sql/test_a.sql', 'supabase/sql/test_base.sql']);
  assert.deepEqual([...of('test_edge.sql').files].sort(), [
    'supabase/functions/_shared/x.ts', 'supabase/functions/f/contract.ts', 'supabase/functions/f/local.mjs', 'supabase/sql/test_edge.sql']);
});

test('it is touched by a change of one of them, and of nothing else', () => {
  const a = of('test_a.sql');
  assert.ok(touched(a, ['docs/x.md', 'supabase/migrations/20260103000000_three.sql']), 'a file two steps away');
  assert.ok(!touched(a, ['supabase/sql/test_far.sql', 'supabase/migrations/20260104000000_four.sql', 'nuke_frontend/src/a.ts']), 'a comment is not a read');
});

test('one that reads a folder by pattern is touched by any file of that folder', () => {
  const all = of('test_all.sql');
  assert.deepEqual([...all.folders], ['supabase/migrations/']);
  assert.ok(touched(all, ['supabase/migrations/20260104000000_four.sql']));
  assert.ok(!touched(all, ['supabase/sql/test_far.sql']));
});

test('a change of the runner, of this list or of the jobs touches every contract', () => {
  for (const f of ['scripts/ci/run-db-contracts.sh', 'scripts/ci/contract-files.mjs', 'scripts/ci/db-contracts-skip.txt', '.github/workflows/frontend-tests.yml']) {
    assert.ok(touched(of('test_far.sql'), [f]), f);
  }
});

test('of the workflow only this job, the head and the contracts named elsewhere count', () => {
  const yml = 'on: push\njobs:\n  one:\n    steps:\n      - run: psql -f supabase/sql/test_far.sql\n\n  db-contracts:\n    steps:\n\n      - run: all\n\n  two:\n    steps:\n      - run: node --test a.mjs\n';
  assert.match(ofWorkflow(yml), /^  db-contracts:\n    steps:\n\n      - run: all$/m);
  assert.equal(ofWorkflow(yml), ofWorkflow(yml.replace('a.mjs', 'a.mjs b.mjs')), 'a step of another job');
  for (const [a, b] of [['run: all', 'run: some'], ['on: push', 'on: pull_request'], ['test_far', 'test_near'], ['      - run: psql -f supabase/sql/test_far.sql\n', '']]) {
    assert.notEqual(ofWorkflow(yml), ofWorkflow(yml.replace(a, b)), a);
  }
});

test('in a repository: a folder with only those files, and only the contracts a change reaches', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'contract-files-'));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null' };
  const git = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false', ...a], { cwd: dir, env, stdio: 'pipe' });
  const put = (f, t) => { mkdirSync(path.dirname(path.join(dir, f)), { recursive: true }); writeFileSync(path.join(dir, f), t); };
  let n = 0;
  const run = (...args) => {
    const to = path.join(dir, '.out', String(n++));
    const out = execFileSync('node', [fileURLToPath(new URL('./contract-files.mjs', import.meta.url)), to, ...args], {
      cwd: dir, env, encoding: 'utf8', input: 'test_a.sql\ntest_all.sql\ntest_far.sql\n' });
    return { to, rows: Object.fromEntries(out.split('\n').filter(Boolean).map((l) => l.split('\t'))) };
  };
  try {
    git('init', '-q', '-b', 'main'); put('.gitignore', '.out\n');
    for (const [f, t] of Object.entries(repo)) put(f, t);
    git('add', '-A'); git('commit', '-qm', 'one');
    const every = run();
    assert.deepEqual(Object.keys(every.rows), ['test_a.sql', 'test_all.sql', 'test_far.sql']);
    assert.ok(existsSync(path.join(every.rows['test_a.sql'], 'supabase/migrations/20260103000000_three.sql')));
    assert.ok(!existsSync(path.join(every.rows['test_a.sql'], 'supabase/sql/test_far.sql')), 'what it does not name is not there');
    assert.deepEqual(readdirSync(path.join(every.rows['test_far.sql'], 'supabase')), ['sql']);
    assert.equal(path.basename(every.rows['test_all.sql']), path.basename(dir), 'the checkout itself');

    assert.deepEqual(Object.keys(run('--changed', 'HEAD').rows).length, 3, 'nothing changed is a broken question: all of them');
    const wf = '.github/workflows/frontend-tests.yml', yml = 'jobs:\n  db-contracts:\n    run: all\n  web:\n    run: a\n';
    put(wf, yml); git('add', '-A'); git('commit', '-qm', 'workflow');
    put('nuke_frontend/src/a.ts', ''); put(wf, yml.replace('run: a\n', 'run: b\n')); git('add', '-A'); git('commit', '-qm', 'two');
    assert.deepEqual(run('--changed', 'HEAD^1').rows, {}, 'a page and the job that tests it change no contract');
    put(wf, yml.replace('run: all', 'run: some')); git('add', '-A'); git('commit', '-qm', 'job');
    assert.equal(Object.keys(run('--changed', 'HEAD^1').rows).length, 3, 'this job changed: all of them');
    rmSync(path.join(dir, 'supabase/migrations/20260103000000_three.sql')); git('add', '-A'); git('commit', '-qm', 'three');
    assert.deepEqual(Object.keys(run('--changed', 'HEAD^1').rows), ['test_a.sql', 'test_all.sql'], 'a file taken away still touches who names it');
    assert.throws(() => run('--changed', 'no-such-commit'), 'a reference git does not know is an error, not an empty change');
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
