// Contract for scripts/ci/merge-train.mjs: which SQL objects a migration defines, and which index builds it holds.
//   node --test scripts/ci/merge-train.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { definedObjects, plainIndexes, isFork, isMergeFromMain, lockHeld, pickLoggedOut } from './merge-train.mjs';

test('functions, views, policies and triggers are named the same way across files', () => {
  const sql = `-- create function public.ignored()
    CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable(v vehicles) RETURNS boolean AS $$ select true $$;
    create view public.v_x with (security_invoker = true) as select 1;
    CREATE POLICY "vehicles anon read" ON public.vehicles FOR SELECT USING (true);
    create trigger trg_x after insert on public.vehicle_images for each row execute function f();`;
  assert.deepEqual([...definedObjects(sql)].sort(), [
    'function vehicle_publicly_readable',
    'policy vehicles anon read on vehicles',
    'trigger trg_x on vehicle_images',
    'view v_x',
  ]);
});

test('a trigger name never pairs with a table from a later statement', () => {
  assert.deepEqual([...definedObjects('create trigger t1 before update; select 1 on x;')], []);
});

test('only non-concurrent index builds are held', () => {
  const sql = `create index if not exists a_idx on public.vehicles (id);
    create index concurrently if not exists b_idx on public.vehicles (vin);
    create unique index c_idx on t (k);`;
  assert.deepEqual(plainIndexes(sql), ['a_idx on public.vehicles', 'c_idx on t']);
});

test('DO blocks are found whole, with any dollar tag', async () => {
  const { doBlocks } = await import('./merge-train.mjs');
  const sql = `BEGIN;\nSET LOCAL lock_timeout = '5s';\n-- create table in a comment\nDO $guard$ BEGIN IF x THEN RAISE EXCEPTION 'a; b'; END IF; END $guard$;\nDO $g2$ BEGIN PERFORM 1; END $g2$;\ncreate table t();\ndo $check$ begin perform 1; end $check$;\nCOMMIT;`;
  assert.deepEqual(doBlocks(sql).map((b) => b.slice(0, 9)), ['DO $guard', 'DO $g2$ B']);
});

test('DO blocks stop after the block that writes; its checks come after the change', async () => {
  const { doBlocks } = await import('./merge-train.mjs');
  const sql = `DO $edit$ DECLARE def text; BEGIN IF x THEN RAISE EXCEPTION 'changed'; END IF; EXECUTE def; END $edit$;\nDO $check$ BEGIN IF NOT y THEN RAISE EXCEPTION 'not as intended'; END IF; END $check$;`;
  assert.deepEqual(doBlocks(sql).map((b) => b.slice(0, 9)), ['DO $edit$']);
  const view = `DO $g$ BEGIN RAISE NOTICE 'create table words in a string'; END $g$;\nDO $v$ BEGIN PERFORM 1; CREATE OR REPLACE VIEW v AS SELECT 1; END $v$;\nDO $chk$ BEGIN PERFORM 1; END $chk$;`;
  assert.deepEqual(doBlocks(view).map((b) => b.slice(0, 6)), ['DO $g$', 'DO $v$']);
});

test('bringing main in never restarts the idle clock; real commits do', () => {
  assert.ok(isMergeFromMain("Merge branch 'main' into fix/x"));
  assert.ok(isMergeFromMain("Merge remote-tracking branch 'origin/main' into feat/y"));
  assert.ok(isMergeFromMain('merge origin/main; keep both AGENTS.md worktree bullets'));
  assert.ok(isMergeFromMain('Merge main into feat/ios-card-foil (resolve NukeCaptureApp)'));
  assert.ok(!isMergeFromMain("Merge remote-tracking branch 'origin/fix/web-reads-vehicle-images-public'"));
  assert.ok(!isMergeFromMain('fix(frontend): type the refused-car upload fallback'));
  assert.ok(!isMergeFromMain('feat: maintain the domain list'));
  assert.ok(!isMergeFromMain(undefined));
});

test('a lock holds only while its tick is alive and young', () => {
  const now = 1_800_000_000_000;
  assert.equal(lockHeld(`${now - 60e3} 123`, now, () => true).held, true);
  assert.equal(lockHeld(`${now - 60e3} 123`, now, () => false).held, false);
  assert.equal(lockHeld(`${now - 50 * 60e3} 123`, now, () => true).held, true);
  assert.equal(lockHeld(`${now - 200 * 60e3} 123`, now, () => true).held, false);
  assert.equal(lockHeld(`${now - 50 * 60e3}`, now, () => false).held, false);
  assert.equal(lockHeld(`${now - 60e3}`, now, () => false).held, true);
  assert.equal(lockHeld('garbage', now).held, false);
});

test('a live check run that replaced the one the train dispatched still answers', () => {
  // 2026-12-13 after #4726: the dispatched run was cancelled by the next deploy's run, which passed.
  const runs = [
    { databaseId: 49060266070, status: 'completed', conclusion: 'success', createdAt: '2026-12-13T03:11:50Z' },
    { databaseId: 49059839888, status: 'completed', conclusion: 'cancelled', createdAt: '2026-12-13T03:06:53Z' },
    { databaseId: 49059655989, status: 'completed', conclusion: 'failure', createdAt: '2026-12-13T03:04:50Z' },
  ];
  assert.equal(pickLoggedOut(runs, '2026-12-13T03:06:52Z').databaseId, 49060266070);
  assert.equal(pickLoggedOut(runs, '2026-12-13T03:04:00Z').conclusion, 'failure');
  assert.equal(pickLoggedOut([{ ...runs[0], status: 'queued', conclusion: '' }], '2026-12-13T03:06:52Z').status, 'queued');
  assert.equal(pickLoggedOut(runs.slice(1, 2), '2026-12-13T03:06:52Z'), null);
  // the check a replaced deploy starts is skipped: it answers nothing, and the one that waits still counts
  const skipped = { ...runs[0], databaseId: 1, status: 'completed', conclusion: 'skipped', createdAt: '2026-12-13T03:06:55Z' };
  assert.equal(pickLoggedOut([skipped], '2026-12-13T03:06:52Z'), null);
  assert.equal(pickLoggedOut([skipped, ...runs], '2026-12-13T03:06:52Z').databaseId, 49060266070);
});

test('a pull request from a fork is never merged by the train', () => {
  assert.equal(isFork({ isCrossRepository: true }), true);
  assert.equal(isFork({}), true, 'an answer that does not say counts as a fork');
  assert.equal(isFork({ isCrossRepository: false }), false);
  // The loop asks GitHub for the field and tests it before anything else about the pull request.
  const src = readFileSync(new URL('./merge-train.mjs', import.meta.url), 'utf8');
  assert.match(src, /'number,title,isDraft,isCrossRepository,/);
  assert.match(src, /const skip = [^\n]*\n\s+if \(isFork\(p\)\) \{ skip\(/);
});
