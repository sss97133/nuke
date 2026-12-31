// The real handler over an in-memory vehicles table: a Hagerty lot whose number under 17 characters is on another live vehicle.
// The first pair is two real cars of 2026-12-24 that share one state-issued number.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertMatch } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { vehicleRest } from '../_shared/fakeVehicleRest.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_hagerty_short_number_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));

const HOLDER = '11111111-1111-4111-8111-111111111111';
const url = 'https://www.hagerty.com/marketplace/auction/1932-Ford-Highboy-Roadster/AbCdEfGhIjKlMnOpQrStUv';
let page: Record<string, unknown> = {};
let db = fakeVehicleDb([]);
let lastSyncError: string | null = null, asked: string[] = [];
const rest = vehicleRest(() => db, (req) => {
  const at = new URL(req.url);
  if (at.hostname === 'www.hagerty.com') {
    asked.push(req.headers.get('user-agent') ?? '');
    const data = { props: { pageProps: { auction: { id: 'AbCdEfGhIjKlMnOpQrStUv', status: 'ENDED', auctionItems: [page] } } } };
    return new Response(`<html><body>${'<p>Lot page</p>'.repeat(300)}<script id="__NEXT_DATA__" type="application/json">${JSON.stringify(data)}</script></body></html>`, { headers: { 'content-type': 'text/html' } });
  }
  if (at.pathname.startsWith('/auth/')) return Response.json({ message: 'no user' }, { status: 401 });
  return Response.json({});
}) as typeof fetch;
globalThis.fetch = ((input: any, init?: any) => {
  const at = new URL(typeof input === 'string' ? input : input.url ?? input);
  return at.pathname === '/rest/v1/live_auction_sources' ? Promise.resolve(Response.json({ id: HOLDER, last_sync_error: lastSyncError })) : rest(input, init);
}) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;

async function read(lot: Record<string, unknown>, cars: Record<string, unknown>[]) {
  page = lot;
  db = fakeVehicleDb(cars.map((c) => ({ id: HOLDER, status: 'active', ...c })));
  const before = JSON.stringify(db.vehicles);
  const res = await handler(new Request(`${base}/functions/v1/extract-hagerty-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, save_to_db: true }) }));
  const body = await res.json();
  assertEquals(JSON.stringify(db.vehicles), before, 'no vehicle row is made or changed');
  return { status: res.status, body, text: JSON.stringify(body), filed: db.revisions().map((r) => [r.p_vehicle_id, r.p_detail.vin_held_by_vehicle_id, r.p_next_action, r.p_detail.reason]) };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const FILED = [[null, HOLDER, 'relink', 'different_car']], PAIR = [[null, HOLDER, 'relink', 'vin_on_another_vehicle']];

test('two 1932 Fords with one number are two cars: refused and filed', async () => {
  const r = await read({ year: '1932', make: 'Ford', model: 'Highboy Roadster', vin: 'NCS93689' }, [{ year: 1932, make: 'Ford', model: '3 Window Coupe Custom', vin: 'NCS93689' }]);
  assertEquals([r.status, r.filed, db.touching(HOLDER)], [500, FILED, []], r.text);
  assertMatch(r.text, /identity refused/);
});

test('the same car listed again is resolved to its vehicle, nothing is written to it, and the pair is filed', async () => {
  const r = await read({ year: '1967', make: 'Chevrolet', model: 'Chevelle Malibu', vin: '136177B176' }, [{ year: 1967, make: 'Chevrolet', model: 'Chevelle Malibu', vin: '136177B176' }]);
  assertEquals([r.status, r.filed], [200, PAIR], r.text);
  assertMatch(r.text, new RegExp(HOLDER));
});

test('a year two apart is refused and filed', async () => {
  const r = await read({ year: '1969', make: 'Rolls-Royce', model: 'Silver Shadow', vin: 'LRE25609' }, [{ year: 1976, make: 'Rolls-Royce', model: 'Silver Shadow II', vin: 'LRE25609' }]);
  assertEquals([r.status, r.filed], [500, FILED], r.text);
});

test('the guard trigger names a car of another make for a 13-character number: refused, not joined', async () => {
  const vin = '136177B176517';
  const r = await read({ year: '1967', make: 'Chevrolet', model: 'Chevelle Malibu', vin }, [{ year: 1967, make: 'Pontiac', model: 'Tempest', vin }]);
  assertEquals([r.status, r.filed], [500, FILED], r.text);
});

test('the guard trigger names a deleted car: the lot is not put on it', async () => {
  const vin = '136177B176517', same = { year: 1967, make: 'Chevrolet', model: 'Chevelle Malibu', vin };
  const r = await read({ ...same, year: '1967' }, [{ ...same, status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' }]);
  assertEquals([r.status, r.filed, db.touching(HOLDER)], [500, [], []], r.text);
});

test('a 17-character VIN still resolves to the car that holds it, whatever the page calls it', async () => {
  const vin = '1G1YY12S645100001';
  const r = await read({ year: '2004', make: 'Chevrolet', model: 'Corvette Z06', vin }, [{ year: 2005, make: 'Chevrolet', model: 'C5', vin }]);
  assertEquals([r.status, r.filed], [200, PAIR], r.text);
  assertMatch(r.text, new RegExp(HOLDER));
});

test('the lot page is asked for once, under our own name; in a stop it is not asked for, and the lot is deferred', async () => {
  const lot = { year: '1967', make: 'Chevrolet', model: 'Chevelle Malibu', vin: '136177B176' }, car = { ...lot, year: 1967 };
  asked = [];
  assertEquals((await read(lot, [car])).status, 200);
  assertEquals(asked, ['NukeListingCollector/1.0 (+https://nuke.ag)']);
  asked = [];
  lastSyncError = `Hagerty refused ${new Date(Date.now() - 3_600_000).toISOString()} (HTTP 403): no request for 24 hours`;
  const r = await read(lot, [car]);
  lastSyncError = null;
  assertEquals([r.status, asked, r.filed], [500, [], []], r.text);
  assertMatch(r.text, /allowance_deferred: Hagerty refused /);
});
