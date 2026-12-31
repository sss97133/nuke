// Four Hagerty lots read after their close (stored pages of 2026-12-18 to 12-23), reduced to the fields that state the result, then
// the real importer over an in-memory car and its event: what a read after the close may change, and what it may never undo.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { hagertyResult, resultColumns } from './result.ts';

const usd = (amount: number) => ({ __typename: 'MonetaryValue', currency: 'USD', amount });
const closed = (hasBeenSold: boolean, bid: number, salePrice: number, total: number, fee = 0, rate = 0, after: boolean | null = null) => ({
  status: 'ENDED', hasBeenSold, currentHighestBid: usd(bid), endDateTime: '2026-12-22T19:50:00.000Z',
  salePriceInfo: { buyerPremiumFeeRate: rate, buyerPremiumCalculatedFee: usd(fee), salePrice: usd(salePrice), totalSalePrice: usd(total), soldAfterEndTime: after },
});
const FERRARI = closed(true, 20500000, 20500000, 21935000, 1435000, 7);
const NOVA = closed(false, 3425000, 3500000, 3550000, 0, 0, true);
const CORVETTE = closed(false, 13500000, 0, 0);
const { salePriceInfo: _none, ...NO_BLOCK } = CORVETTE;
const READ = '2026-12-31T12:00:00.000Z', LOT = 'https://www.hagerty.com/marketplace/auction/x/1';
const columns = (a: any) => {
  const { status, sale } = hagertyResult(a);
  return resultColumns(status, sale, a.currentHighestBid.amount / 100, LOT, READ);
};

Deno.test('the result: sold on the figure, "not sold" only from the block without one, anything else unknown', () => {
  const statuses = [FERRARI, NOVA, CORVETTE, NO_BLOCK, { ...NO_BLOCK, hasBeenSold: true }, { ...CORVETTE, hasBeenSold: true }, { status: 'ACTIVE' }, {}]
    .map((a) => hagertyResult(a).status);
  assertEquals(statuses, ['sold', 'sold', 'unsold', 'ended', 'ended', 'ended', 'active', 'unknown']);
});

Deno.test('each amount under its own name, as the page states it', () => {
  const pick = (a: any) => { const c: any = columns(a); return [c.gross_price, c.hammer_price, c.buyer_premium_amount, c.buyer_premium_rate, c.current_price, c.price_basis, c.currency_code, c.sale_outcome]; };
  assertEquals(pick(FERRARI), [219350, 205000, 14350, 0.07, 205000, 'gross_incl_premium', 'USD', 'sold']);
  assertEquals(pick(NOVA), [35500, 35000, 0, 0, 34250, 'gross_incl_premium', 'USD', 'sold'], 'the $500 the page does not explain stays as stated');
  assertEquals(pick(CORVETTE), [undefined, undefined, undefined, undefined, 135000, undefined, undefined, 'bid_to'], 'a zero is no price');
  assertEquals(columns(NO_BLOCK), {});
});

const base = 'https://fixture.supabase.test', key = 'sb_secret_hagerty_result_fixture', CAR = '11111111-1111-4111-8111-111111111111';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));
const url = 'https://www.hagerty.com/marketplace/auction/1964-Chevrolet-Chevy-II/AbCdEfGhIjKlMnOpQrStUv';
let page: any, car: any, event: any, writes: string[] = [], carFilter = '', photos: any[] = [], photoFault = '';
globalThis.fetch = (async (input: any, init?: any) => {
  const req = new Request(input, init), at = new URL(req.url), table = at.pathname.replace('/rest/v1/', '');
  if (at.hostname === 'www.hagerty.com') {
    const auction = { ...page, id: 'AbCdEfGhIjKlMnOpQrStUv', startDateTime: '2026-12-15T19:00:00.000Z', winner: { id: 'w', displayName: 'LastBidder' }, profile: { id: 's', displayName: 'Seller' },
      auctionItems: [{ year: '1964', make: 'Chevrolet', model: 'Chevy II', images: (page.photos ?? ['1']).map((n: string) => ({ url: `https://fixture.imgix.net/${n}.jpg` })), ...page.item }] };
    return new Response(`<html><body>${'<p>Lot page</p>'.repeat(300)}<script id="__NEXT_DATA__" type="application/json">${JSON.stringify({ props: { pageProps: { auction } } })}</script></body></html>`, { headers: { 'content-type': 'text/html' } });
  }
  const one = req.headers.get('accept')?.includes('vnd.pgrst.object');
  if (table === 'live_auction_sources') return Response.json({ id: CAR, last_sync_error: null });
  if (req.method !== 'GET') writes.push(`${req.method} ${table}`);
  const body = req.method === 'GET' || req.method === 'DELETE' ? null : JSON.parse(await req.text() || 'null');
  if (table === 'vehicle_images') {
    const asked = req.method === 'POST' ? 'insert' : at.searchParams.has('is_primary') ? 'primary' : 'held';
    if (asked === photoFault) return Response.json({ code: '42501', message: `${asked} refused` }, { status: 403 });
    if (asked === 'insert') { photos.push(...body); return Response.json(body.map((_: unknown, i: number) => ({ id: `p${i}` })), { status: 201 }); }
    return Response.json(asked === 'primary' ? photos.filter((x) => x.is_primary) : photos);
  }
  const store: any = { vehicles: () => car, vehicle_events: () => event }[table as string]?.();
  if (table === 'vehicles' && req.method === 'PATCH') carFilter = at.search;
  if (table === 'vehicle_events' && req.method === 'POST') { event = { id: 'e1', ...(Array.isArray(body) ? body[0] : body) }; return Response.json([event], { status: 201 }); }
  if (store && req.method === 'PATCH') Object.assign(store, body);
  const rows = store ? [store] : [];
  return Response.json(one ? rows[0] ?? null : rows);
}) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;

