// Contract for scripts/ci/brief-learning.mjs, the parser behind .github/workflows/brief-learnings.yml.
//   node --test scripts/ci/brief-learning.test.mjs   (run by scripts/ci/verify.sh)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { field, entry, appendEntry } from './brief-learning.mjs';

const template = `## What changed
Index on seen_at.

Serves the brief: <!-- one sentence: how this job serves docs/PRODUCT_BRIEF.md -->
Learned for the brief: <!-- one sentence that belongs back in the brief, or "none" -->
`;

test('the empty template yields nothing for either line', () => {
  assert.equal(field(template, 'Serves the brief'), '');
  assert.equal(field(template, 'Learned for the brief'), '');
});

test('a filled plain line is read', () => {
  const b = template.replace('Learned for the brief: <!--', 'Learned for the brief: A missing card is usually a board filter, not missing data. <!--');
  assert.equal(field(b, 'Learned for the brief'), 'A missing card is usually a board filter, not missing data.');
});

test('bold, bullets, CRLF and odd case are read', () => {
  assert.equal(field('- **Learned for the brief:** Board reads need the seen_at index.\r\n', 'Learned for the brief'), 'Board reads need the seen_at index.');
  assert.equal(field('**Serves the brief**: feed done means every ask shows.', 'Serves the brief'), 'feed done means every ask shows.');
  assert.equal(field('learned FOR the brief: lower case works', 'Learned for the brief'), 'lower case works');
});

test('a bare label takes the next non-empty line, but not another label', () => {
  assert.equal(field('Learned for the brief:\n\nFB asks come only from Muse.\n', 'Learned for the brief'), 'FB asks come only from Muse.');
  assert.equal(field('Learned for the brief:\nServes the brief: x\n', 'Learned for the brief'), '');
});

test('nested or unclosed comments leave no comment marker behind', () => {
  assert.equal(field('Learned for the brief: keep <!<!-- x -->-- y --> this', 'Learned for the brief'), 'keep this');
  assert.equal(field('Learned for the brief: kept <!-- never closed', 'Learned for the brief'), 'kept');
  assert.doesNotMatch(field('Learned for the brief: a <!<!--- -->-- b', 'Learned for the brief'), /<!--/);
});

test('placeholders count as missing', () => {
  for (const v of ['none', 'N/A', 'n/a.', '-', 'TODO', '<sentence>', '...']) assert.equal(field(`Learned for the brief: ${v}`, 'Learned for the brief'), '', v);
});

test('a missing body or label is empty, and long text is capped', () => {
  assert.equal(field(undefined, 'Learned for the brief'), '');
  assert.equal(field('Serves the brief: x', 'Learned for the brief'), '');
  assert.equal(field(`Learned for the brief: ${'a'.repeat(900)}`, 'Learned for the brief').length, 400);
});

test('entries are dated by merge day and keyed by PR number; a repeat is skipped', () => {
  const line = entry({ learned: 'x', number: '4200', mergedAt: '2026-12-01T17:00:00Z' });
  assert.equal(line, '- 2026-12-01 #4200: x');
  const doc = '# Learnings\n\n## Log\n';
  const once = appendEntry(doc, line, '4200');
  assert.equal(once, '# Learnings\n\n## Log\n- 2026-12-01 #4200: x\n');
  assert.equal(appendEntry(once, line, '4200'), null);
  assert.equal(appendEntry(once, entry({ learned: 'y', number: '42', mergedAt: '2026-12-02' }), '42'), `${once}- 2026-12-02 #42: y\n`);
  assert.match(appendEntry('# no log yet', line, '4200'), /## Log\n\n- 2026-12-01 #4200: x\n$/);
});
