// saveToDatabase over an in-memory vehicles table: a lot whose VIN or whose own vehicle is deleted or merged.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { saveToDatabase } from './index.ts';

const VIN = '1ABCD12E3FG100001', DEAD = '22222222-2222-4222-8222-222222222222', LIVE = '11111111-1111-4111-8111-111111111111';
const url = 'https://www.broadarrowauctions.com/vehicles/am25_101/1993-chevrolet-corvette';
const lot = (over: Record<string, unknown> = {}) => ({ url, year: 1993, make: 'Chevrolet', model: 'Corvette', vin: VIN, auction_status: 'upcoming', image_urls: [], ...over }) as any;
const dead = (over: Record<string, unknown> = {}) => ({ id: DEAD, year: 1993, make: 'Chevrolet', model: 'Corvette', status: 'inactive', deleted_at: '2026-03-10T00:00:00Z', ...over });
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const reasons = (db: ReturnType<typeof fakeVehicleDb>) => db.revisions().map((r) => r.p_detail.reason);

test('a VIN only a deleted vehicle holds: the lot makes its own car without it, and the second read lands on that car', async () => {
  const db = fakeVehicleDb([dead({ vin: VIN })]);
  const first = await saveToDatabase(db.client, lot());
  const own = db.vehicles.find((v) => v.id === first.vehicle_id)!;
  assertEquals([first.is_new, own.vin, own.discovery_url], [true, null, url]);
  const second = await saveToDatabase(db.client, lot({ mileage: 41000 }));
  assertEquals([second.is_new, second.vehicle_id, own.mileage, own.vin], [false, own.id, 41000, null]);
  assertEquals([db.vehicles.length, db.touching(DEAD), [...new Set(reasons(db))]], [2, [], ['vin_held_by_deleted_vehicle']]);
});

test('a lot whose own vehicle is deleted is refused and filed; nothing is written', async () => {
  const db = fakeVehicleDb([dead({ discovery_url: url })]);
  await assertRejects(() => saveToDatabase(db.client, lot()), Error, 'is deleted');
  assertEquals([db.writes, reasons(db)], [[], ['lot_on_deleted_vehicle']]);
});

test('a lot on a merged vehicle writes to its keeper', async () => {
  const db = fakeVehicleDb([dead({ discovery_url: url, status: 'merged', merged_into_vehicle_id: LIVE }), { id: LIVE, year: 1993, make: 'Chevrolet', model: 'Corvette' }], { terminals: { [DEAD]: LIVE } });
  const r = await saveToDatabase(db.client, lot({ mileage: 41000 }));
  assertEquals([r.vehicle_id, r.is_new, db.vehicles[1].mileage, db.touching(DEAD)], [LIVE, false, 41000, []]);
});
