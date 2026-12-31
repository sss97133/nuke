// The single-page door of extract-ebay-motors (url + save_to_db) over an in-memory vehicles table: a listing whose VIN or
// whose own vehicle is deleted.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fakeVehicleDb } from '../_shared/fakeVehicleDb.ts';
import { vehicleRest } from '../_shared/fakeVehicleRest.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_ebay_page_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));
Deno.env.set('FIRECRAWL_API_KEY', 'fixture');

const VIN = '1ABCD12E3FG100001', DEAD = '22222222-2222-4222-8222-222222222222';
const url = 'https://www.ebay.com/itm/123456789012';
let html = `<h1 class="x-item-title__mainTitle"><span class="ux-textspans">2015 Chevrolet Corvette Coupe</span></h1>
<p>VIN: ${VIN}</p><div class="x-price-primary"><span class="ux-textspans">US $8,500.00</span></div>
${Array.from({ length: 12 }, (_, i) => `<img src="https://i.ebayimg.com/images/g/fixture${i}AAA/s-l1600.jpg">`).join('')}`;
const gone = { id: DEAD, year: 2015, make: 'Chevrolet', model: 'Corvette', status: 'inactive', deleted_at: '2026-03-10T00:00:00Z' };

let db = fakeVehicleDb([]);
const rest = vehicleRest(() => db, (req) => {
  const u = new URL(req.url);
  if (u.hostname === 'api.firecrawl.dev') return Response.json({ success: true, data: { html, rawHtml: html, markdown: '', metadata: { statusCode: 200 } } });
  if (u.pathname.startsWith('/auth/')) return Response.json({ message: 'no user' }, { status: 401 });
  throw new Error(`unexpected request ${req.method} ${req.url}`);
});
globalThis.fetch = (async (input: any, init?: any) => new URL(input.url ?? input).pathname.endsWith('/rpc/firecrawl_allowance_for_url')
  ? Response.json(10) : await rest(input, init)) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;

async function read() {
  const res = await handler(new Request(`${base}/functions/v1/extract-ebay-motors`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, save_to_db: true }) }));
  return { status: res.status, body: await res.json() };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const reasons = () => [...new Set(db.revisions().map((r) => r.p_detail.reason))];

test('a VIN only a deleted vehicle holds: the page makes its own car without it, and the second read lands on that car', async () => {
  db = fakeVehicleDb([{ ...gone, vin: VIN }]);
  const first = await read(), own = db.vehicles.find((v) => v.id !== DEAD)!;
  assertEquals([first.status, first.body.vehicle_id, own?.vin], [200, own?.id, null], JSON.stringify(first.body));
  const second = await read();
  assertEquals([second.status, second.body.vehicle_id, db.vehicles.length], [200, own.id, 2], JSON.stringify(second.body));
  assertEquals([db.touching(DEAD), reasons()], [[], ['vin_held_by_deleted_vehicle']]);
});

test('a page whose own vehicle is deleted is refused and filed; no vehicle, event or observation is written', async () => {
  db = fakeVehicleDb([{ ...gone, discovery_url: url }]);
  const r = await read();
  assertEquals([r.status, reasons()], [500, ['lot_on_deleted_vehicle']], JSON.stringify(r.body));
  assertEquals(db.writes.filter((w) => ['vehicles', 'vehicle_events', 'vehicle_observations', 'vehicle_images'].includes(w.table)), []);
});

test('a page without a price leaves the stored one: no empty price is sent to a car that exists', async () => {
  const full = html, LIVE = '11111111-1111-4111-8111-111111111111';
  html = html.replace(/<div class="x-price-primary">.*<\/div>/, '');
  try {
    db = fakeVehicleDb([{ id: LIVE, year: 2015, make: 'Chevrolet', model: 'Corvette', vin: VIN, sale_price: 21000, mileage: 30000 }]);
    const r = await read(), sent = db.writes.filter((w) => w.table === 'vehicles').flatMap((w) => Object.keys(w.values));
    assertEquals([r.status, r.body.vehicle_id, db.vehicles[0].sale_price, db.vehicles[0].mileage], [200, LIVE, 21000, 30000], JSON.stringify(r.body));
    assertEquals([sent.includes('updated_at'), sent.includes('sale_price')], [true, false]);
  } finally { html = full; }
});
