// What the index would land, without landing it: the chats on this computer by car, and where it differs from a hand-checked list.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/try-index.mjs <person> [checked.jsonl]
// Reads every chat file once (30 GB took 75 seconds on 2026-12-30). Prints counts and ids, never what was said.
import { mkdtempSync, readFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { chatsHere, namesOf } from './chats-here.mjs';
import { nuke } from './nuke.mjs';

const [person, list] = process.argv.slice(2); const store = mkdtempSync(join(tmpdir(), 'nuke-index-')); const mine = nuke(process.env, person, store);
const all = await mine.cars(); const more = {};
for (const c of all) { try { more[c.id] = JSON.parse(readFileSync(join(homedir(), 'nuke-logs', 'agent-chats', 'cars', c.id, 'names.json'), 'utf8')); } catch { /* none of its own */ } }
const cars = namesOf(all, more); const at = Date.now(); const { rows: got } = await chatsHere({ store }).changed(cars, { whichAreCars: mine.whichAreCars });
console.log(`${cars.length} cars, ${got.length} chats with one of them, ${Math.round((Date.now() - at) / 1000)} s`);
for (const c of cars) { const of = got.flatMap((g) => g.cars.filter((x) => x.id === c.id)); if (of.length) console.log(`${c.id.slice(0, 8)} ${[c.year, c.model].filter(Boolean).join(' ').padEnd(28)} ${String(of.filter((x) => x.about).length).padStart(4)} about, ${String(of.length).padStart(4)} in all, ${of.filter((x) => x.basis === 'named').length} by name only`); }
if (list) {
  const checked = readFileSync(list, 'utf8').trim().split('\n').map((l) => JSON.parse(l)).filter((c) => c.path && c.source === 'file'); const car = process.argv[4]; let same = 0;
  for (const c of checked) { const x = got.find((g) => g.external_id === c.chat_id)?.cars.find((y) => y.id === car); if (x && x.about === c.about) same += 1; else console.log(`differs: ${c.chat_id.slice(0, 8)} checked ${c.basis} ${c.about}, here ${x ? `${x.basis} ${x.about}` : 'not found'}`); }
  console.log(`${same} of ${checked.length} checked chats agree`);
}
