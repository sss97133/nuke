// Exercise the real polling loop with an in-memory clock, no network and no writable TMPDIR.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(new URL('./merge-when-green.sh', import.meta.url));
const sha = 'a'.repeat(40);
const run = (id, name, status = 'completed', conclusion = 'success') =>
  ({ id, name, status, conclusion, head_sha: sha, app: { slug: 'github-actions' } });
const ok = run(1, 'build');
const pending = run(2, 'db', 'in_progress', null);
const snapshot = (...checks) => JSON.stringify({ total_count: checks.length, check_runs: checks });
const green = snapshot(ok, run(2, 'db'));

function poll(data = green, scenario = '', extra = {}) {
  const { status, stdout, stderr, error } = spawnSync('/bin/bash', ['-c', `
    tick=0
    date() { echo "$tick"; }
    sleep() { tick=$((tick+$1)); if [ "$tick" -gt 300 ]; then tick=20000; fi; }
    gh() {
      case "$1 $2" in
        "pr view")
          if [ "$5" = labels ]; then
            if [ "$SCENARIO" = labels ]; then return 1; fi
            if [ "$SCENARIO" = hold ] || { [ "$SCENARIO" = unheld ] && [ "$tick" -lt 210 ]; }; then echo labels:ci,hold; else echo labels:threshold; fi
            return
          fi
          if [ "$SCENARIO" = changed ] && [ "$tick" -gt 60 ]; then echo b; else echo "$SHA"; fi ;;
        "pr merge") echo "MERGE $tick $*" ;;
        "api "*check-runs*)
          if [ "$tick" = 120 ] && [ "$SCENARIO" = network ]; then echo "$DATA"; return 1; fi
          if [ "$tick" = 120 ] && [ "$SCENARIO" = pending ]; then echo "$PENDING"; return; fi
          if [ "$tick" -ge 120 ] && [ "$SCENARIO" = rerun ]; then echo "$RERUN"; return; fi
          echo "$DATA" ;;
        "api "*files)
          if [ "$SCENARIO" = files ]; then return 1; fi
          if [ "$SCENARIO" = frontend ]; then echo '[{"status":"modified","filename":"app.ts"}]'; return; fi
          echo '[{"status":"added","filename":"supabase/migrations/101_new.sql"}]' ;;
        *) return 1 ;;
      esac
    }
    jq() {
      if [ "$SCENARIO" = parser ]; then echo 'green 1 1'; return 1; fi
      command jq "$@"
    }
    git() {
      case "$1" in
        fetch) [ "$SCENARIO" != fetch ] ;;
        ls-tree)
          if [ "$SCENARIO" = tree ]; then return 1; fi
          if [ "$SCENARIO" = conflict ]; then echo supabase/migrations/101_taken.sql; fi
          echo supabase/migrations/100_prior.sql ;;
        *) return 1 ;;
      esac
    }
    . "$1" 71
  `, 'test', script], {
    encoding: 'utf8', timeout: 10000,
    env: { PATH: process.env.PATH, TMPDIR: '/dev/null', SHA: sha, SCENARIO: scenario, DATA: data, MERGE_TRAIN_HALT: '/nonexistent/HALT', ...extra,
      PENDING: snapshot(ok, pending), RERUN: snapshot(ok, run(3, 'db')) },
  });
  assert.ifError(error);
  return { status, stdout, stderr };
}

test('no Actions, pending, partial or unreadable checks cannot settle green', () => {
  for (const data of [snapshot(), snapshot({ ...ok, app: { slug: 'vercel' } }), snapshot(ok, pending), snapshot(ok, ok),
    snapshot({ ...ok, head_sha: 'other' }), green.replace('"total_count":2', '"total_count":3'), '', '{']) {
    const result = poll(data);
    assert.equal(result.status, 2, JSON.stringify(result));
    assert.doesNotMatch(result.stdout, /MERGE/);
  }
});

test('unreadable results and migration checks cannot approve a merge', () => {
  for (const scenario of ['parser', 'files', 'fetch', 'tree', 'changed', 'conflict']) {
    const result = poll(green, scenario);
    assert.equal(result.status, scenario === 'conflict' ? 1 : 2, JSON.stringify(result));
    assert.doesNotMatch(result.stdout, /MERGE/);
  }
});

test('a later cancellation wins even on another page', () => {
  const page = check => JSON.stringify({ total_count: 2, check_runs: [check] });
  const result = poll(page(ok) + '\n' + page(run(2, 'build', 'completed', 'cancelled')));
  assert.equal(result.status, 1, JSON.stringify(result));
  assert.match(result.stdout, /build cancelled/);
  assert.doesNotMatch(result.stdout, /MERGE/);
});

test('only two uninterrupted minutes on the same successful checks merge the pinned head', () => {
  for (const [scenario, tick] of [['', 150], ['frontend', 150], ['network', 270], ['pending', 270], ['rerun', 240]]) {
    const result = poll(green, scenario);
    assert.equal(result.status, 0, JSON.stringify(result));
    assert.equal(result.stdout.trim().split('\n').at(-1), `MERGE ${tick} pr merge 71 --squash --match-head-commit ${sha}`);
  }
});

test('a paused train, the hold label or unreadable labels keep a green PR out', () => {
  for (const [scenario, extra] of [['', { MERGE_TRAIN_HALT: script }], ['hold', {}], ['labels', {}], ['hold', { MERGE_THROUGH_HALT: '1' }]]) {
    const result = poll(green, scenario, extra);
    assert.equal(result.status, 2, JSON.stringify(result));
    assert.doesNotMatch(result.stdout, /MERGE \d/);
    if (scenario !== 'labels') assert.equal(result.stdout.match(/green, waiting/g).length, 1, result.stdout);
  }
});

test('it merges once the hold comes off, and the fix for a red deploy can pass the pause', () => {
  assert.match(poll(green, 'unheld').stdout, /MERGE 210 pr merge 71/);
  assert.match(poll(green, '', { MERGE_TRAIN_HALT: script, MERGE_THROUGH_HALT: '1' }).stdout, /MERGE 150 pr merge 71/);
});
