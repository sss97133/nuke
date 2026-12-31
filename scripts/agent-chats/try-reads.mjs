// Reads two rows of every table in tables.mjs for one car, the way a session would, and says which cannot be read.
//   dotenvx run -q -f ~/nuke/.env -- node scripts/agent-chats/try-reads.mjs <person> <car>
// Run it after a change to tables.mjs: a renamed key or column shows here and not in a session.
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { nuke } from './nuke.mjs';
import { TABLES, rowsPath } from './tables.mjs';

const [person, car] = process.argv.slice(2); let bad = 0;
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
process.exit(bad ? 1 : 0);
