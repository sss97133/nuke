#!/usr/bin/env node
// launchd ag.nuke.album-adjacent runs THIS file with node as the program, because macOS checks Full Disk Access
// (needed to read the Photos library) against the process launchd starts (same reason as scripts/thread-relay/).
// Nightly: scan the last 3 days in gate mode (queue proposals, send clear frames to the visual gate), then file every
// run of the last 14 days whose gate has passed. Runs from the origin/main checkout with the env file of ~/nuke.
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import os from 'node:os';

const HOME = os.homedir();
const checkout = process.env.ALBUM_ADJACENT_CHECKOUT || join(HOME, '.worktrees/nuke-main');
const script = join(checkout, 'scripts/album-adjacent/scan.mjs');
const envDir = process.env.ALBUM_ADJACENT_ENV_DIR || join(HOME, 'nuke');
const user = process.env.ALBUM_ADJACENT_USER_ID;
if (!existsSync(script)) { console.log(`${new Date().toISOString()} album-adjacent: scan.mjs not on main yet`); process.exit(0); }
const day = (d) => new Date(Date.now() + d * 864e5).toISOString().slice(0, 10);
let status = 0;
for (const extra of [['--from', day(-3), '--to', day(1), '--mode', 'gate'], ['--apply-passed']]) {
  const r = spawnSync('/opt/homebrew/bin/dotenvx', ['run', '-q', '--', process.execPath, '--no-warnings', script, '--user', user, ...extra], {
    cwd: envDir, encoding: 'utf8', timeout: 600000,
    env: { ...process.env, PATH: '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin', ALBUM_ADJACENT_LAUNCHED_BY: 'launchd' },
  });
  process.stdout.write(`${new Date().toISOString()} ${extra[0]} ${r.stdout ?? ''}`);
  process.stderr.write(r.stderr ?? '');
  if (r.status !== 0) status = r.status ?? 1;
}
process.exit(status);
