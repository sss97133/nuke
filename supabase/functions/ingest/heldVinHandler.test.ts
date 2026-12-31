// The real ingest handler over an in-memory vehicles table: which vehicle a listing lands on when its VIN or its own
// vehicle is deleted or merged. Every call is made with caller-given fields (enrich: false), so no page is fetched.
// deno-lint-ignore-file no-explicit-any
import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { vehicleRest } from '../_shared/fakeVehicleRest.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_ingest_held_vin_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));

const VIN = '1FAFP42X62F212138', DEAD = '00000000-0000-4000-8000-00000000dead', LIVE = '11111111-1111-4111-8111-111111111111';
const KEEPER = '22222222-2222-4222-8222-222222222222', URL1 = 'https://example-dealer.com/listing/2002-ford-mustang-1';
const gone = { deleted_at: '2026-03-10T00:00:00Z' };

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

async function ingest(over: Record<string, unknown> = {}) {
  const res = await handler(new Request(`${base}/functions/v1/ingest`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' },
    body: JSON.stringify({ url: URL1, year: 2002, make: 'Ford', model: 'Mustang', vin: VIN, enrich: false, ...over }) }));
  return { status: res.status, body: await res.json() };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const car = (id: string, over: Record<string, unknown> = {}) => ({ id, year: 2002, make: 'Ford', model: 'Mustang', ...over });
const reasons = () => db.revisions().map((r) => r.p_detail.reason);

test('a VIN only a deleted vehicle holds: the listing makes its own car, and the next read finds it and still fills it', async () => {
  db = fakeVehicleDb([car(DEAD, { vin: VIN, ...gone })]);
  const first = await ingest();
  assertEquals([first.status, first.body.status], [200, 'created'], JSON.stringify(first.body));
  const own = db.vehicles.find((v) => v.id === first.body.vehicle_id)!;
  assertEquals([own.vin, own.listing_url], [undefined, URL1]);
  assertEquals(reasons(), ['vin_held_by_deleted_vehicle']);
  const second = await ingest({ mileage: 41000 });
  assertEquals([second.body.status, second.body.vehicle_id], ['matched', own.id], JSON.stringify(second.body));
  assertEquals([own.mileage, own.vin], [41000, undefined], 'the held VIN does not cost the other fields');
  assertEquals(db.vehicles.length, 2);
  assertEquals(db.touching(DEAD), []);
});

test('the withheld VIN stays on the new car as cited evidence', async () => {
  db = fakeVehicleDb([car(DEAD, { vin: VIN, ...gone })]);
  const { body } = await ingest();
  const evidence = db.writes.filter((w) => w.table === 'field_evidence').flatMap((w) => w.values);
  assert(evidence.some((e: any) => e.field_name === 'vin' && e.proposed_value === VIN && e.vehicle_id === body.vehicle_id), JSON.stringify(evidence));
});

test('a merged VIN holder answers with its live keeper', async () => {
  db = fakeVehicleDb([car(DEAD, { vin: VIN, status: 'merged', merged_into_vehicle_id: KEEPER, ...gone }), car(KEEPER)], { terminals: { [DEAD]: KEEPER } });
  const { body } = await ingest();
  assertEquals([body.status, body.vehicle_id], ['matched', KEEPER], JSON.stringify(body));
  assertEquals(db.touching(DEAD), []);
});

test('a live vehicle wins over a deleted one with the same VIN', async () => {
  db = fakeVehicleDb([car(DEAD, { vin: VIN, ...gone }), car(LIVE, { vin: VIN })]);
  const { body } = await ingest();
  assertEquals([body.status, body.vehicle_id], ['matched', LIVE]);
});

