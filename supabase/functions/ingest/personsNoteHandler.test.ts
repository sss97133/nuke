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

let db = fakeVehicleDb([]), looks = 0, refused = 0, noteFails = false;
globalThis.fetch = vehicleRest(() => db, (req) => {
  const path = new URL(req.url).pathname;
  if (path === '/auth/v1/user') {
    if (++looks === refused) return Response.json({ message: 'try again' }, { status: 503 });
    const who = [ANN, BEN].find((id) => req.headers.get('authorization') === `Bearer ${login(id)}`);
    return who ? Response.json({ id: who, aud: 'authenticated', role: 'authenticated' }) : Response.json({ message: 'no user' }, { status: 401 });
  }
  if (path.startsWith('/auth/')) return Response.json({ keys: [] });
  if (path.startsWith('/functions/v1/')) return Response.json({ success: false, skipped: true, reason: 'not a vehicle listing' });
  throw new Error(`unexpected request ${req.method} ${req.url}`);
}) as typeof fetch;
const rest = globalThis.fetch;
globalThis.fetch = (async (input: any, init?: any) => {
  const req = new Request(input, init);
  return noteFails && req.method === 'POST' && req.url.includes('/rest/v1/vehicle_notes') ? Response.json({ message: 'refused' }, { status: 500 }) : await rest(req);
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

test('words a person gives as the car\'s description are marked as theirs; a page\'s are not', async () => {
  const says = (id: string) => { const car = db.vehicles.find((v) => v.id === id); return [car?.description ?? null, car?.description_source ?? null]; };
  const held = { id: CAR, year: 2002, make: 'Ford', model: 'Mustang', listing_url: URL1 };
  for (const [who, over, mark] of [[login(ANN), {}, 'user_input'], [key, {}, null], [key, { user_id: BEN }, null], [key, { user_id: BEN, url: undefined }, 'user_input']] as const) {
    db = fakeVehicleDb([]);
    const { vehicle_id } = await ingest(who, { description: AD, ...over });
    assertEquals(says(vehicle_id), [AD, mark], `a new car ${JSON.stringify(over)}`);
    if ('url' in over) continue;
    db = fakeVehicleDb([{ ...held }]);
    await ingest(who, { description: AD, ...over });
    assertEquals(says(CAR), [AD, mark], `a car without words ${JSON.stringify(over)}`);
  }
  db = fakeVehicleDb([{ ...held, description: 'The page said this.', description_source: 'source_imported' }]);
  await ingest(login(ANN), { description: AD });
  assertEquals(says(CAR), ['The page said this.', 'source_imported'], 'a car with words keeps them');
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

test('the key is the caller\'s own login; only the service key names somebody, on the call or on one item', async () => {
  const item = { url: URL1, year: 2002, make: 'Ford', model: 'Mustang', enrich: false, notes: NOTE };
  const calls: [string, Record<string, unknown>, string][] = [[login(ANN), { user_id: BEN }, ANN], [key, { user_id: BEN }, BEN],
    [login(ANN), { user_id: BEN, batch: [{ ...item, user_id: BEN }] }, ANN], [key, { batch: [{ ...item, user_id: BEN }] }, BEN], [key, { user_id: ANN, batch: [{ ...item, user_id: BEN }] }, BEN],
    [key, { user_id: ANN, batch: [item] }, ANN]];
  for (const [who, over, want] of calls) {
    db = fakeVehicleDb([]);
    await ingest(who, { notes: NOTE, ...over });
    assertEquals([notes().map((n) => n[1]), saves().map((d) => d[0]), elsewhere().includes(NOTE)], [[want], [want], false], JSON.stringify(over));
  }
});

test('when the login cannot be read again, nothing is written: not in another name, and not as the words of an ad', async () => {
  for (const over of [{}, { user_id: BEN }, { url: FB }]) {
    db = fakeVehicleDb([]);
    looks = 0;
    refused = 2; // The guard lets the login in, and the handler's own look at it fails.
    const r = await ingest(login(ANN), { notes: NOTE, ...over });
    refused = 0;
    assertEquals([looks, r.status, db.writes], [2, 'error', []], JSON.stringify(over));
  }
});

test('a page that is no listing does not refuse a car the person named in full; a feed and a bare link stay refused', async () => {
  const named = { url: FB, enrich: true, notes: NOTE }, bare = { ...named, text: '2002 Ford Mustang', year: undefined, make: undefined, model: undefined };
  db = fakeVehicleDb([]);
  const theirs = await ingest(login(ANN), named);
  assertEquals([theirs.status, theirs.note_kept, said(theirs.vehicle_id), elsewhere().includes(NOTE)], ['created', true, null, false]);
  for (const [who, over] of [[key, named], [login(ANN), bare]] as const) {
    db = fakeVehicleDb([]);
    assertEquals([(await ingest(who, over)).status, db.writes], ['rejected', []]);
  }
});

test('the answer says whether the note was stored', async () => {
  db = fakeVehicleDb([]);
  assertEquals((await ingest(login(ANN), { notes: NOTE })).note_kept, true);
  noteFails = true;
  db = fakeVehicleDb([]);
  assertEquals((await ingest(login(ANN), { notes: NOTE })).note_kept, false, 'the insert failed');
  noteFails = false;
  assertEquals((await ingest(login(ANN), { url: undefined, year: undefined, notes: NOTE })).note_kept, false, 'no car came of it');
  for (const [who, over] of [[login(ANN), {}], [login(ANN), { notes: '  ' }], [login(ANN), { notes: NOTE, preview: true }], [key, { notes: AD }]] as const) {
    db = fakeVehicleDb([]);
    assertEquals('note_kept' in await ingest(who, over), false, JSON.stringify(over));
  }
});
