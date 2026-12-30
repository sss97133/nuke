// Contract for scripts/ci/function-drift-check.mjs, offline: no database, no network.
//   node --test scripts/ci/function-drift-check.test.mjs   (run by scripts/ci/verify.sh)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { md5, fromDigests, formatMarkdown, compare, countArgs, exitCode, formatReport, latestDefinitions, parseMigration, judge, parseAccepted, formatAccepted } from './function-drift-check.mjs';

const M1 = `
-- CREATE OR REPLACE FUNCTION public.commented_out(a int) RETURNS int AS $$ select 1 $$;
create or replace function public.f(a int, b text default 'x,y') returns int language sql as $$ select 1 $$;
CREATE OR REPLACE FUNCTION public.g(numeric(10,2)) RETURNS int LANGUAGE sql AS $fn$ select 2 $fn$;
create function h() returns int language sql as $$ select 3 $$;
`;
const M2 = `
CREATE OR REPLACE FUNCTION public.f(a int, b text DEFAULT 'x,y')
 RETURNS int LANGUAGE sql AS $function$
  select   42
$function$;
drop function if exists public.h();
`;
const defs = latestDefinitions([{ file: 'a.sql', sql: M1 }, { file: 'b.sql', sql: M2 }]);

test('argument counting respects nested parens and quoted commas', () => {
  assert.equal(countArgs(''), 0);
  assert.equal(countArgs("a int, b text default 'x,y'"), 2);
  assert.equal(countArgs('numeric(10,2)'), 1);
});

test('comments never define a function; drops remove one; the latest file wins', () => {
  assert.deepEqual([...defs.keys()].sort(), ['f/2', 'g/1']);
  assert.equal(defs.get('f/2').file, 'b.sql');
  assert.equal(parseMigration(M1).filter((e) => e.name === 'commented_out').length, 0);
});

test('whitespace differences are not drift; a changed body, an extra live function and a missing one are reported', () => {
  const live = [
    { name: 'f', nargs: 2, body: ' select 42 ' },
    { name: 'g', nargs: 1, body: 'select 999' },
    { name: 'hot_patched', nargs: 1, body: 'select 7' },
  ];
  const r = compare(defs, live);
  assert.deepEqual(r.drifted.map((d) => d.name), ['g']);
  assert.deepEqual(r.unmigrated.map((d) => d.name), ['hot_patched']);
  assert.deepEqual(r.dropped, []);
  assert.equal(exitCode(r, false), 1);
  assert.equal(exitCode(compare(defs, [live[0], { name: 'g', nargs: 1, body: 'select 2' }, live[2]]), false), 0);
  assert.equal(exitCode(compare(defs, [live[0], { name: 'g', nargs: 1, body: 'select 2' }, live[2]]), true), 1);
  assert.equal(compare(defs, [live[0]]).dropped.map((d) => d.name).join(), 'g');
});

test('the report names functions and digests, never a body', () => {
  const r = compare(defs, [{ name: 'f', nargs: 2, body: 'select SECRET_BODY_TEXT' }]);
  const text = formatReport(r);
  assert.match(text, /f\/2\s+b\.sql\s+live=[0-9a-f]{12} migration=[0-9a-f]{12}/);
  assert.doesNotMatch(text, /SECRET_BODY_TEXT/);
});

test('offline CLI: --live-json against a migrations dir exits 1 on drift, 0 when clean, 2 without a live source', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'drift-'));
  writeFileSync(path.join(dir, '20260101000000_a.sql'), M1);
  const cli = path.join(path.dirname(fileURLToPath(import.meta.url)), 'function-drift-check.mjs');
  const run = (live, extra = []) => {
    const file = path.join(dir, 'live.json'); writeFileSync(file, JSON.stringify(live));
    return spawnSync('node', [cli, '--migrations', dir, '--live-json', file, ...extra], { encoding: 'utf8' });
  };
  assert.equal(run([{ name: 'f', nargs: 2, body: 'select 1' }, { name: 'g', nargs: 1, body: 'select 2' }, { name: 'h', nargs: 0, body: 'select 3' }]).status, 0);
  assert.equal(run([{ name: 'f', nargs: 2, body: 'select 5' }]).status, 1);
  const noSource = spawnSync('node', [cli, '--migrations', dir], { encoding: 'utf8', env: { PATH: process.env.PATH } });
  assert.equal(noSource.status, 2);
});

test('digests-only live rows: md5 of the raw migration body matches, a changed one drifts, names only in the markdown', () => {
  const live = fromDigests([
    { name: 'f', args: 'a integer, b text', md5: md5('\n  select   42\n') },
    { name: 'g', args: 'numeric', md5: md5('select 999') },
    { name: 'hot_patched', args: '', md5: md5('select 7') },
  ]);
  assert.equal(live[0].nargs, 2);
  const r = compare(defs, live);
  assert.deepEqual(r.drifted.map((d) => d.name), ['g']);
  assert.deepEqual(r.unmigrated.map((d) => d.name), ['hot_patched']);
  const md = formatMarkdown(r, { date: '2026-11-07', liveCount: 3, migrationCount: defs.size });
  assert.match(md, /Drifted[^\n]*: 1\n\n- `g\/1`/);
  assert.match(md, /Live with no migration: 1/);
  assert.doesNotMatch(md, /select 999/);
});

test('CLI --live-digests --markdown writes the report', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'drift-'));
  writeFileSync(path.join(dir, '20260101000000_a.sql'), M1);
  const f = path.join(dir, 'd.json'), out = path.join(dir, 'out.md');
  writeFileSync(f, JSON.stringify([{ name: 'f', args: 'a integer, b text', md5: md5(' select 1 ') }]));
  const cli = path.join(path.dirname(fileURLToPath(import.meta.url)), 'function-drift-check.mjs');
  const r = spawnSync('node', [cli, '--migrations', dir, '--live-digests', f, '--markdown', out], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  assert.match(readFileSync(out, 'utf8'), /Migration defines it, live lacks it: 2/);
});

