// Lands the chats on this computer that are about one of the person's cars, or touched one: which chat, when, how many messages, which car and
// why. Not what was said; the runner brings that for the chats that are about a car. Started by run.mjs every quarter of an hour.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/index.mjs <person>
// Only what was added to the files since the last pass is read. The first pass reads all of them (30 GB took 90 seconds on 2026-12-30).
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { chatsHere, namesOf } from './chats-here.mjs';
import { nuke } from './nuke.mjs';

const AGENT = { 'claude-code': 'claude', codex: 'chatgpt' };
const person = process.argv[2]; const home = join(homedir(), 'nuke-logs', 'agent-chats'); const mine = nuke(process.env, person, home);
const local = (...p) => { try { return JSON.parse(readFileSync(join(home, ...p), 'utf8')); } catch { return undefined; } };
const cars = await mine.cars(); const names = Object.fromEntries(cars.map((c) => [c.id, local('cars', c.id, 'names.json')]));
const { rows, keep } = await chatsHere({ store: home }).changed(namesOf(cars, names), { checked: local('checked.json') ?? {}, whichAreCars: mine.whichAreCars });
let chats = 0; let links = 0;
for (const door of Object.keys(AGENT)) {
  const of = rows.filter((r) => r.door === door);
  for (let i = 0; i < of.length; i += 20) { const r = await mine.land(AGENT[door], door, of.slice(i, i + 20)); chats += r.chats; links += r.cars; }
}
keep();  // only now: what did not land is found again the next time
if (chats) console.log(`${chats} chats with ${links} cars`);
