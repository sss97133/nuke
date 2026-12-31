// A chat's list of changes on a car's harness: bring it, try it, enter it, take it back.
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/changes.mjs land <chat> <car> <lines.json>
//   dotenvx run -q -f ~/nuke/.env -- node --no-warnings scripts/agent-chats/changes.mjs rehearse|enter|take-back <chat> <car>
// land replaces the lines of the chat that are not entered yet; nothing on the harness moves. rehearse does the whole step and undoes it. enter and take-back
// are all or nothing, and one line that stands in the way stops them. The lines are private: keep the file out of the repository.
// The rules are in the database: supabase/migrations/20261231143500_agent_chat_changes.sql.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { client } from '../doubts/db.mjs';

const STEPS = {
  land: (chat, car, lines) => ['chat_changes_land', { p_chat: chat, p_vehicle: car, p_lines: lines }],
  rehearse: (chat, car) => ['chat_changes_enter', { p_chat: chat, p_vehicle: car, p_rehearse: true }],
  enter: (chat, car) => ['chat_changes_enter', { p_chat: chat, p_vehicle: car, p_rehearse: false }],
  'take-back': (chat, car) => ['chat_changes_take_back', { p_chat: chat, p_vehicle: car, p_rehearse: false }],
};
const ID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

export function call([step, chat, car, file], read = (f) => readFileSync(f, 'utf8')) {
  if (!Object.hasOwn(STEPS, step ?? '')) throw new Error(`the first word is one of: ${Object.keys(STEPS).join(', ')}`);
  if (!ID.test(chat ?? '') || !ID.test(car ?? '')) throw new Error('then the id of the chat and the id of the car');
  if ((step === 'land') !== Boolean(file)) throw new Error(step === 'land' ? 'land needs the file with the lines' : `${step} takes no file: it works on the lines that were landed`);
  return STEPS[step](chat, car, file ? JSON.parse(read(file)) : undefined);
}

// What came of it, in lines a person can read. The second value says whether it did what was asked.
export function say(step, r) {
  if (step === 'land') return [[`${r.lines} lines landed, ${r.waiting} of them wait for something and are left out until it is there`], true];
  const done = step === 'take-back' ? r.taken_back : r.entered; const ok = r.in_the_way === 0 && (done || step === 'rehearse'); const of = ([n, all]) => (all === undefined ? `${n}` : `${n} of ${all}`);
  const out = [`${done ? { enter: 'entered', 'take-back': 'taken back' }[step] : 'nothing was changed'} (${(r.ms / 1000).toFixed(1)} s), ${r.in_the_way} in the way`];
  for (const x of r.stands_in_the_way ?? []) out.push(`  in the way: ${typeof x === 'string' ? x : `${x.why} (line ${x.line})`}`);
  if (r.in_the_way > (r.stands_in_the_way ?? []).length) out.push(`  and ${r.in_the_way - r.stands_in_the_way.length} more`);
  for (const [table, acts] of Object.entries(r.rows ?? {})) out.push(`  ${table}: ${Object.entries(acts).map(([a, n]) => `${n} ${a}`).join(', ')}`);
  for (const [k, now] of Object.entries(r.after?.board ?? {})) { const was = r.before.board[k]; if (JSON.stringify(was) !== JSON.stringify(now)) out.push(`  ${k}: ${was ? of(was) : 'not counted'} -> ${of(now)}`); }
  return [out, ok];
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [name, body] = call(process.argv.slice(2)); const [lines, ok] = say(process.argv[2], await client().rpc(name, body));
  console.log(lines.join('\n')); if (!ok) process.exitCode = 1;
}
