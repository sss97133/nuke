// node --test scripts/guardrails/migration-columns-described.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { violations, inScope, FROM } from './migration-columns-described.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const cols = (sql) => violations(sql).map((v) => `${v.table}.${v.column}`);

test('a created column without a description is named, on its line; a described one passes', () => {
  const v = violations(`-- it's new\nCREATE TABLE public.t (id uuid PRIMARY KEY, n int);\nCOMMENT ON COLUMN public.t.id IS 'The row.';`);
  assert.deepEqual(v.map((x) => [x.table, x.column, x.line]), [['public.t', 'n', 2]]);
  assert.deepEqual(cols(`CREATE TABLE t (id int); COMMENT ON COLUMN public.t.id IS 'It''s the row.';`), []);
});

test('constraints, defaults, checks and literals are not columns', () => {
  assert.deepEqual(cols(`CREATE TABLE IF NOT EXISTS public.t (
    a numeric(8,5) DEFAULT 1.0 CHECK (a IN (1, 2)), -- b int,
    "Odd Name" text DEFAULT 'x, y int',
    kind text CHECK (kind = ANY (ARRAY['p','q'])),
    CONSTRAINT c UNIQUE (a, kind), PRIMARY KEY (a), FOREIGN KEY (a) REFERENCES u (a), UNIQUE (kind), CHECK (a > 0), EXCLUDE USING gist (a WITH =), LIKE u);`),
  ['public.t.a', 'public.t.Odd Name', 'public.t.kind']);
});

test('added columns are read; other ALTER actions are not', () => {
  assert.deepEqual(cols(`ALTER TABLE ONLY island.v ADD COLUMN IF NOT EXISTS a int, ADD b text, ADD CONSTRAINT c CHECK (a > 0), ADD PRIMARY KEY (a), DROP COLUMN d, ALTER COLUMN e SET NOT NULL;`),
    ['island.v.a', 'island.v.b']);
});

test('an empty or null comment is no description', () => {
  assert.deepEqual(cols(`CREATE TABLE t (a int, b int); COMMENT ON COLUMN t.a IS NULL; COMMENT ON COLUMN t.b IS '';`), ['public.t.a', 'public.t.b']);
});

test('temp tables, partitions, CREATE AS, other schemas and function bodies are not read', () => {
  assert.deepEqual(cols(`CREATE TEMP TABLE t (a int); CREATE TABLE p PARTITION OF q FOR VALUES IN (1); CREATE TABLE z AS SELECT 1 a;
    CREATE TABLE scratch.t (a int); CREATE FUNCTION f() RETURNS void LANGUAGE plpgsql AS $$ BEGIN CREATE TABLE public.t (a int); END $$;`), []);
});

test('an exception names a column or a table and needs a reason', () => {
  const T = 'CREATE TABLE public.t (a int, b int);';
  assert.deepEqual(cols(`-- guardrail-allow(columns-described): t.a: copied from the partner feed as is\n${T}`), ['public.t.b']);
  assert.deepEqual(cols(`-- guardrail-allow(columns-described): t: copied from the partner feed as is\n${T}`), []);
  assert.deepEqual(cols(`-- guardrail-allow(columns-described): t: short\n${T}`), ['public.t.a', 'public.t.b']);
});

test('files numbered before the start are left alone; the command exits 1 on a hit', () => {
  assert.equal(inScope('supabase/migrations/20261231235959_x.sql'), false);
  assert.equal(inScope(`supabase/migrations/${FROM}_x.sql`), true);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cols-'));
  const run = (name, sql) => { const f = path.join(dir, name); fs.writeFileSync(f, sql); return spawnSync(process.execPath, [path.join(HERE, 'migration-columns-described.mjs'), '--files', f], { encoding: 'utf8' }); };
  const bad = run('20270102000000_x.sql', 'CREATE TABLE public.t (a int);');
  assert.equal(bad.status, 1); assert.match(bad.stdout, /public\.t\.a has no description/);
  assert.equal(run('20261230000000_x.sql', 'CREATE TABLE public.t (a int);').status, 0);
  assert.equal(run('20270102000000_y.sql', "CREATE TABLE public.t (a int); COMMENT ON COLUMN public.t.a IS 'What it is';").status, 0);
});