// New drift only: judge() and the accepted list.
const row = (name, body, extra = {}) => ({ name, nargs: 0, args: '', md5: md5(body), ...extra });
const mk = (name, body) => `CREATE OR REPLACE FUNCTION public.${name}() RETURNS int LANGUAGE sql AS $$${body}$$;`;
const FILES = [{ file: '1.sql', sql: mk('a', 'one') + '\n' + mk('b', 'one') }];
const PATCH = { file: '2.sql', sql: "do $x$ begin execute replace(pg_get_functiondef('public.a()'::regprocedure), 'one', 'two'); end $x$;" };
const h = (s) => md5(s).slice(0, 12);
const listed = (live, repo = 'one') => new Map([['a()', { live: h(live), repo: h(repo) }]]);
const run = (rows, { files = FILES, accepted = new Map(), added = [] } = {}) => judge({ rows, files, accepted, added: new Set(added) });

test('listed drift passes; the same function with another digest fails and stays failing', () => {
  assert.equal(run([row('a', 'old')], { accepted: listed('old') }).fail.length, 0);
  const r = run([row('a', 'hand edit')], { accepted: listed('old') });
  assert.deepEqual(r.fail.map((f) => f.key), ['a()']);
  assert.equal(run([row('a', 'hand edit')], { accepted: r.next }).fail.length, 1);
});

test('unlisted drift and a function no migration creates both fail; a match passes', () => {
  assert.equal(run([row('a', 'one'), row('b', 'one')]).fail.length, 0);
  assert.equal(run([row('a', 'changed'), row('z', 'x')]).fail.length, 2);
});

test('a newly deployed patch migration explains the change once; the next hand edit fails', () => {
  const files = [...FILES, PATCH];
  const r = run([row('a', 'two')], { files, added: ['2.sql'] });
  assert.equal(r.fail.length, 0);
  assert.equal(r.patched.length, 1);
  assert.equal(run([row('a', 'two')], { files, accepted: r.next }).fail.length, 0);
  assert.equal(run([row('a', 'three')], { files, accepted: r.next }).fail.length, 1);
  assert.match(run([row('a', 'one')], { files, accepted: r.next }).fail[0].why, /older migration body/);
  assert.equal(run([row('b', 'two')], { files, added: ['2.sql'] }).fail.length, 1); // the patch names a, not b
});

test('a migration that redefines a listed function must be what is live', () => {
  const files = [...FILES, { file: '3.sql', sql: mk('a', 'new') }];
  assert.equal(run([row('a', 'new')], { files, accepted: listed('old'), added: ['3.sql'] }).fail.length, 0);
  assert.equal(run([row('a', 'old')], { files, accepted: listed('old'), added: ['3.sql'] }).fail.length, 1);
});

test('a renamed function keeps its body and its place on the list; a hand edit of it still fails', () => {
  const RENAME = { file: '4.sql', sql: '-- ALTER FUNCTION public.b() RENAME TO never;\nALTER FUNCTION public.a() RENAME TO a_count;\n' + mk('a', 'reads the board') };
  const files = [...FILES, RENAME], live = (body) => [row('a', 'reads the board'), row('a_count', body), row('b', 'one')];
  assert.deepEqual(run(live('one'), { files, added: ['4.sql'] }).fail, []); // 2026-12-30: card_cabinets_count was called unmigrated for nine hours
  assert.deepEqual(run(live('hand edit'), { files, added: ['4.sql'] }).fail.map((f) => f.why), ['live body differs from its latest migration']);
  // The old name was listed with a patched body: the new name is that function.
  const r = run(live('old'), { files, accepted: listed('old'), added: ['4.sql'] });
  assert.deepEqual([r.fail, r.known, [...r.next.keys()]], [[], 1, ['a_count()']]);
  assert.equal(run(live('old'), { files, accepted: r.next }).fail.length, 0);
  assert.equal(run(live('hand edit'), { files, accepted: r.next }).fail.length, 1);
  assert.equal(run([row('a_count', 'one')], { files, added: ['4.sql'] }).fail.length, 0);
});

test('the unescaped BaT pattern fails even when the digest is accepted', () => {
  assert.equal(run([row('a', 'old', { bat_regex: true })], { accepted: listed('old') }).fail.length, 1);
  assert.equal(run([row('a', 'old', { bat_text: true })], { accepted: listed('old') }).fail.length, 0);
});

test('the accepted list round-trips and refuses a bad line; the committed one parses', () => {
  const sha = 'a'.repeat(40);
  const back = parseAccepted(formatAccepted(listed('old'), sha));
  assert.equal(back.commit, sha);
  assert.deepEqual([...back.map], [...listed('old')]);
  assert.throws(() => parseAccepted(`# commit ${sha}\na()\tnope\t-\n`));
  assert.throws(() => parseAccepted('a()\n'));
  assert.ok(parseAccepted(readFileSync(new URL('./function-drift-accepted.tsv', import.meta.url), 'utf8')).map.size > 0);
});

test('an empty live read is an error (2), not a clean result', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'drift-')), f = path.join(dir, 'd.json');
  writeFileSync(f, '[]');
  const cli = path.join(path.dirname(fileURLToPath(import.meta.url)), 'function-drift-check.mjs');
  assert.equal(spawnSync('node', [cli, '--live-digests', f, '--write-accepted', path.join(dir, 'o.tsv')], { encoding: 'utf8' }).status, 2);
});
