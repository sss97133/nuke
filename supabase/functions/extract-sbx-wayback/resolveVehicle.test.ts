// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';

// The function's module starts its server on load; the test only wants the resolver.
const serve = Deno.serve;
(Deno as any).serve = () => ({});
const { resolveVehicle } = await import('./index.ts');
(Deno as any).serve = serve;

const VIN = 'WP0AB0918FS120001', LIVE = '11111111-1111-4111-8111-111111111111', DEAD = '22222222-2222-4222-8222-222222222222';
const url = 'https://sbxcars.com/listing/1/1985-porsche-911';
const lot = { url, vin: VIN } as never;
const dead = { id: DEAD, vin: VIN, status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };

Deno.test({ name: 'a VIN only a deleted vehicle holds resolves to no vehicle', sanitizeOps: false, sanitizeResources: false, fn: async () => {
  assertEquals(await resolveVehicle(fakeVehicleDb([dead]).client, lot), null);
} });
Deno.test('a live vehicle with the VIN is the car', async () => {
  assertEquals(await resolveVehicle(fakeVehicleDb([{ id: LIVE, vin: VIN, status: null }]).client, lot), LIVE);
});
Deno.test('a listing whose own vehicle is deleted is refused and filed', async () => {
  const db = fakeVehicleDb([{ ...dead, discovery_url: url, listing_url: url }]);
  await assertRejects(() => resolveVehicle(db.client, lot), Error, 'identity refused');
  assertEquals(db.revisions()[0].p_detail, { reason: 'lot_on_deleted_vehicle', deleted_vehicle_id: DEAD });
});
