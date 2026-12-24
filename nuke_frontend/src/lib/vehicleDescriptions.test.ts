import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { beforeEach, expect, it, vi } from 'vitest';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('./supabase', () => ({ supabase: { rpc } }));
import { readVehicleDescription, readVehicleDescriptions } from './vehicleDescriptions';

beforeEach(() => { rpc.mockReset(); });

it('reads in batches of 100 and keys rows by vehicle', async () => {
  rpc.mockImplementation(async (_name, { p_vehicle_ids }) => ({
    data: p_vehicle_ids.map((id: string) => ({ vehicle_id: id, description: `text ${id}` })), error: null,
  }));
  const ids = Array.from({ length: 101 }, (_, i) => `v${i}`);
  const rows = await readVehicleDescriptions(ids);
  expect(rpc.mock.calls.map(([name, args]) => [name, args.p_vehicle_ids.length]))
    .toEqual([['vehicle_descriptions_read', 100], ['vehicle_descriptions_read', 1]]);
  expect(rows.get('v100')?.description).toBe('text v100');
});

it('asks nothing for no vehicles', async () => {
  expect((await readVehicleDescriptions([])).size).toBe(0);
  expect(rpc).not.toHaveBeenCalled();
});

it('throws for a list and answers null for one optional description', async () => {
  rpc.mockResolvedValue({ data: null, error: { message: 'denied' } });
  vi.spyOn(console, 'warn').mockImplementation(() => {});
  await expect(readVehicleDescriptions(['v1'])).rejects.toMatchObject({ message: 'denied' });
  expect(await readVehicleDescription('v1')).toBeNull();
});

it('stops waiting for one optional description after waitMs, and reads through the client it is given', async () => {
  vi.useFakeTimers();
  try {
    const client = { rpc: vi.fn(() => new Promise(() => {})) };
    const pending = readVehicleDescription('v1', { client: client as any, waitMs: 2000 });
    await vi.advanceTimersByTimeAsync(2000);
    expect(await pending).toBeNull();
    expect(client.rpc).toHaveBeenCalledOnce();
    expect(rpc).not.toHaveBeenCalled();
    expect(vi.getTimerCount()).toBe(0);
  } finally { vi.useRealTimers(); }
});

it('no browser code selects vehicles.description', () => {
  const src = join(__dirname, '..');
  const offenders: string[] = [];
  for (const file of readdirSync(src, { recursive: true }) as string[]) {
    if (!/\.tsx?$/.test(file) || /\.test\.tsx?$/.test(file)) continue;
    const code = readFileSync(join(src, file), 'utf8');
    for (const m of code.matchAll(/\.from\(\s*['"`]vehicles['"`]\s*\)\s*\.select\(/g)) {
      // Columns of the select itself: an embedded table, such as timeline_events ( description ), has its own.
      let columns = '';
      for (let i = m.index + m[0].length, depth = 1; i < code.length; i++) {
        if (code[i] === '(') depth++;
        else if (code[i] === ')' && --depth === 0) break;
        else if (depth === 1) columns += code[i];
      }
      if (/(?<!\w)description(?!\w)/.test(columns)) offenders.push(file);
    }
  }
  expect(offenders).toEqual([]);
});
