// The program launchd keeps running on the person's computer (scripts/ag.nuke.agent-chats.plist):
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/run.mjs <person>
// Every round it says that this computer is there and does what waits for it: quick while something goes on, slower when nothing does. Beside
// that it brings the text of the person's chats about their cars, and looks every quarter of an hour for new ones.
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chatsHere } from './chats-here.mjs';
import { nuke } from './nuke.mjs';
import { createRunner } from './runner.mjs';

const person = process.argv[2]; if (!/^[0-9a-f-]{36}$/.test(person ?? '')) { console.error('usage: run.mjs <person id>'); process.exit(2); }
const here = fileURLToPath(new URL('.', import.meta.url)); const home = join(homedir(), 'nuke-logs', 'agent-chats'); mkdirSync(home, { recursive: true });
const log = (l) => console.log(`${new Date().toISOString()} ${l}`); const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

// Two of these would answer everything twice.
const lock = join(home, 'running'); const other = existsSync(lock) ? Number(readFileSync(lock, 'utf8')) : 0;
if (other && other !== process.pid && /agent-chats\/run\.mjs/.test(spawnSync('ps', ['-p', String(other), '-o', 'command=']).stdout?.toString() ?? '')) { log(`already running as ${other}`); process.exit(0); }
writeFileSync(lock, String(process.pid));

// The name the app shows. Kept from the first start: the chats hang on it, and a renamed computer is still the same one.
const nameFile = join(home, 'name'); if (!existsSync(nameFile)) writeFileSync(nameFile, spawnSync('scutil', ['--get', 'ComputerName']).stdout?.toString().trim().slice(0, 60) || 'Mac');
const code = () => createHash('sha1').update(readdirSync(here).filter((f) => f.endsWith('.mjs')).sort().map((f) => readFileSync(join(here, f))).join('\n')).digest('hex');

const mine = nuke(process.env, person, home); const chats = chatsHere({ store: home }); const started = code(); let stop = false; let index = null; let indexed = 0; let active = 0; let failed = 0; let looked = Date.now(); let bringing = null;
const runner = createRunner({ person, name: readFileSync(nameFile, 'utf8'), home, repo: join(here, '..', '..'), nuke: mine, log,
  earlier: async (c) => { const text = await chats.text(c).catch(() => []); return text?.length ? text : mine.said(c); } });
for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { stop = true; });

// The text of one chat, in parts, beside the rounds so that nobody waits for it. A chat only grows, so what is there already is not sent again.
// The database counts a text as here from its first part on, so one that broke off is remembered and goes on at the next start.
const half = join(home, 'half-brought.json');
async function bring(t) {
  writeFileSync(half, JSON.stringify(t)); const have = await mine.have(t.id); const turns = (await chats.text(t)).slice(have); const parts = [[]]; let size = 0;
  for (const x of turns) { if (parts.at(-1).length === 200 || size > 1_000_000) { parts.push([]); size = 0; } parts.at(-1).push(x); size += x.body.length; }
  for (const p of parts) await mine.tell({ p_chat: t.id, p_turns: p, p_whole_text: true });
  rmSync(half, { force: true }); log(`${t.external_id} brought, ${turns.length} messages${have ? ` after ${have}` : ''}`);
}
function lookForChats() {
  indexed = Date.now(); index = spawn('nice', ['-n', '15', process.execPath, '--no-warnings', join(here, 'index.mjs'), person], { stdio: ['ignore', 'pipe', 'pipe'] });
  for (const o of [index.stdout, index.stderr]) o.on('data', (d) => log(`index: ${String(d).trim().slice(0, 500)}`)); index.on('close', (c) => { index = null; if (c) log(`index ended with code ${c}`); }); index.on('error', (e) => { index = null; log(`index: ${e.message}`); });
}

log(`here as "${readFileSync(nameFile, 'utf8')}"`); if (existsSync(half)) await bring(JSON.parse(readFileSync(half, 'utf8'))).catch((e) => log(`half a text: ${e.message}`));
while (!stop) {
  try {
    const beat = await runner.tick(); failed = 0; if (beat.chats.length || runner.busy()) active = Date.now();
    if (beat.texts.length && !bringing) bringing = bring(beat.texts[0]).catch((e) => log(`${beat.texts[0].external_id} not brought: ${e.message}`)).finally(() => { bringing = null; });
    if (!index && Date.now() - indexed > 15 * 60_000) lookForChats();
  } catch (e) { failed += 1; if (failed < 4 || failed % 20 === 0) log(`round failed ${failed} times: ${e.message}`); }
  // new code is taken up when nothing is at work: launchd starts this program again
  if (Date.now() - looked > 60_000) { looked = Date.now(); let now = started; try { now = code(); } catch { /* the checkout is being replaced */ } if (now !== started && !runner.busy()) { log('new code'); break; } }
  await wait(failed ? Math.min(6000 * failed, 60_000) : Date.now() - active < 120_000 ? 2000 : 6000);
}
log('closing'); index?.kill(); await runner.close(); await bringing; rmSync(lock, { force: true }); process.exit(0);
