// A VIN only a deleted vehicle holds: the insert used to throw on enforce_vin_uniqueness, or the lot joined the deleted row.
import { assert, assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { type GoodingExtracted, saveToDatabase } from './index.ts';

const VIN = 'WP0AB0918FS120001', DEAD = '22222222-2222-4222-8222-222222222222';
const lot = {
  url: 'https://www.goodingco.com/lot/1985-porsche-911-carrera', slug: '1985-porsche-911-carrera', title: '1985 Porsche 911 Carrera', year: 1985, make: 'Porsche',
  model: '911 Carrera', series: null, trim: null, body_style: null, vin: VIN, chassis: VIN, coachwork: null, lot_number: 1, auction_name: null,
  auction_date: null, auction_location: null, auction_calendar_position: null, event_dates: { ended_at: null, sold_at: null, basis: 'none', session_days: [] },
  currency: 'USD', estimate_low: null, estimate_high: null, sale_price: null, has_reserve: true, status: 'unsold', highlights: [], specifications: [],
  description: null, vehicle_type: null, saleroom_addendum: null, engine_number: null, description_sections: [], engine_size: null, transmission: null,
  mileage: null, image_urls: [], online_bidding_available: false, auction_mobility_id: null,
} as unknown as GoodingExtracted;
const dead = { id: DEAD, year: 1985, make: 'Porsche', model: '911 Carrera', vin: VIN, status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };

Deno.test({ name: 'the lot gets its own vehicle without the VIN, and the pair is filed', sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const db = fakeVehicleDb([{ ...dead }]);
  const r = await saveToDatabase(db.client, lot, { skipImages: true });
  assert(r.is_new && r.vehicle_id !== DEAD);
  assertEquals(db.vehicles.find((v) => v.id === r.vehicle_id)?.vin, null);
  assertEquals(db.touching(DEAD), []);
  assertEquals(db.revisions().map((x) => [x.p_vehicle_id, x.p_detail.vin_held_by_vehicle_id]), [[r.vehicle_id, DEAD]]);
} });

Deno.test({ name: 'a lot whose own vehicle is deleted is refused and filed, nothing written', sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const db = fakeVehicleDb([{ ...dead, discovery_url: lot.url }]);
  await assertRejects(() => saveToDatabase(db.client, lot, { skipImages: true }), Error, 'identity refused');
  assertEquals(db.writes, []);
  assertEquals(db.revisions()[0].p_detail, { reason: 'lot_on_deleted_vehicle', deleted_vehicle_id: DEAD });
} });