async function read(auction: any, extra: Record<string, unknown> = { result_only: true }) {
  page = auction; writes = []; carFilter = '';
  const res = await handler(new Request(`${base}/functions/v1/extract-hagerty-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, save_to_db: true, ...extra }) }));
  const text = await res.text();
  assertEquals(res.status, 200, text);
  await new Promise((r) => setTimeout(r, 20)); // the observation is written beside the answer
  return JSON.parse(text).extracted.status;
}
const start = () => { car = { id: CAR, make: 'Corrected make', sale_status: 'auction_live', auction_status: 'active', sale_price: null, source_listing_key: 'hagerty:AbCdEfGhIjKlMnOpQrStUv' }; event = undefined; photos = []; photoFault = ''; };
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const stored = () => [car.sale_status, car.sale_price, event.event_status, event.final_price, event.sale_outcome];

test('the second read turns "not sold" into sold; a later one without the figure undoes nothing', async () => {
  start();
  assertEquals(await read(CORVETTE), 'unsold');
  assertEquals(stored(), ['not_sold', null, 'unsold', null, 'bid_to']);
  assertEquals(await read(NOVA), 'sold');
  const sold = ['sold', 35500, 'sold', 35500, 'sold'];
  assertEquals(stored(), sold);
  assertEquals([event.sold_at ?? null, event.metadata.sold_after_auction, event.metadata.buyer_username], [null, true, null], 'no date and no buyer the page does not state');
  for (const later of [CORVETTE, NO_BLOCK, { status: 'ENDED' }, { status: 'ACTIVE' }]) {
    await read(later);
    assertEquals(stored(), sold);
    await read(later, {}); // nor does a full import
    assertEquals(stored(), sold);
  }
  assertEquals([event.gross_price, event.hammer_price], [35500, 35000]);
});

test('a read for the result leaves the car, its photos and its people alone, and never lands on a newer auction', async () => {
  start();
  await read(FERRARI);
  assertEquals([car.make, car.sale_price, car.auction_status, event.sold_at], ['Corrected make', 219350, 'ended', FERRARI.endDateTime]);
  assertEquals(writes.filter((w) => /vehicle_images|external_identities/.test(w)), []);
  const or = new URLSearchParams(carFilter).getAll('or');
  assertEquals(or, ['(auction_end_date.is.null,auction_end_date.lte.2026-12-22T20:50:00.000Z)', '(sale_date.is.null,sale_date.lte.2026-12-22)']);
  start();
  await read(FERRARI, {});
  assertEquals(writes.some((w) => w === 'POST vehicle_images'), true, 'a full import still does its work');
});

test('a sale keeps its date when a later page has no figure', async () => {
  start();
  await read(FERRARI);
  for (const later of [CORVETTE, NO_BLOCK]) {
    await read(later);
    assertEquals([event.event_status, event.final_price, event.sold_at, car.sale_price, car.sale_date], ['sold', 219350, FERRARI.endDateTime, 219350, '2026-12-22']);
  }
});

test('a car with an earlier sale: the new price brings its own day, or none when it was sold after the auction', async () => {
  for (const [lot, price, day] of [[FERRARI, 219350, '2026-12-22'], [NOVA, 35500, null]] as const) {
    start();
    Object.assign(car, { sale_price: 90000, sale_date: '2021-05-04' });
    await read(lot);
    assertEquals([car.sale_price, car.sale_date], [price, day]);
  }
  start();
  Object.assign(car, { sale_price: 90000, sale_date: '2021-05-04' });
  await read(CORVETTE);
  assertEquals([car.sale_price, car.sale_date], [90000, '2021-05-04'], 'a lot that did not sell leaves the earlier sale as it is');
});

const held = () => photos.map((x) => [x.image_url.split('/').pop(), x.is_primary]);

test('a second full import adds only the photos the car does not hold', async () => {
  start();
  await read({ ...FERRARI, photos: ['1', '2'] }, {});
  assertEquals(held(), [['1.jpg', true], ['2.jpg', false]]);
  await read({ ...FERRARI, photos: ['1', '2'] }, {});
  assertEquals(held(), [['1.jpg', true], ['2.jpg', false]]);
  await read({ ...FERRARI, photos: ['3', '1', '2'] }, {});
  assertEquals(held(), [['1.jpg', true], ['2.jpg', false], ['3.jpg', false]], 'a new first photo does not take the mark');
  assertEquals(writes.filter((w) => /vehicle_images/.test(w)), ['POST vehicle_images']);
});

test("the owner's primary photo keeps the mark", async () => {
  start();
  photos = [{ image_url: 'https://fixture.example/own.jpg', is_primary: true }];
  await read({ ...FERRARI, photos: ['1'] }, {});
  assertEquals(held(), [['own.jpg', true], ['1.jpg', false]]);
});

test('a refused photo insert, or a photo list that cannot be read, is an error in the answer', async () => {
  for (const [fault, stored] of [['insert', 0], ['held', 0], ['primary', 1]] as const) {
    start();
    photoFault = fault;
    page = { ...FERRARI, photos: ['1'] };
    const res = await handler(new Request(`${base}/functions/v1/extract-hagerty-listing`, { method: 'POST',
      headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, save_to_db: true }) }));
    const text = await res.text();
    assertEquals([res.status, text.includes(`${fault} refused`)], [500, true], text.slice(0, 400));
    assertEquals([photos.length, photos.some((x) => x.is_primary)], [stored, false]);
    await new Promise((r) => setTimeout(r, 20));
  }
});

// One of each kind of field: a number, a name, a colour, a specification, the text, the bid.
const HELD = { year: 1964, make: 'Chevrolet', model: 'Chevy II', mileage: 41200, color: 'Red', interior_color: 'Black', transmission: '4-Speed Manual', engine_type: '283 V8',
  drivetrain: 'RWD', body_style: 'Coupe', description: 'Its own words.', high_bid: 34250 };
const SILENT = { status: 'ENDED', item: { year: null, make: null, model: null } };
const facts = () => Object.fromEntries(Object.keys(HELD).map((k) => [k, car[k]]));
for (const [field, value] of Object.entries(HELD)) {
  test(`a full import of a page that leaves out ${field}: the car keeps it`, async () => {
    start();
    Object.assign(car, HELD);
    await read(SILENT, {});
    assertEquals(car[field], value);
  });
}

test('a year and a mileage that are not numbers empty nothing', async () => {
  start();
  Object.assign(car, HELD);
  await read({ ...SILENT, item: { ...SILENT.item, year: 'n/a', mileage: { mileage: 'TMU' } } }, {});
  assertEquals(facts(), HELD);
});

test('what the page states is written, and zero miles is stated', async () => {
  start();
  Object.assign(car, HELD);
  await read({ ...CORVETTE, item: { mileage: { mileage: '0' }, exteriorColor: 'Blue', transmission: 'Automatic', description: 'New words.' } }, {});
  assertEquals([car.mileage, car.color, car.transmission, car.description, car.high_bid], [0, 'Blue', 'Automatic', 'New words.', 135000]);
  assertEquals([car.engine_type, car.interior_color], ['283 V8', 'Black']);
});

test("another lot's bid does not stay on a car matched by hand to this lot", async () => {
  start();
  Object.assign(car, HELD, { source_listing_key: 'hagerty:another' });
  await read(SILENT, { vehicle_id: CAR });
  assertEquals([car.high_bid, car.mileage, car.description], [null, 41200, 'Its own words.']);
  Object.assign(car, { high_bid: 900 });
  await read(SILENT, { vehicle_id: CAR }); // its event now names this lot
  assertEquals(car.high_bid, 900);
});
