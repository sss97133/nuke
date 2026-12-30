// node --test scripts/guardrails/migration-needs-transaction.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { violations } from './migration-needs-transaction.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const kinds = (sql) => violations(sql).map((v) => v.kind);
const TEMP = 'CREATE TEMP TABLE _r (a int) ON COMMIT DROP;\n';

test('the #5697 shape: a working table ON COMMIT DROP with no BEGIN, on its own line', () => {
  const v = violations(`-- it's a layout file; BEGIN is not here\nSET lock_timeout = '5s';\n\n${TEMP}INSERT INTO _r VALUES (1);\n`);
  assert.deepEqual(v.map((x) => [x.kind, x.line]), [['temp_table', 4]]);
  assert.match(v[0].effect, /gone at the next statement/);
});

test('the same file inside BEGIN and COMMIT passes', () => {
  assert.deepEqual(kinds(`SET lock_timeout = '5s';\nBEGIN;\n${TEMP}INSERT INTO _r VALUES (1);\nCOMMIT;\n`), []);
  assert.deepEqual(kinds(`START TRANSACTION;\n${TEMP}END;`), []);
});

test('a statement after COMMIT is outside again; COMMIT AND CHAIN is not', () => {
  assert.deepEqual(kinds(`BEGIN; SELECT 1; COMMIT;\n${TEMP}`), ['temp_table']);
  assert.deepEqual(kinds(`BEGIN; SELECT 1; COMMIT AND CHAIN;\n${TEMP}COMMIT;`), []);
  assert.deepEqual(kinds(`BEGIN; SELECT 1; ROLLBACK;\nSET LOCAL lock_timeout = '5s';`), ['set']);
});

test('each kind is refused outside and passes inside', () => {
  const each = {
    temp_table: ['CREATE TEMPORARY TABLE t ON COMMIT DELETE ROWS AS SELECT 1 a', 'create local temp table t (a int) on commit drop'],
    lock: ['LOCK TABLE public.vehicles IN SHARE MODE', 'lock public.vehicles'],
    savepoint: ['SAVEPOINT s', 'ROLLBACK TO s', 'ROLLBACK TO SAVEPOINT s', 'RELEASE SAVEPOINT s'],
    cursor: ['DECLARE c CURSOR FOR SELECT 1', 'DECLARE c NO SCROLL CURSOR FOR SELECT 1'],
    set: ["SET LOCAL statement_timeout = '60s'", 'SET TRANSACTION READ ONLY'],
  };
  for (const [kind, list] of Object.entries(each)) for (const s of list) {
    assert.deepEqual(kinds(`${s};`), [kind], s);
    assert.deepEqual(kinds(`BEGIN;\n${s};\nCOMMIT;`), [], s);
  }
});

test('what works without a transaction passes', () => {
  for (const s of ['CREATE TEMP TABLE t (a int)', 'CREATE TEMP TABLE t (a int) ON COMMIT PRESERVE ROWS', "SET lock_timeout = '5s'",
    'DECLARE c CURSOR WITH HOLD FOR SELECT 1', 'CREATE INDEX CONCURRENTLY i ON t (a)', 'RESET ALL']) assert.deepEqual(kinds(`${s};`), [], s);
});

test('function bodies, DO blocks, comments and literals are not read', () => {
  assert.deepEqual(kinds(`DO $do$ BEGIN CREATE TEMP TABLE t (a int) ON COMMIT DROP; INSERT INTO t VALUES (1); END $do$;`), []);
  assert.deepEqual(kinds(`CREATE FUNCTION f() RETURNS void LANGUAGE plpgsql AS $$ BEGIN LOCK TABLE t; SET LOCAL a.b = 'c'; END $$;`), []);
  assert.deepEqual(kinds(`/* LOCK TABLE t; */ -- SAVEPOINT s;\nCOMMENT ON TABLE t IS 'a; LOCK TABLE t; it''s; SAVEPOINT s';`), []);
  assert.deepEqual(kinds(`CREATE TEMP TABLE t AS SELECT 'on commit drop' a;`), []);
});

test("psql's own lines are read past, and \\gset ends a statement", () => {
  const set = "SET LOCAL a.b = 'c';\n";
  assert.deepEqual(kinds(`SELECT true AS go \\gset\n\\if :go\nSELECT 1;\n\\endif\n\nBEGIN;\n${set}COMMIT;\n`), []);
  assert.deepEqual(kinds(`SELECT true AS go \\gset\nBEGIN;\n${set}COMMIT;\n`), []);
  assert.deepEqual(kinds(`\\if :go\n${set}\\endif\n`), ['set']);
  assert.deepEqual(kinds(`SELECT true AS go \\gset\n${set}`), ['set']);
  assert.equal(violations(`SELECT 1 AS a \\gset\n\\if :a\n${set}\\endif\n`)[0].line, 3);
});

test('an END inside BEGIN ATOMIC closes the function, not a transaction', () => {
  const fn = 'CREATE FUNCTION f() RETURNS int LANGUAGE sql BEGIN ATOMIC SELECT 1; SELECT 2; END;\n';
  assert.deepEqual(kinds(`BEGIN;\n${fn}${TEMP}COMMIT;`), []);
  assert.deepEqual(kinds(`${fn}${TEMP}`), ['temp_table']);
});

test('an exception names its kind and a reason', () => {
  const mark = (k, why) => `-- guardrail-allow(needs-transaction): ${k}: ${why}\n`;
  assert.deepEqual(kinds(`${mark('set', 'the warning is wanted in this file')}SET LOCAL a.b = 'c';`), []);
  assert.deepEqual(kinds(`${mark('lock', 'the warning is wanted in this file')}SET LOCAL a.b = 'c';`), ['set']);
  assert.deepEqual(kinds(`${mark('set', 'ok')}SET LOCAL a.b = 'c';`), ['set']);
});

test('the command exits 1 on a hit, 0 on a clean file, and names the file and line', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'needs-tx-'));
  try {
    const run = (sql) => { const f = path.join(dir, 'm.sql'); fs.writeFileSync(f, sql); return spawnSync(process.execPath, [path.join(HERE, 'migration-needs-transaction.mjs'), '--files', f], { encoding: 'utf8' }); };
    const bad = run(`\n${TEMP}`), good = run(`BEGIN;\n${TEMP}COMMIT;\n`);
    assert.equal(bad.status, 1); assert.match(bad.stdout, /m\.sql:2 {2}outside a transaction this is gone/);
    assert.equal(good.status, 0); assert.equal(good.stdout, '');
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});
