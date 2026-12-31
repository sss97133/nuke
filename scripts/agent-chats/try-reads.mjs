// Reads two rows of every table in tables.mjs for one car, the way a session would, and says which cannot be read. Then it searches the person's
// photos and opens one that is not on the car.
//   dotenvx run -q -f ~/nuke/.env -- node scripts/agent-chats/try-reads.mjs <person> <car> [a word for the search]
// Run it after a change to tables.mjs or to the photo search: a renamed key or column shows here and not in a session.
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { nuke } from './nuke.mjs';
import { TABLES, rowsPath } from './tables.mjs';

const [person, car, word = 'connector'] = process.argv.slice(2); let bad = 0;
const mine = nuke(process.env, person, mkdtempSync(join(tmpdir(), 'nuke-tables-'))).forCar(car); const shapes = await mine.shapes();
for (const table of Object.keys(TABLES)) {
  const at = Date.now(); let said;
  try {
    if (!shapes[table]) throw new Error('the database has no such table');
    const { rows, total } = await mine.rows(rowsPath(car, { table, limit: 2 }, shapes[table]));
    said = `${String(total).padStart(7)} rows, ${Object.keys(shapes[table].columns).length} columns, ${Date.now() - at} ms${rows.some((r) => 'of_car' in r) ? ', the parent came along' : ''}`;
  } catch (e) { bad += 1; said = `CANNOT BE READ: ${e.message.slice(0, 300)}`; }
  console.log(table.padEnd(40), said); await new Promise((r) => { setTimeout(r, 150); });
}
const timed = async (name, ask) => { const at = Date.now(); let said; try { said = await ask(); } catch (e) { bad += 1; said = `CANNOT BE READ: ${e.message.slice(0, 300)}`; } console.log(name.padEnd(40), `${said}, ${Date.now() - at} ms`); };
let one = null;
for (const on of ['any', 'this car', 'no car']) {
  await timed(`photos, "${word}", ${on}`, async () => { const r = await mine.find({ words: [word], from: null, to: null, around: null, on, limit: 12, offset: 0 }); if (on === 'no car') [one] = r.rows; return `${String(r.total).padStart(7)} photos, ${r.notHere} not here yet`; });
}
if (one) {
  await timed('one of them, small', async () => `${Math.round((await mine.small(one.image_url)).length * 0.75 / 1024)} KB`);
  await timed('one of them, opened', async () => { const p = await mine.photo(one.id, null); return `${Math.round(p.data.length * 0.75 / 1024)} KB, ${p.known.near?.length ?? 0} near it, on ${Object.keys(p.known.cars_near ?? {}).length} cars or none`; });
}
process.exit(bad ? 1 : 0);
