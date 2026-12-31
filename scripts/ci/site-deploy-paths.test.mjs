// The site deploys only when a push changes a file it is built from (deploy-vercel.yml, on.push.paths). This fails when
// the site's code names a file outside nuke_frontend/ that those paths leave out: a change to it would merge and never
// go live.   node --test scripts/ci/site-deploy-paths.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('../../', import.meta.url));
const SITE = 'nuke_frontend/';
const CODE = /\.(ts|tsx|js|jsx|mjs|css)$/;
const NOT_BUILT = /\.test\.|\.e2e\.|\/__tests__\/|^nuke_frontend\/(e2e|docs|supabase|temp-build|test-screenshots)\//;

/** `on.push.paths` of a workflow file. */
export function pushPaths(yaml) {
  const push = yaml.match(/^ {2}push:\n((?: {4}.*\n)*)/m)?.[1] ?? '';
  const paths = push.match(/^ {4}paths:\n((?: {6}.*\n)*)/m)?.[1] ?? '';
  return [...paths.matchAll(/^\s*- ['"]?([^'"\n#]+?)['"]?\s*$/gm)].map(m => m[1]);
}

const covered = (paths, file) => paths.some(p => p === file || (p.endsWith('/**') && file.startsWith(p.slice(0, -2))));

/** Files outside the site's folder that its built code names (an import or any quoted relative path), and what those name. */
export function filesOutside(files, read, isFile) {
  const found = new Set();
  const queue = files.filter(f => CODE.test(f) && !NOT_BUILT.test(f));
  for (let file = queue.pop(); file; file = queue.pop()) {
    for (const [, named] of read(file).matchAll(/['"`](\.\.?\/[^'"`$\n]+)['"`]/g)) {
      const at = path.posix.join(path.posix.dirname(file), named.split('?')[0]);
      if (at.startsWith(SITE) || at.startsWith('..')) continue;
      const hit = ['', '.ts', '.tsx', '.js', '.mjs', '/index.ts'].map(end => at + end).find(isFile);
      if (hit && !found.has(hit)) { found.add(hit); if (CODE.test(hit)) queue.push(hit); }
    }
  }
  return [...found].sort();
}

test('every file the site is built from starts a deploy', () => {
  const paths = pushPaths(readFileSync(path.join(ROOT, '.github/workflows/deploy-vercel.yml'), 'utf8'));
  assert.ok(covered(paths, 'nuke_frontend/src/main.tsx') && covered(paths, '.github/workflows/deploy-vercel.yml'), paths.join(' '));
  const site = execFileSync('git', ['ls-files', SITE], { cwd: ROOT, encoding: 'utf8', maxBuffer: 1 << 24 }).split('\n').filter(Boolean);
  const isFile = f => existsSync(path.join(ROOT, f)) && statSync(path.join(ROOT, f)).isFile();
  const outside = filesOutside(site.filter(isFile), f => readFileSync(path.join(ROOT, f), 'utf8'), isFile);
  assert.deepEqual(outside.filter(f => !covered(paths, f)), [], 'name these in on.push.paths of deploy-vercel.yml');
});

test('a file outside the folder is found through an import, a read, and another such file; a test is not the site', () => {
  const tree = {
    'nuke_frontend/src/deep/page.tsx': "import { a } from '../../../shared/a';\nimport b from './b';\n",
    'nuke_frontend/src/deep/page.test.tsx': "import fixture from '../../../scripts/fixture.json';\n",
    'nuke_frontend/vite.config.ts': "const rules = readFileSync(path.resolve(__dirname, '../docs/rules.json'), 'utf8');\n",
    'shared/a.ts': "export * from './b.ts';\n",
    'shared/b.ts': 'export const a = 1;\n',
    'docs/rules.json': '{}',
    'scripts/fixture.json': '{}',
  };
  const outside = filesOutside(Object.keys(tree).filter(f => f.startsWith(SITE)), f => tree[f], f => f in tree);
  assert.deepEqual(outside, ['docs/rules.json', 'shared/a.ts', 'shared/b.ts']);
  const paths = pushPaths("on:\n  push:\n    branches:\n      - main\n    paths:\n      - 'nuke_frontend/**'\n      # why\n      - shared/a.ts\n  workflow_dispatch:\n");
  assert.deepEqual(paths, ['nuke_frontend/**', 'shared/a.ts']);
  assert.deepEqual(outside.filter(f => !covered(paths, f)), ['docs/rules.json', 'shared/b.ts']);
});
