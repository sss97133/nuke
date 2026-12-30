// The real ingest handler over an in-memory database: what a signed-in person writes about a car lands on their own keyed note
// (vehicle_notes, read by that account alone), and never as the listing's text or the car's public description.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { vehicleRest } from '../_shared/fakeVehicleRest.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_ingest_persons_note_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));

const ANN = 'aaaaaaaa-0000-4000-8000-000000000001', BEN = 'bbbbbbbb-0000-4000-8000-000000000001', CAR = '11111111-1111-4111-8111-111111111111';
const URL1 = 'https://example-dealer.com/listing/2002-ford-mustang-1', FB = 'https://www.facebook.com/marketplace/item/123456789012345/';
const AD = 'Clean car, new tires.', NOTE = 'my friend knows the seller, ask 8';
const b64 = (v: unknown) => btoa(JSON.stringify(v)).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
const login = (sub: string) => `${b64({ alg: 'ES256', kid: 'fixture' })}.${b64({ role: 'authenticated', sub, exp: 4102444800 })}.c2ln`;

let db = fakeVehicleDb([]), looks = 0, refused = 0;
globalThis.fetch = vehicleRest(() => db, (req) => {
  const path = new URL(req.url).pathname;
  if (path === '/auth/v1/user') {
    if (++looks === refused) return Response.json({ message: 'try again' }, { status: 503 });
    const who = [ANN, BEN].find((id) => req.headers.get('authorization') === `Bearer ${login(id)}`);
    return who ? Response.json({ id: who, aud: 'authenticated', role: 'authenticated' }) : Response.json({ message: 'no user' }, { status: 401 });
  }
  if (path.startsWith('/auth/')) return Response.json({ keys: [] });
  throw new Error(`unexpected request ${req.method} ${req.url}`);
}) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;

async function ingest(token: string, over: Record<string, unknown> = {}) {
  const res = await handler(new Request(`${base}/functions/v1/ingest`, { method: 'POST',
    headers: { Authorization: `Bearer ${token}`, apikey: token, 'Content-Type': 'application/json' },
    body: JSON.stringify({ url: URL1, year: 2002, make: 'Ford', model: 'Mustang', enrich: false, ...over }) }));
  return await res.json();
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const wrote = (table: string) => db.writes.filter((w) => w.table === table).flatMap((w) => w.values);
const notes = () => wrote('vehicle_notes').map((n: any) => [n.vehicle_id, n.user_id, n.source, n.note]);
const saves = () => wrote('user_vehicle_discoveries').map((d: any) => [d.user_id, d.notes]);
const said = (id: string) => db.vehicles.find((v) => v.id === id)?.description ?? null;
/** Every value written anywhere but on the person's own two tables. */
const elsewhere = () => JSON.stringify(db.writes.filter((w) => !['vehicle_notes', 'user_vehicle_discoveries'].includes(w.table)));

test('a person adds a car and types a note: it is their keyed note, and the car says nothing', async () => {
  db = fakeVehicleDb([]);
  const { status, vehicle_id } = await ingest(login(ANN), { notes: ` ${NOTE}\n` });
  assertEquals([status, said(vehicle_id)], ['created', null]);
  assertEquals([notes(), saves()], [[[vehicle_id, ANN, 'vehicles.notes', NOTE]], [[ANN, ` ${NOTE}\n`]]]);
  assertEquals(elsewhere().includes(NOTE), false, elsewhere());
});

test('the ad keeps its own words beside the note', async () => {
  db = fakeVehicleDb([]);
  const { vehicle_id } = await ingest(login(ANN), { description: AD, notes: NOTE });
  assertEquals([said(vehicle_id), notes().map((n) => n[3])], [AD, [NOTE]]);
});

test('a Marketplace link: the note is not the listing row\'s text either', async () => {
  db = fakeVehicleDb([]);
  await ingest(login(ANN), { url: FB, notes: NOTE });
  assertEquals([wrote('marketplace_listings').map((l: any) => l.description), notes().length], [[null], 1]);
  assertEquals(elsewhere().includes(NOTE), false, elsewhere());
});

test('a car that is already here takes the note under the person\'s key, once', async () => {
  const car = { id: CAR, year: 2002, make: 'Ford', model: 'Mustang', listing_url: URL1 };
  db = fakeVehicleDb([{ ...car }]);
  assertEquals((await ingest(login(ANN), { notes: NOTE })).status, 'matched');
  assertEquals([notes(), said(CAR)], [[[CAR, ANN, 'vehicles.notes', NOTE]], null]);
  db = fakeVehicleDb([{ ...car }], { rows: { vehicle_notes: [{ vehicle_id: CAR, user_id: ANN, source: 'vehicles.notes', note: NOTE }] } });
  await ingest(login(ANN), { notes: NOTE });
  assertEquals(notes(), [], 'the same note again');
  await ingest(login(BEN), { notes: NOTE });
  assertEquals(notes().map((n) => n[1]), [BEN], 'another person who writes the same has their own');
});

test('the same link added again keeps a new note; a preview writes nothing', async () => {
  const held = { rows: { user_vehicle_discoveries: [{ id: 'd1', user_id: ANN, vehicle_id: CAR, source_url: URL1 }] } };
  db = fakeVehicleDb([{ id: CAR, listing_url: URL1 }], held);
  assertEquals((await ingest(login(ANN), { notes: NOTE })).status, 'duplicate');
  assertEquals(notes(), [[CAR, ANN, 'vehicles.notes', NOTE]]);
  db = fakeVehicleDb([{ id: CAR, listing_url: URL1 }], held);
  await ingest(login(ANN), { notes: NOTE, preview: true });
  await ingest(login(BEN), { notes: NOTE, preview: true });
  assertEquals(db.writes, []);
});

test('a feed with no person behind it still gives the listing\'s text in notes', async () => {
  db = fakeVehicleDb([]);
  const { vehicle_id } = await ingest(key, { notes: AD });
  assertEquals([said(vehicle_id), notes(), saves()], [AD, [], []]);
});

test('the key is the caller\'s own login; only the service key names somebody', async () => {
  for (const [who, over, want] of [[login(ANN), { user_id: BEN }, ANN], [key, { user_id: BEN }, BEN]] as const) {
    db = fakeVehicleDb([]);
    await ingest(who, { notes: NOTE, ...over });
    assertEquals([notes().map((n) => n[1]), saves().map((d) => d[0])], [[want], [want]]);
  }
  // The guard lets the login in, and the handler's own look at it (the second) fails.
  db = fakeVehicleDb([]);
  looks = 0;
  refused = 2;
  await ingest(login(ANN), { notes: NOTE, user_id: BEN });
  refused = 0;
  assertEquals([notes().map((n) => n[1]), saves().map((d) => d[0])], [[ANN], [ANN]], 'never the name in the body');
});
