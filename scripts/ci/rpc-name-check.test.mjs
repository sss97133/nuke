import test from 'node:test';
import assert from 'node:assert/strict';
import { scan } from './rpc-scan.mjs';
import { catalog, judge, parseAccepted, shipped } from './rpc-name-check.mjs';

const ts = (s) => scan(s, 'ts'), swift = (s) => scan(s, 'swift');
const names = (r) => r.calls.map((c) => c.name);
const fn = (name, argnames, ndefaults = 0, extra = {}) => ({ name, argnames, modes: null, nargs: argnames.length, ndefaults, ...extra });

test('literal calls: one line, several lines, generic type, no arguments', () => {
  const r = ts("await db.rpc('one', { p_a: 1, p_b });\nawait db\n  .rpc<Array<{ a: () => void }>>(\n    \"two\",\n    { 'p_c': f(1, 2), },\n  );\ndb.rpc('three')");
  assert.deepEqual(r.calls.map((c) => [c.name, c.line, c.args]), [['one', 1, ['p_a', 'p_b']], ['two', 3, ['p_c']], ['three', 7, []]]);
});

test('arguments that are not all written out are unknown', () => {
  for (const a of ['args', '{ ...rest, p_a: 1 }', '{ [k]: 1 }', '{ p_a: 1 } satisfies T']) assert.equal(ts(`db.rpc('one', ${a})`).calls[0].args, null, a);
  assert.deepEqual(ts("db.rpc('one', { p_a: 1 } as never, { count: 'exact' })").calls[0].args, ['p_a']);
});

test('comments, strings and regular expressions are not code', () => {
  assert.deepEqual(names(ts("// db.rpc('no')\n/* db.rpc('no') */\nconst s = \"db.rpc('no')\";\nconst r = /['\"`]/g; db.rpc('yes')")), ['yes']);
  assert.deepEqual(names(ts("const t = `a ${ok ? db.rpc('inner') : `b`} c`; const h = a / b; db.rpc('after') / 2")), ['inner', 'after']);
  assert.deepEqual(names(swift('/* a /* rpc("no") */ rpc("no") */\nlet s = """\n "quoted" rpc("no")\n"""\nlet t = #"a " rpc("no")"#\nclient.rpc("yes")')), ['yes']);
});

test('constants and ternaries resolve; anything else is listed as built at runtime', () => {
  assert.deepEqual(names(ts("const N = 'one';\ndb.rpc(N)")), ['one']);
  assert.deepEqual(names(ts("db.rpc(kind === 'x' ? 'one' : 'two', {})")), ['one', 'two']);
  assert.deepEqual(names(swift('static let name = "one"\nclient.rpc(Self.name, params: P(a: 1))')), ['one']);
  const both = ts("const name = 'a-file';\nconst call = (name: string) => db.rpc(name);\nconst n = 'x'; const g = (n, a) => db.rpc(n, a)");
  assert.equal(both.calls.length, 0); assert.equal(both.runtime.length, 2);
  for (const e of ['name', '`read_${kind}`', 'a.b', "ok ? 'one' : other"]) {
    const r = ts(`db.rpc(${e}, {})`);
    assert.equal(r.calls.length, 0, e); assert.equal(r.runtime.length, 1, e);
  }
});

test('declarations and wrappers are not calls', () => {
  const r = ts("type C = { rpc(name: string, args: object): Promise<unknown> };\nconst c = { async rpc(name, args) { return 1; } };\nfunction rpc(name: string) {}");
  assert.deepEqual(r, { calls: [], runtime: [] });
  assert.equal(ts("rpc('one', { extra: 1 })").calls[0].args, null);
});

test('swift dictionaries give argument names, Encodable structs do not', () => {
  assert.deepEqual(swift('c.rpc("one", params: ["p_a": x, "p_b": [1, 2]])').calls[0].args, ['p_a', 'p_b']);
  assert.equal(swift('c.rpc("one", params: Params(a: 1))').calls[0].args, null);
  assert.deepEqual(swift('c.rpc("one")').calls[0].args, []);
});

test('REST addresses are calls too', () => {
  const r = ts("fetch(`${url}/rest/v1/rpc/one`); fetch(host + '/rest/v1/rpc/two?p_a=1'); fetch(`/rpc/${name}`); fetch('/rest/v1/rpc/' + name)");
  assert.deepEqual(names(r), ['one', 'two']); assert.equal(r.runtime.length, 2);
});

test('a missing name fails, and arguments fail only when no overload takes them', () => {
  const live = catalog([fn('one', ['p_a', 'p_b'], 1), fn('one', ['p_z']), fn('body', ['']), fn('out', ['p_a', 'total'], 0, { modes: ['i', 't'], nargs: 1 })]);
  const keys = (src) => [...judge(ts(src).calls.map((c) => ({ ...c, file: 'f.ts' })), live).keys()];
  assert.deepEqual(keys("db.rpc('one', { p_a: 1 }); db.rpc('one', { p_b: 1, p_a: 1 }); db.rpc('one', { p_z: 1 }); db.rpc('one', args); db.rpc('body', { x: 1 }); db.rpc('out', { p_a: 1 })"), []);
  assert.deepEqual(keys("db.rpc('gone', args)"), ['gone']);
  assert.deepEqual(keys("db.rpc('one', { p_b: 1 }); db.rpc('one', { p_a: 1, p_q: 1 }); db.rpc('out', { p_a: 1, total: 1 })"), ['one(p_b)', 'one(p_a,p_q)', 'out(p_a,total)']);
});

test('the accepted list needs a reason on every line', () => {
  assert.deepEqual([...parseAccepted('# note\none\tbecause\n')], [['one', 'because']]);
  assert.throws(() => parseAccepted('one\n'), /no reason/);
});

test('only files that ship are read', () => {
  assert.equal(shipped('supabase/functions/a/index.ts'), true);
  for (const f of ['a/index.test.ts', 'a/x_test.ts', 'a/UnitTests/B.swift', 'a/Debug/Fixtures/C.swift', 'a/_shared/fakeVehicleDb.ts', 'a/readme.md']) assert.equal(shipped(f), false, f);
});
