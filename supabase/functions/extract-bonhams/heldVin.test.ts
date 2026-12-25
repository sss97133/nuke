// The lot that was retried forever: its live vehicle has no VIN, and only a deleted vehicle holds the number. The update trips
// enforce_vin_uniqueness; the lot must land on the live car without the vin column, never move to the deleted holder.
import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { type ExtractionResult, saveVehicle } from './index.ts';

const URL_ = 'https://www.bonhams.com/auction/24810/lot/203/1984-chevrolet-corvette/';
const VIN = '1G1YY0788E5100001';
const LIVE = '11111111-1111-4111-8111-111111111111', DEAD = '22222222-2222-4222-8222-222222222222';
const DELETED_AT = '2026-03-10T00:00:00Z';
const lot = () => ({
  url: URL_, title: '1984 Chevrolet Corvette', year: 1984, make: 'Chevrolet', model: 'Corvette', vin: VIN, chassis_number: null, mileage: null,
  engine: null, transmission: null, exterior_color: null, interior_color: null, body_style: null, description: 'A Corvette offered from a private collection.',
  sale_price: null, price_currency: 'USD', auction_status: 'unsold', lot_number: '203', sale_id: '24810', sale_name: null, sale_date: null,
  sale_location: null, estimate_low: null, estimate_high: null, estimate_currency: null, image_urls: [], fetch_source: 'test', cost_cents: 0, event_key: '24810-203',
} as ExtractionResult);
const liveCar = () => ({ id: LIVE, year: 1984, make: 'Chevrolet', model: 'Corvette', vin: null, status: 'active', deleted_at: null, discovery_url: URL_ });
const deadCar = (more = {}) => ({ id: DEAD, year: 1984, make: 'Chevrolet', model: 'Corvette', vin: VIN, status: 'inactive', deleted_at: DELETED_AT, ...more });
// As in production: both vehicles carry an episode of the same lot, under the same key.
const episode = (id: string) => ({ id: `episode-${id}`, vehicle_id: id, source_url: URL_, source_platform: 'bonhams', source_listing_id: '24810-203', event_type: 'auction', event_status: 'unsold', metadata: null });

for (const fast of [true, false]) {
  const mode = fast ? 'fast' : 'page';
  const opts = { fast, method: 'test' };

  Deno.test({ name: `${mode}: the lot stays on its live car, the VIN is withheld and filed`, sanitizeOps: false, sanitizeResources: false, fn: async () => {
    const db = fakeVehicleDb([liveCar(), deadCar()], { events: [episode(DEAD), episode(LIVE)] });
    const r = await saveVehicle(db.client, lot(), undefined, opts);
    await new Promise((ok) => setTimeout(ok, 250));
    assertEquals([r.vehicleId, r.action], [LIVE, 'updated']);
    const update = db.writes.find((w) => w.table === 'vehicles' && w.id === LIVE)!;
    assert(update && !('vin' in update.values));
    assertEquals(db.touching(DEAD), []);
    const events = db.writes.filter((w) => w.table === 'vehicle_events');
    assert(events.length > 0 && events.every((w) => w.id === `episode-${LIVE}`), JSON.stringify(events.map((w) => [w.op, w.id])));
    assertEquals(db.refused.map((w) => [w.table, w.id, w.values.vin]), [['vehicles', LIVE, VIN]], 'the VIN is tried once, never again by gap-fill');
    assert(db.vehicles.every((v) => v.id === DEAD || v.vin == null), 'the VIN reached a live row');
    const evidence = db.writes.filter((w) => w.table === 'field_evidence').flatMap((w) => w.values);
    const said = evidence.filter((e: any) => e.field_name === 'vin');
    assertEquals(said.map((e: any) => [e.vehicle_id, e.proposed_value]), [[LIVE, VIN]], 'the lot said this VIN of the live car');
    const obs = db.writes.filter((w) => w.table === 'vehicle_observations');
    assertEquals(obs.map((w) => [w.values.vehicle_id, w.values.structured_data.vin]), [[LIVE, VIN]]);
    const rev = db.revisions();
    assertEquals(rev.length, 1);
    assertEquals([rev[0].p_vehicle_id, rev[0].p_detail], [LIVE, { reason: 'vin_held_by_deleted_vehicle', vin: VIN, vin_held_by_vehicle_id: DEAD }]);
  } });

  Deno.test({ name: `${mode}: with no live car, a new one is made without the VIN`, sanitizeOps: false, sanitizeResources: false, fn: async () => {
    const db = fakeVehicleDb([deadCar()]);
    const r = await saveVehicle(db.client, lot(), undefined, opts);
    await new Promise((ok) => setTimeout(ok, 250));
    assertEquals(r.action, 'created');
    assert(r.vehicleId && r.vehicleId !== DEAD);
    assertEquals(db.vehicles.find((v) => v.id === r.vehicleId)?.vin, null);
    assertEquals(db.touching(DEAD), []);
    assertEquals(db.revisions()[0].p_vehicle_id, r.vehicleId);
  } });

  Deno.test({ name: `${mode}: a lot whose own vehicle is deleted is refused and filed, nothing written`, sanitizeOps: false, sanitizeResources: false, fn: async () => {
    const db = fakeVehicleDb([deadCar({ discovery_url: URL_ })]);
    const r = await saveVehicle(db.client, lot(), undefined, opts);
    assertEquals([r.vehicleId, r.action], [null, 'refused']);
    assertEquals(db.writes, []);
    assertEquals(db.revisions()[0].p_detail, { reason: 'lot_on_deleted_vehicle', deleted_vehicle_id: DEAD });
  } });
}

Deno.test({ name: 'fast: a live holder still takes the lot', sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const db = fakeVehicleDb([liveCar(), deadCar({ deleted_at: null, status: 'active' })], { events: [episode(LIVE)] });
  const r = await saveVehicle(db.client, lot(), undefined, { fast: true, method: 'test' });
  assertEquals([r.vehicleId, r.action], [DEAD, 'linked_by_vin']);
} });
