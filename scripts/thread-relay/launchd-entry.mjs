#!/usr/bin/env node
// launchd ag.nuke.thread-evidence-relay runs THIS file with node as the program (ProgramArguments[0]), because macOS
// checks Full Disk Access against the process launchd starts: node is allowed to read Messages and CallHistory, while
// /bin/bash -> dotenvx -> node is refused (measured 2026-12-02). The child inherits node's responsibility, so the
// secrets come from dotenvx and the relay still reads both stores. Runs the relay from the origin/main checkout
// (~/.worktrees/nuke-main, kept fresh by the subscription-reader job) with the encrypted env file of ~/nuke.
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import os from 'node:os';

const HOME = os.homedir();
const checkout = process.env.THREAD_RELAY_CHECKOUT || join(HOME, '.worktrees/nuke-main');
const script = join(checkout, 'scripts/thread-relay/relay.mjs');
const envDir = process.env.THREAD_RELAY_ENV_DIR || join(HOME, 'nuke');
if (!existsSync(script)) { console.log(`${new Date().toISOString()} thread-relay: relay.mjs not on main yet`); process.exit(0); }
const r = spawnSync('/opt/homebrew/bin/dotenvx', ['run', '-q', '--', process.execPath, '--no-warnings', script], {
  cwd: envDir, encoding: 'utf8', timeout: 290000,
  env: { ...process.env, PATH: '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin', THREAD_RELAY_LAUNCHED_BY: 'launchd' },
});
process.stdout.write(r.stdout ?? '');
process.stderr.write(r.stderr ?? '');
if (r.status == null) console.error(`${new Date().toISOString()} thread-relay: child ended by ${r.signal ?? r.error?.message ?? 'unknown'}`);
process.exit(r.status ?? 1);