for (const [where, opts, row] of [
  ['listing_url', {}, { listing_url: URL1 }],
  ['an event', { events: [{ vehicle_id: DEAD, source_url: URL1 }] }, {}],
  ['a marketplace row', { rows: { marketplace_listings: [{ vehicle_id: DEAD, url: URL1 }] } }, {}],
] as const) {
  test(`the listing's own vehicle, found by ${where}, is deleted: refused and filed, nothing written or created`, async () => {
    db = fakeVehicleDb([car(DEAD, { ...row, ...gone })], opts as any);
    const { status, body } = await ingest({ vin: undefined });
    assertEquals([status, body.status], [200, 'rejected'], JSON.stringify(body));
    assert(/^identity refused/.test(body.reason), body.reason);
    assertEquals([db.vehicles.length, db.touching(DEAD), reasons()], [1, [], ['lot_on_deleted_vehicle']]);
  });
}

test('an event on a deleted vehicle does not hide the live car that has the listing', async () => {
  db = fakeVehicleDb([car(DEAD, gone), car(LIVE, { listing_url: URL1 })], { events: [{ vehicle_id: DEAD, source_url: URL1 }] });
  const { body } = await ingest({ vin: undefined });
  assertEquals([body.status, body.vehicle_id], ['matched', LIVE], JSON.stringify(body));
  assertEquals([db.touching(DEAD), reasons()], [[], []]);
});

test('a failed vehicle read is an error, never a new vehicle', async () => {
  db = fakeVehicleDb([car(LIVE, { vin: VIN })], { failRead: 'canceling statement due to statement timeout' });
  const { status, body } = await ingest();
  assertEquals([status, body.status, db.vehicles.length], [500, 'error', 1], JSON.stringify(body));
});

test('the state of the vehicle a listing maps to cannot be read: an error, never a new vehicle', async () => {
  db = fakeVehicleDb([car(LIVE)], { events: [{ vehicle_id: LIVE, source_url: URL1 }], failRead: 'canceling statement due to statement timeout' });
  const { status, body } = await ingest({ vin: undefined });
  assertEquals([status, body.status, db.vehicles.length], [500, 'error', 1], JSON.stringify(body));
});

test('a Facebook save of a car that exists sends no empty auction status; a sold one still ends it', async () => {
  const save = { _source: 'facebook_saved', url: 'https://www.facebook.com/marketplace/item/1234567890123456/' };
  for (const [over, status] of [[{}, 'active'], [{ sold: true }, 'ended']] as const) {
    db = fakeVehicleDb([car(LIVE, { vin: VIN, auction_status: 'active' })]);
    const { body } = await ingest({ ...save, ...over });
    const sent = db.writes.filter((w) => w.table === 'vehicles').map((w) => w.values as Record<string, unknown>);
    assertEquals([body.vehicle_id, db.vehicles[0].auction_status], [LIVE, status], JSON.stringify(body));
    assert(sent.some((v) => 'is_for_sale' in v) && !sent.some((v) => v.auction_status === null), JSON.stringify(sent));
  }
});

test('a Facebook save keeps where a held car came from and its status, fills what is empty, and sets all three on a new car', async () => {
  const save = { _source: 'facebook_saved', url: 'https://www.facebook.com/marketplace/item/1234567890123456/' };
  const origin = () => { const v = db.vehicles[0]; return [v.status, v.source, v.discovery_source]; };
  for (const sold of [false, true]) {
    db = fakeVehicleDb([car(LIVE, { vin: VIN, status: 'active', source: 'bat_import', discovery_source: 'bringatrailer' })]);
    const r = await ingest({ ...save, sold });
    assertEquals([r.body.vehicle_id, origin()], [LIVE, ['active', 'bat_import', 'bringatrailer']], JSON.stringify(r.body));
    assertEquals([db.vehicles[0].is_for_sale, db.writes.some((w) => w.table === 'vehicle_observations')], [!sold, true]);
  }
  db = fakeVehicleDb([car(LIVE, { vin: VIN, status: 'active', source: null, discovery_source: 'bringatrailer' })]);
  await ingest(save);
  assertEquals(origin(), ['active', 'facebook-saved', 'bringatrailer']);
  db = fakeVehicleDb([]);
  await ingest(save);
  assertEquals(origin(), ['discovered', 'facebook-saved', 'facebook-saved']);
});
