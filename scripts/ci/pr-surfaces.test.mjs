import { test } from 'node:test';
import assert from 'node:assert/strict';
import { classifyAgent, stackKeys, surfaceRows, overlapsFor, contention, commentBody, main, MARKER } from './pr-surfaces.mjs';

const c = (oid, { authors = ['skylar williams'], message = 'x' } = {}) => ({ oid, authors, message });
const pr = (number, files, { head = `fix/b${number}`, base = 'main', commits = [c(`o${number}`)] } = {}) => ({
  number, head, base, isDraft: false, updatedAt: `2026-12-0${(number % 9) + 1}T00:00:00Z`,
  files: files.map((path) => ({ path, changeType: 'MODIFIED' })), commits,
});

test('classifyAgent: author, trailer and branch prefix; null when nothing names one', () => {
  assert.equal(classifyAgent(pr(1, [], { commits: [c('a', { authors: ['Grok Bot'] })] })), 'grok');
  assert.equal(classifyAgent(pr(1, [], { commits: [c('a', { authors: ['Cursor Agent'] })] })), 'cursor');
  assert.equal(classifyAgent(pr(1, [], { head: 'codex/ios-x' })), 'codex');
  assert.equal(classifyAgent(pr(1, [], { commits: [c('a', { message: 'feat: x\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' })] })), 'claude');
  assert.equal(classifyAgent(pr(1, [])), null);
});

test('stackKeys: stacked base, shared non-main base and shared commits are one lineage', () => {
  const prs = [
    pr(3448, ['a'], { head: 'garage-model/spec' }),
    pr(3450, ['a'], { base: 'garage-model/spec' }),
    pr(3451, ['a'], { base: 'garage-model/spec' }),
    pr(3982, ['b'], { commits: [c('a62')] }),
    pr(3985, ['b'], { commits: [c('a62'), c('2a3')] }),
    pr(3713, ['b']),
  ];
  const k = stackKeys(prs);
  assert.equal(k.get(3450), 3448);
  assert.equal(k.get(3451), 3448);
  assert.equal(k.get(3985), 3982);
  assert.equal(k.get(3713), 3713);
});

test('overlapsFor: flags another lineage, skips the own stack', () => {
  const prs = [
    pr(3982, ['org.sql'], { commits: [c('a62')] }),
    pr(3985, ['org.sql'], { commits: [c('a62'), c('2a3')] }),
    pr(3713, ['ExploreFeed.swift', 'other.swift']),
    pr(4196, ['ExploreFeed.swift'], { commits: [c('x', { authors: ['Cursor Agent'] })] }),
  ];
  assert.deepEqual(overlapsFor(3985, prs), []);
  const o = overlapsFor(3713, prs);
  assert.equal(o.length, 1);
  assert.equal(o[0].surface, 'ExploreFeed.swift');
  assert.deepEqual(o[0].others.map((x) => [x.pr, x.agent]), [[4196, 'cursor']]);
  assert.deepEqual(contention(prs).map((x) => x.surface), ['ExploreFeed.swift']);
});

test('surfaceRows: one row per file and PR, in the shape agent_work_surfaces_sync takes', () => {
  const rows = surfaceRows([pr(10, ['a', 'a', 'b'], { head: 'codex/x' })]);
  assert.equal(rows.length, 2);
  assert.deepEqual(Object.keys(rows[0]).sort(),
    ['agent', 'base_branch', 'branch', 'is_draft', 'pr_number', 'pr_updated_at', 'stack_key', 'surface']);
  assert.equal(rows[0].agent, 'codex');
});

test('commentBody: starts with the marker either way', () => {
  assert.ok(commentBody(1, []).startsWith(MARKER));
  const body = commentBody(1, [{ surface: 'f', others: [{ pr: 2, agent: null }] }]);
  assert.ok(body.startsWith(MARKER) && body.includes('#2 (unknown)'));
});

test('list <path>: names a single holder, says so when nobody holds a file, and always shows the read time', async () => {
  const page = { hasNextPage: false, endCursor: null };
  const gql = async () => ({ repository: { pullRequests: { pageInfo: page, nodes: [{
    number: 7, headRefName: 'codex/x', baseRefName: 'main', isDraft: false, updatedAt: '2026-12-24T00:00:00Z',
    files: { pageInfo: page, nodes: [{ path: 'a.sql', changeType: 'MODIFIED' }] },
    commits: { nodes: [{ commit: { oid: 'o7', message: 'x', authors: { nodes: [{ name: 'someone' }] } } }] },
  }] } } });
  const run = async (paths) => {
    const out = [];
    assert.equal(await main('list', {}, { log: (l) => out.push(l), error: (l) => out.push(l) }, paths, gql), 0);
    return out;
  };
  const named = await run(['a.sql', 'b.sql']);
  assert.equal(named[0], 'a.sql\t#7(codex, codex/x)');
  assert.equal(named[1], 'b.sql\tno open PR changes this file');
  assert.match(named[2], /^read from GitHub \d{4}-.*Z, 1 open PRs$/);
  const all = await run([]);
  assert.equal(all.length, 1);
  assert.match(all[0], /^0 files held by more than one lineage; read from GitHub /);
});
