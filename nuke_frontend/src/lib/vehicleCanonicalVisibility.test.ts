import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

// vehicle_canonical runs as its owner, so the row policies of vehicle_observations reach it only through
// vehicle_observation_readable (20261223010000). A later migration that rebuilds the view without that test would show
// private cars to signed-out visitors again.
const FIRST = '20261223010000';
const folder = resolve(__dirname, '../../../supabase/migrations');
const definesView = /create\s+(or\s+replace\s+)?view\s+(public\.)?"?vehicle_canonical"?\s/i;

describe('vehicle_canonical row visibility', () => {
  it('is kept by every migration that defines the view', () => {
    const defining = readdirSync(folder)
      .filter(name => name.endsWith('.sql') && name.slice(0, 14) >= FIRST)
      .map(name => ({ name, sql: readFileSync(resolve(folder, name), 'utf8').replace(/--.*$/gm, '') }))
      .filter(({ sql }) => definesView.test(sql));
    expect(defining.length).toBeGreaterThan(0);
    expect(defining.filter(({ sql }) => !sql.includes('vehicle_observation_readable(o.id)')).map(({ name }) => name)).toEqual([]);
  });
});
