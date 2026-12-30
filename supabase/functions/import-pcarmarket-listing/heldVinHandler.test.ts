// The real handler over an in-memory vehicles table, with the page given in the request: a lot whose VIN or whose own
// vehicle is deleted or merged.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { vehicleRest } from '../_shared/fakeVehicleRest.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_pcarmarket_held_vin_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));

const VIN = '1ABCD12E3FG100001', DEAD = '22222222-2222-4222-8222-222222222222', LIVE = '11111111-1111-4111-8111-111111111111';
// The importer stores the URL without its www.
const url = 'https://pcarmarket.com/auction/1996-porsche-911-turbo-4';
const html = '<title>1996 Porsche 911 Turbo — Sold | PCARMARKET</title><p data-slot="text">$127,000</p><h2>Car Details</h2><dl>'
  + [['Year', '1996'], ['Make', 'Porsche'], ['Model', '911 Turbo'], ['VIN', VIN], ['Mileage Shown', '37,300 mi']].map(([k, v]) => `<div><dt>${k}</dt><dd>${v}</dd></div>`).join('') + '</dl>';
const car = (id: string, over: Record<string, unknown> = {}) => ({ id, year: 1996, make: 'Porsche', model: '911 Turbo', ...over });
const gone = { status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };

let db = fakeVehicleDb([]);
globalThis.fetch = vehicleRest(() => db, (req) => {
  if (new URL(req.url).pathname.startsWith('/auth/')) return Response.json({ message: 'no user' }, { status: 401 });
  throw new Error(`unexpected request ${req.method} ${req.url}`);
}) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;

async function read() {
  const res = await handler(new Request(`${base}/functions/v1/import-pcarmarket-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, html }) }));
  return { status: res.status, body: await res.json() };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const reasons = () => [...new Set(db.revisions().map((r) => r.p_detail.reason))];

test('a VIN only a deleted vehicle holds: the lot makes its own car without it, and the second read lands on that car', async () => {
  db = fakeVehicleDb([car(DEAD, { vin: VIN, ...gone })]);
  const first = await read();
  const own = db.vehicles.find((v) => v.id !== DEAD)!;
  assertEquals([first.status, own?.vin, own?.discovery_url], [200, null, url], JSON.stringify(first.body));
  own.mileage = null;
  const second = await read();
  assertEquals([second.status, db.vehicles.length, own.mileage, own.vin], [200, 2, 37300, null], JSON.stringify(second.body));
  assertEquals([db.touching(DEAD), reasons()], [[], ['vin_held_by_deleted_vehicle']]);
});

test('a lot whose own vehicle is deleted is refused with 409 and filed; nothing is written', async () => {
  db = fakeVehicleDb([car(DEAD, { discovery_url: url, ...gone })]);
  const r = await read();
  assertEquals([r.status, r.body.refused, r.body.vehicle_id, db.writes, reasons()], [409, 'lot_on_deleted_vehicle', DEAD, [], ['lot_on_deleted_vehicle']]);
});

test('a lot on a merged vehicle writes to its keeper', async () => {
  db = fakeVehicleDb([car(DEAD, { discovery_url: url, status: 'merged', merged_into_vehicle_id: LIVE }), car(LIVE)], { terminals: { [DEAD]: LIVE } });
  const r = await read();
  assertEquals([r.status, db.vehicles.length, db.vehicles[1].mileage, db.touching(DEAD)], [200, 2, 37300, []], JSON.stringify(r.body));
});

// An open lot: the live board's row has the listing_url, no VIN and no discovery_url.
const boardMeta = { bid_count: 7, last_sync: '2099-01-01T00:00:00Z', currency: 'USD' };
const board = (over: Record<string, unknown> = {}) => car(LIVE, { listing_url: url, vin: null, discovery_url: null, sale_status: 'auction_live',
  auction_status: 'active', high_bid: 27000, auction_end_date: '2099-01-03T18:20:00.000Z', primary_image_url: 'https://assets.basta.app/images/0',
  origin_metadata: boardMeta, ...over });
const openHtml = html.replace('— Sold |', '|').replace('<p data-slot="text">$127,000</p>', '');
async function readOpen() {
  const res = await handler(new Request(`${base}/functions/v1/import-pcarmarket-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, html: openHtml }) }));
  return { status: res.status, body: await res.json() };
}

test("an open lot lands on the board's row: identity filled, the board's bid, close and clock kept", async () => {
  db = fakeVehicleDb([board()]);
  const r = await readOpen();
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.vehicle_id, db.vehicles.length, db.refused], [200, LIVE, 1, []], JSON.stringify(r.body));
  assertEquals([v.vin, v.mileage, v.discovery_url], [VIN, 37300, url]);
  assertEquals([v.sale_status, v.auction_status, v.high_bid, v.auction_end_date], ['auction_live', 'active', 27000, '2099-01-03T18:20:00.000Z']);
  assertEquals([v.origin_metadata.bid_count, v.origin_metadata.last_sync, v.origin_metadata.sold_status, v.origin_metadata.pcarmarket_url], [7, boardMeta.last_sync, undefined, url]);
});

test('an open lot whose VIN another live car holds: its own row is written without the number, the pair is filed, the other car is untouched', async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  db = fakeVehicleDb([board(), car(OTHER, { vin: VIN })]);
  const r = await readOpen();
  assertEquals([r.status, r.body.vehicle_id, r.body.vin_held_by_vehicle_id, db.vehicles[0].vin, db.vehicles[0].mileage], [200, LIVE, OTHER, null, 37300], JSON.stringify(r.body));
  assertEquals([db.touching(OTHER), reasons(), db.revisions().map((x) => x.p_vehicle_id)], [[], ['vin_held_by_another_vehicle'], [LIVE]]);
  assertEquals(db.writes.filter((w) => ['vehicle_events', 'auction_events'].includes(w.table)), []);
});

test('a different car at the same address is still refused', async () => {
  db = fakeVehicleDb([board({ make: 'Datsun', model: '260Z', year: 1974 })]);
  const r = await readOpen();
  assertEquals([r.status, r.body.refused, db.vehicles[0].mileage], [409, 'different_car', undefined]);
});
