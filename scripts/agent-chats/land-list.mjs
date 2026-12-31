// Lands the chats of a hand-checked list about one car, among them those whose files are gone and that only an old search index still has.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/land-list.mjs <person> <car> <list.jsonl>
// One line for each chat: chat_id, door, basis, about, calls, named, first_at, last_at. The list also goes into checked.json, so that the
// index keeps to it when one of these chats goes on. Run again it replaces what it landed.
import { readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { chatsHere } from './chats-here.mjs';
import { nuke } from './nuke.mjs';

const [person, car, list] = process.argv.slice(2); const home = join(homedir(), 'nuke-logs', 'agent-chats'); const here = chatsHere({ store: home }); const mine = nuke(process.env, person, home);
const file = join(home, 'checked.json'); let checked = {}; try { checked = JSON.parse(readFileSync(file, 'utf8')); } catch { /* the first list */ }
const rows = [];
for (const c of readFileSync(list, 'utf8').trim().split('\n').map((l) => JSON.parse(l))) {
  checked[c.chat_id] = { ...checked[c.chat_id], [car]: { basis: c.basis, about: c.about } };
  const said = await here.text({ door: c.door, external_id: c.chat_id }); const first = said.find((t) => t.who === 'person');
  rows.push({ door: c.door, external_id: c.chat_id, title: first ? first.body.replace(/\s+/g, ' ').slice(0, 160) : null, turns: said.length, said: said.filter((t) => t.who === 'person').length, started_at: c.first_at, last_at: c.last_at,
    cars: [{ id: car, basis: c.basis, about: c.about, mentions: Math.max((c.calls ?? 0) + (c.named ?? 0), 1), first_at: c.first_at, last_at: c.last_at }] });
}
writeFileSync(file, JSON.stringify(checked)); let chats = 0; let links = 0;
for (const [door, agent] of [['claude-code', 'claude'], ['codex', 'chatgpt']]) {
  const of = rows.filter((r) => r.door === door); for (let i = 0; i < of.length; i += 20) { const r = await mine.land(agent, door, of.slice(i, i + 20)); chats += r.chats; links += r.cars; }
}
console.log(`${chats} of ${rows.length} chats landed with ${links} cars; ${rows.filter((r) => r.cars[0].about).length} are about it, ${rows.filter((r) => !r.turns).length} without any text on this computer`);
