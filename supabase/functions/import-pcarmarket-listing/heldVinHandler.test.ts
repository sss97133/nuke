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
let pages: Record<string, string> = {}, asked: string[] = [];
let identityHidden = false;
let ready: () => Response = () => Response.json(true), evidenceDown = false;
const rest = vehicleRest(() => db, (req) => {
  if (new URL(req.url).pathname.startsWith('/auth/')) return Response.json({ message: 'no user' }, { status: 401 });
  if (new URL(req.url).hostname === 'www.pcarmarket.com' || req.url === url) { asked.push(new URL(req.url).pathname); const p = pages[new URL(req.url).pathname.split('/')[1]]; return new Response(p ?? 'gone', { status: p ? 200 : 404, headers: { 'Content-Type': 'text/html' } }); }
  throw new Error(`unexpected request ${req.method} ${req.url}`);
});
globalThis.fetch = ((input: RequestInfo | URL, init?: RequestInit) => {
  const u = new URL(input instanceof Request ? input.url : String(input));
  if (u.pathname === '/functions/v1/import-pcarmarket-listing') return Promise.resolve(handler(new Request(u, init)));
  if (u.pathname.endsWith('/rpc/board_record_pair_ready')) return Promise.resolve(ready());
  // field_evidence's unique key takes no value over 2,704 bytes, and one such row refuses the whole batch.
  if (u.pathname.endsWith('/field_evidence') && (evidenceDown || (JSON.parse(String(init?.body ?? 'null')) ?? []).some((e: any) => e.proposed_value.length > 2704)))
    return Promise.resolve(Response.json({ code: '54000', message: 'index row size exceeds btree version 4 maximum 2704' }, { status: 500 }));
  // The read of the stored identity finds no row, while the row is there.
  const identity = u.pathname.endsWith('/vehicles') && /origin_metadata/.test(u.searchParams.get('select') ?? '');
  return identityHidden && identity ? Promise.resolve(Response.json([])) : rest(input, init);
}) as typeof fetch;
let handler!: (req: Request) => Response | Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import('./index.ts');
(Deno as any).serve = serve;
const { settleEnded } = await import('./targets.ts');

async function read(page = html) {
  const res = await handler(new Request(`${base}/functions/v1/import-pcarmarket-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url, html: page }) }));
  return { status: res.status, body: await res.json() };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const band = (label: string, amount: string) => `<span class="flex h-6 items-center"><span class="t">${label}</span></span><p data-slot="text">${amount}</p>`;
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

test('a car the live board made with listing_url only: the lot lands on it and leaves its live bid and close alone', async () => {
  const live = { listing_url: url, sale_status: 'auction_live', high_bid: 90000, bid_count: 21, auction_end_date: '2026-12-30T19:42:00Z' };
  const openPage = html.replace('Sold |', '|').replace('<p data-slot="text">$127,000</p>', band('Current bid', '$91,000'));
  db = fakeVehicleDb([car(LIVE, live)]);
  const r = await read(openPage);
  const v = db.vehicles[0];
  assertEquals([r.status, db.vehicles.length, v.id, v.mileage, v.vin, v.discovery_url], [200, 1, LIVE, 37300, VIN, url], JSON.stringify(r.body));
  assertEquals([v.high_bid, v.bid_count, v.auction_end_date, v.sale_status], [90000, 21, live.auction_end_date, 'auction_live']);
});

test('the same car once the page states a sale: the result is written', async () => {
  db = fakeVehicleDb([car(LIVE, { listing_url: url, sale_status: 'auction_live', high_bid: 90000 })]);
  const r = await read(html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000')));
  assertEquals([r.status, db.vehicles.length, db.vehicles[0].sale_status, db.vehicles[0].high_bid], [200, 1, 'sold', 127000], JSON.stringify(r.body));
});

test('a deleted car with the same listing_url is not picked up', async () => {
  db = fakeVehicleDb([car(DEAD, { listing_url: url, ...gone })]);
  const r = await read();
  assertEquals([r.status, db.vehicles.length, db.touching(DEAD)], [200, 2, []], JSON.stringify(r.body));
});

// An open lot: the live board's row has the listing_url, no VIN and no discovery_url.
const boardMeta = { bid_count: 7, last_sync: '2099-01-01T00:00:00Z', currency: 'USD' };
const board = (over: Record<string, unknown> = {}) => car(LIVE, { listing_url: url, vin: null, discovery_url: null, sale_status: 'auction_live',
  auction_status: 'active', high_bid: 27000, auction_end_date: '2099-01-03T18:20:00.000Z', primary_image_url: 'https://assets.basta.app/images/0',
  origin_metadata: boardMeta, ...over });
const openHtml = html.replace('— Sold |', '|').replace('<p data-slot="text">$127,000</p>', '');
const episodes = () => db.writes.filter((w) => ['vehicle_events', 'auction_events'].includes(w.table));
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
  assertEquals([...new Set(episodes().map((w) => w.values.vehicle_id))], [LIVE]);   // no episode anywhere yet: it goes on the lot's own row
});

const OWNER = '33333333-3333-4333-8333-333333333333';
const vinsFiled = () => db.writes.filter((w) => w.table === 'field_evidence').flatMap((w) => w.values).filter((e: any) => e.field_name === 'vin').map((e: any) => [e.vehicle_id, e.proposed_value, e.source_type]);

test("the VIN another live car has is stated on the lot's own row, once, also when the description is too long for the evidence table", async () => {
  for (const text of ['', `<div class="prose"><p>${'This Porsche has covered 37,300 miles. '.repeat(100)}</p></div>`]) {
    db = fakeVehicleDb([board(), car(OWNER, { vin: VIN })]);
    const r = await read(openHtml + text);
    assertEquals([r.status, vinsFiled(), db.touching(OWNER)], [200, [[LIVE, VIN, 'pcarmarket']], []], JSON.stringify(r.body));
  }
});

test('no VIN on the page, a row with its own VIN, or a number no other car has: no pair is filed', async () => {
  const noVin = openHtml.replace(`<div><dt>VIN</dt><dd>${VIN}</dd></div>`, '');
  for (const [rows, page] of [[[board(), car(OWNER, { vin: VIN })], noVin], [[board({ vin: VIN })], openHtml]] as const) {
    db = fakeVehicleDb([...rows]);
    const r = await read(page);
    assertEquals([r.status, vinsFiled().filter(([id]) => id === OWNER), reasons()], [200, [], []], JSON.stringify(r.body));
    if (page === noVin) assertEquals(vinsFiled(), []);
  }
});

test('while the fold does not wait for running lots no pair is filed, the page is still read and the lot stays in line', async () => {
  try {
    for (const answer of [() => Response.json(false), () => Response.json({ code: 'PGRST202', message: 'Could not find the function' }, { status: 404 })]) {
      ready = answer;
      db = fakeVehicleDb([board(), car(OWNER, { vin: VIN })]);
      const r = await readOpen();
      assertEquals([r.status, vinsFiled(), db.vehicles[0].mileage, reasons()], [200, [], 37300, ['vin_pair_not_filed']], JSON.stringify(r.body));
    }
  } finally { ready = () => Response.json(true); }
});

const padding = `<!--${'x'.repeat(1000)}-->`;   // the fetcher refuses a page under 1,000 characters
// The lot's queue row as record_revision_item leaves it, for the settle lane's look-up.
const queueRow = () => { const r = db.revisions().at(-1)!; return { id: 'q1', listing_url: r.p_url, status: 'revision', next_action: r.p_next_action, outcome: null, revision_source: r.p_raised_by, 'revision_detail->>reason': r.p_detail.reason }; };

test('a VIN write that is refused: the closed result is stored, the answer is an error, and the settle lane reads the lot again until the pair is filed', async () => {
  const soldPage = html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000')) + padding, queue: any[] = [];
  const held: Record<string, any> = { id: 'e1', vehicle_id: OWNER, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([board(), car(OWNER, { vin: VIN })], { events: [held], rows: { import_queue: queue } });
  pages = { results: soldPage };
  const lane = () => settleEnded(db.client, base, 6, 0, Date.now() + 60_000);
  try {
    evidenceDown = true;
    const r = await read(soldPage);
    assertEquals([r.status, r.body.success, /^vin_pair_not_filed: field_evidence upsert failed/.test(r.body.error)], [500, false, true], JSON.stringify(r.body));
    assertEquals([held.event_status, held.final_price, db.vehicles[0].sale_status, vinsFiled()], ['sold', 127000, 'sold', []]);
    const item = db.revisions().at(-1)!;
    assertEquals([db.revisions().length, item.p_next_action, item.p_detail.reason, item.p_detail.vin_held_by_vehicle_id, /54000|btree/.test(item.p_detail.error)], [1, 'retry', 'vin_pair_not_filed', OWNER, true]);
    queue[0] = queueRow();
    const refused = await lane();
    assertEquals([refused.read, refused.failed, refused.settled, held.event_status], [1, 1, 0, 'sold'], JSON.stringify(refused));
    assertEquals(db.rpcs.filter((r) => r.fn === 'release_revision_item').map((r) => [r.args.p_id, r.args.p_next_action, r.args.p_retry_after]), [['q1', 'retry', '1 hour']]);
    queue[0] = queueRow();
  } finally { evidenceDown = false; }
  const filed = await lane();
  assertEquals([filed.read, filed.settled, vinsFiled(), db.revisions().at(-1)!.p_detail.reason], [1, 1, [[LIVE, VIN, 'pcarmarket']], 'vin_held_by_another_vehicle'], JSON.stringify(filed));
  queue[0] = queueRow();
  assertEquals((await lane()).read, 0);   // filed: the item is the pair's own now, and the lot is out of this line
});

test('a lot in that line whose number no other car has any more leaves it', async () => {
  const row = { id: 'q1', listing_url: url, status: 'revision', next_action: 'retry', outcome: null, revision_source: 'import-pcarmarket-listing', 'revision_detail->>reason': 'vin_pair_not_filed' };
  db = fakeVehicleDb([board()], { rows: { import_queue: [row] } });
  pages = { results: html + padding };
  assertEquals((await settleEnded(db.client, base, 6, 0, Date.now() + 60_000)).settled, 1);
  assertEquals(db.rpcs.filter((r) => r.fn === 'resolve_revision_item').map((r) => [r.args.p_id, r.args.p_outcome]), [['q1', 'landed_whole']]);
});

test('the same pair when the other car already has the lot\'s episode: a sale is written to that one episode, not to a second', async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  const held = { id: 'e1', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([board(), car(OTHER, { vin: VIN })], { events: [held] });
  const r = await read(html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000')));
  assertEquals([r.status, r.body.vehicle_id, held.event_status, db.touching(OTHER).filter((w) => w.table === 'vehicles')], [200, LIVE, 'sold', []], JSON.stringify(r.body));
  assertEquals([...new Set(episodes().map((w) => w.values.vehicle_id))], [OTHER]);
});

test("the other car holds the lot's discovery_url as well as its VIN: the lot's own row still gets the page", async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  db = fakeVehicleDb([board(), car(OTHER, { vin: VIN, discovery_url: url })]);
  const r = await readOpen();
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.vehicle_id, v.mileage, v.vin, v.discovery_url, db.refused], [200, LIVE, 37300, null, null, []], JSON.stringify(r.body));
  assertEquals([v.origin_metadata.pcarmarket_url, db.vehicles[1].discovery_url, db.touching(OTHER), reasons()], [url, url, [], ['vin_held_by_another_vehicle']]);
});

test("another car holds only the lot's discovery_url: the VIN lands and the pair is filed once", async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  db = fakeVehicleDb([board(), car(OTHER, { discovery_url: url })]);
  const r = await readOpen();
  const v = db.vehicles[0];
  assertEquals([r.status, v.vin, v.mileage, v.discovery_url, db.refused], [200, VIN, 37300, null, []], JSON.stringify(r.body));
  assertEquals([db.touching(OTHER), reasons(), db.revisions().map((x) => x.p_vehicle_id)], [[], ['discovery_url_held_by_another_vehicle'], [LIVE]]);
});

test("a page without a VIN: the lot's episode on the car that holds its address is updated, not doubled", async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  const held = { id: 'e1', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  const earlier = { id: 'e0', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url + '-2019', event_status: 'sold' };
  db = fakeVehicleDb([board(), car(OTHER, { discovery_url: url })], { events: [earlier, held] });
  const r = await read(html.replace(`<div><dt>VIN</dt><dd>${VIN}</dd></div>`, '').replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000')));
  assertEquals([r.status, r.body.vehicle_id, held.event_status, db.writes.filter((w) => w.table === 'vehicle_events').map((w) => [w.op, w.id])], [200, LIVE, 'sold', [['update', 'e1']]], JSON.stringify(r.body));
  assertEquals(db.touching(OTHER).filter((w) => 'table' in w && w.table === 'vehicles'), []);
});

// Lot 1969-mercedes-benz-280se, 2026-12-30: its episode was on another 280SE, and the lane wrote the page's result there.
const sold = html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000'));
const soldNoVin = sold.replace(`<div><dt>VIN</dt><dd>${VIN}</dd></div>`, '');
const EPISODE_CAR = '33333333-3333-4333-8333-333333333333';
const borrowed = (vin: string | null, own: string | null = VIN) => {
  const held = { id: 'e1', vehicle_id: EPISODE_CAR, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([board({ vin: own }), car(EPISODE_CAR, { vin })], { events: [held] });
  return held;
};

test("the lot's episode is on a car whose VIN contradicts the page: nothing is written to it, no second one is made, the refusal is filed", async () => {
  const held = borrowed('1ABCD12E3FG199999');
  const before = { ...held };
  for (const _ of [1, 2]) {
    const r = await read(sold);
    assertEquals([r.status, r.body.vehicle_id, held, episodes(), db.touching(EPISODE_CAR)], [200, LIVE, before, [], []], JSON.stringify(r.body));
    assertEquals(r.body.episode_refused, { reason: 'episode_vin_contradicts_page', detail: `vin 1ABCD12E3FG199999 vs ${VIN}`, episode_id: 'e1', episode_vehicle_id: EPISODE_CAR, vehicle_id: LIVE });
    assertEquals(/^episode_vin_contradicts_page: .*e1.*33333333.*11111111/.test(r.body.event_write_error), true, r.body.event_write_error);   // the settle lane counts this as failed
  }
  assertEquals([db.vehicles[0].sale_status, reasons(), [...new Set(db.revisions().map((x) => x.p_vehicle_id))]], ['sold', ['episode_vin_contradicts_page'], [LIVE]]);
});

test("the same VIN written another way, no VIN on the episode's car, or none on the page: its episode gets the result as before", async () => {
  for (const [vin, own, page] of [[VIN.toLowerCase().replace('e', '-e'), null, sold], [null, VIN, sold], ['1ABCD12E3FG199999', null, soldNoVin]] as const) {
    const held = borrowed(vin, own);
    const r = await read(page);
    assertEquals([r.status, r.body.episode_refused, r.body.event_write_error, held.event_status], [200, undefined, null, 'sold'], JSON.stringify(r.body));
    assertEquals([...new Set(episodes().map((w) => w.values.vehicle_id))], [EPISODE_CAR]);
  }
});

test("an episode left on a deleted car is not written to", async () => {
  const held = { id: 'e1', vehicle_id: DEAD, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([board(), car(DEAD, gone)], { events: [held] });
  const r = await readOpen();
  assertEquals([r.status, r.body.vehicle_id, held.event_status, db.touching(DEAD)], [200, LIVE, 'active', []], JSON.stringify(r.body));
});

test('a different car at the same address is still refused', async () => {
  db = fakeVehicleDb([board({ make: 'Datsun', model: '260Z', year: 1974 })]);
  const r = await readOpen();
  assertEquals([r.status, r.body.refused, db.vehicles[0].mileage], [409, 'different_car', undefined]);
});

test('a car that was on PCarMarket before keeps the earlier lot\'s episode; the new lot gets its own, once', async () => {
  const earlier = { id: 'e0', vehicle_id: LIVE, source_platform: 'pcarmarket', source_url: 'https://www.pcarmarket.com/auction/1996-porsche-911-turbo-1/',
    event_status: 'reserve_not_met', current_price: 118000, ended_at: '2025-08-25T18:00:00Z' };
  const events: any[] = [{ ...earlier }];
  db = fakeVehicleDb([board()], { events });
  const r = await readOpen();
  assertEquals([r.status, r.body.event_write_error, events[0]], [200, null, earlier], JSON.stringify(r.body));
  const made = episodes().filter((w) => w.table === 'vehicle_events');
  assertEquals(made.map((w) => [w.op, w.values.source_url]), [['insert', url]]);
  events.push({ id: 'e1', vehicle_id: LIVE, source_platform: 'pcarmarket', source_url: url.replace('://', '://www.') + '/', event_status: 'active' });
  await readOpen();
  assertEquals(episodes().filter((w) => w.table === 'vehicle_events').map((w) => w.op), ['insert', 'update']);
  // The id is unique per car and often only the address's last word: when the earlier lot has it, the new one takes the slug.
  const short = made[0].values.source_listing_id;
  db = fakeVehicleDb([board()], { events: [{ ...earlier, source_listing_id: short }] });
  await readOpen();
  assertEquals(episodes().filter((w) => w.table === 'vehicle_events').map((w) => [w.op, w.values.source_listing_id !== short, url.endsWith(w.values.source_listing_id)]), [['insert', true, true]]);
});

// After a missed reserve the lot's address leads to /marketplace/: "Buy now price", the bids it took, no result and no end.
const stats = '<p class="l">Bids</p><p class="n">13</p>';
// Its address on both pages is the marketplace one. Padded: the fetcher refuses a page under 1,000 characters.
const moved = `<meta property="og:url" content="https://www.pcarmarket.com/marketplace/1996-porsche-911-turbo-4"/><!--${'x'.repeat(1000)}-->`;
const offerPage = moved + openHtml.replace('<h2>', band('Buy now price', '$65,000') + stats + '<h2>');
const resultsPage = moved + openHtml.replace('<h2>', band('Bid to', '$32,000') + stats + '<h2>').replace('</dl>', '<div><dt>Ended</dt><dd>Dec 20, 2026, 7:40 PM</dd></div></dl>');
const endedRow = () => board({ sale_status: 'ended', auction_status: 'ended', high_bid: 32000, auction_end_date: '2026-12-20T19:40:00.000Z' });
async function readByUrl() {
  asked = [];
  const res = await handler(new Request(`${base}/functions/v1/import-pcarmarket-listing`, { method: 'POST',
    headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url }) }));
  return { status: res.status, body: await res.json() };
}

test('a lot offered at a price after its auction: the result comes from its results page, and no live episode is made', async () => {
  pages = { auction: offerPage, results: resultsPage };
  db = fakeVehicleDb([endedRow()]);
  const r = await readByUrl();
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.result_not_stated, asked.some((p) => p.startsWith('/results/'))], [200, undefined, true], JSON.stringify(r.body));
  assertEquals([v.sale_status, v.sale_price ?? null, v.high_bid, v.auction_end_date], ['not_sold', null, 32000, '2026-12-20T19:40:00.000Z']);
  assertEquals(episodes().map((w) => [w.table, w.values.event_status ?? w.values.outcome, w.values.ended_at ?? w.values.auction_end_date]),
    [['vehicle_events', 'reserve_not_met', '2026-12-20T19:40:00.000Z'], ['auction_events', 'reserve_not_met', '2026-12-20T19:40:00.000Z']]);
});

test('the same lot when no page states a result: no episode is written, and the bid and close on file stay', async () => {
  pages = { auction: offerPage };
  const held = { id: 'e1', vehicle_id: LIVE, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([endedRow()], { events: [held] });
  const r = await readByUrl();
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.result_not_stated, episodes(), held.event_status], [200, true, [], 'active'], JSON.stringify(r.body));
  assertEquals([v.sale_status, v.high_bid, v.auction_end_date, v.vin, v.origin_metadata.last_sync], ['ended', 32000, '2026-12-20T19:40:00.000Z', VIN, boardMeta.last_sync]);
});

test("no stated result, and another car has the lot's address and its episode: neither car gets an episode, the rest lands, the pair is filed", async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  pages = { auction: offerPage };
  const held = { id: 'e1', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([endedRow(), car(OTHER, { discovery_url: url })], { events: [held] });
  const r = await readByUrl();
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.vehicle_id, r.body.result_not_stated, episodes(), held.event_status, db.touching(OTHER)], [200, LIVE, true, [], 'active', []], JSON.stringify(r.body));
  assertEquals([v.vin, v.mileage, v.discovery_url, v.high_bid, db.refused, reasons()], [VIN, 37300, null, 32000, [], ['discovery_url_held_by_another_vehicle']]);
});

test("a result read from the results page updates the lot's episode on the car that has it", async () => {
  const OTHER = '33333333-3333-4333-8333-333333333333';
  pages = { auction: offerPage, results: resultsPage };
  const held = { id: 'e1', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url, event_status: 'active' };
  db = fakeVehicleDb([endedRow(), car(OTHER, { discovery_url: url })], { events: [held] });
  const r = await readByUrl();
  assertEquals([r.status, r.body.vehicle_id, held.event_status, episodes().map((w) => [w.table, w.op, w.values.vehicle_id])],
    [200, LIVE, 'reserve_not_met', [['vehicle_events', 'update', OTHER], ['auction_events', 'insert', OTHER]]], JSON.stringify(r.body));
});

test('an offer page when the stored identity cannot be read: no crash, and nothing on file is blanked', async () => {
  pages = { auction: offerPage };
  const before = endedRow();
  db = fakeVehicleDb([{ ...before }]);
  identityHidden = true;
  const r = await readByUrl().finally(() => { identityHidden = false; });
  const v = db.vehicles[0];
  assertEquals([r.status, r.body.vehicle_id, r.body.result_not_stated, episodes(), v.mileage], [200, LIVE, true, [], 37300], JSON.stringify(r.body));
  const lost = Object.entries(before).filter(([k, x]) => x != null && v[k] == null).map(([k]) => k);
  assertEquals([lost, v.sale_status, v.high_bid, v.auction_end_date, v.origin_metadata], [[], 'ended', 32000, '2026-12-20T19:40:00.000Z', boardMeta]);
});

test('a page with no Car Details block makes no car, whatever its address says', async () => {
  const lot = 'https://www.pcarmarket.com/auction/2022-rolex-submariner-126613';
  const post = async (page: string) => {
    db = fakeVehicleDb([]);
    const res = await handler(new Request(`${base}/functions/v1/import-pcarmarket-listing`, { method: 'POST',
      headers: { Authorization: `Bearer ${key}`, apikey: key, 'Content-Type': 'application/json' }, body: JSON.stringify({ url: lot, html: page }) }));
    const body = await res.json();
    return [res.status, body.refused, /^No vehicle data found/.test(body.error), db.vehicles.length, episodes()];
  };
  assertEquals(await post('<title>2022 Rolex Submariner | PCARMARKET</title><meta property="og:url" content="https://www.pcarmarket.com/auction/x"/><h2>Details</h2>'), [422, 'no_car_details', true, 0, []]);
  // A bot check is not a watch: it is tried again.
  assertEquals(await post('<title>Just a moment...</title>'), [422, 'no_car_details', false, 0, []]);
});

test('a car we have still lands from a page without the block, and takes no VIN from its script', async () => {
  db = fakeVehicleDb([car(LIVE, { discovery_url: url, vin: null })]);
  const r = await read('<title>1996 Porsche 911 Turbo | PCARMARKET</title><meta property="og:url" content="' + url + '"/><script>{"vin":"PVPK12BVMYVGHX"}</script>');
  assertEquals([r.status, r.body.vehicle_id, db.vehicles.length, db.vehicles[0].vin], [200, LIVE, 1, null], JSON.stringify(r.body));
});

test('a page fetched through Firecrawl keeps its price, and no model is asked for the car', async () => {
  const asked = globalThis.fetch;
  Deno.env.set('FIRECRAWL_API_KEY', 'fixture');
  const scrapes: any[] = [];
  const sold = html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000'));
  globalThis.fetch = ((input: RequestInfo | URL, init?: RequestInit) => {
    const to = String(input instanceof Request ? input.url : input);
    if (to.endsWith('/rpc/firecrawl_allowance_for_url')) return Promise.resolve(Response.json(100));
    if (!to.startsWith('https://api.firecrawl.dev/')) return asked(input, init);
    scrapes.push(JSON.parse(String(init?.body)));
    return Promise.resolve(Response.json({ success: true, data: { rawHtml: sold, html: sold, markdown: 'x', metadata: { statusCode: 200 }, extract: { vin: 'PVPK12BVMYVGHX', mileage: 5 } } }));
  }) as typeof fetch;
  try {
    db = fakeVehicleDb([]);
    const r = await readByUrl();
    assertEquals([r.status, scrapes.length, scrapes[0]?.formats, scrapes[0]?.extract ?? null, db.vehicles.length, db.vehicles[0]?.vin, db.vehicles[0]?.mileage, db.vehicles[0]?.sale_price], [200, 1, ['rawHtml', 'markdown'], null, 1, VIN, 37300, 127000], JSON.stringify(r.body));
  } finally { globalThis.fetch = asked; Deno.env.delete('FIRECRAWL_API_KEY'); }
});

// Three open lots read 2026-12-31: the car that has the lot's episode was at auction before, and its row still shows that amount.
for (const [earlier, bid, bids] of [[79250, 10000, 3], [18000, 6750, 3], [18255, null, 0]] as [number, number | null, number][]) {
  test(`an open lot states its own bid (${bid ?? 'none placed'}), not the ${earlier} its car took before`, async () => {
    const OTHER = '33333333-3333-4333-8333-333333333333';
    const held: any = { id: 'e1', vehicle_id: OTHER, source_platform: 'pcarmarket', source_url: url, event_status: 'active', high_bid: earlier };
    db = fakeVehicleDb([board(), car(OTHER, { high_bid: earlier, sale_status: 'not_sold' })], { events: [held] });
    // A "Current bid" amount on a lot that counts no bid is not a bid.
    const shown = band('Current bid', '$' + (bid ?? 1000).toLocaleString('en-US')) + `<p class="l">Bids</p><p class="n">${bids}</p>`;
    const r = await read(openHtml.replace('<h2>', () => shown + '<h2>'));
    const lot = episodes().find((w) => w.table === 'auction_events')!.values;
    assertEquals([r.status, held.event_status, held.current_price ?? null, held.high_bid], [200, 'active', bid, bid], JSON.stringify(r.body));
    assertEquals([lot.vehicle_id, lot.outcome, lot.high_bid ?? null, lot.winning_bid ?? null], [OTHER, 'live', bid, null]);
    assertEquals([db.vehicles[0].high_bid, db.vehicles[1].high_bid], [27000, earlier]);
  });
}

for (const [label, status, high, final] of [['Sold', 'sold', null, 30000], ['Bid to', 'reserve_not_met', 30000, null]] as [string, string, number | null, number | null][]) {
  test(`the lot closes (${label}): the open bid does not stay on its episode`, async () => {
    const held: any = { id: 'e1', vehicle_id: LIVE, source_platform: 'pcarmarket', source_url: url, event_status: 'active', current_price: 10000, high_bid: 10000 };
    db = fakeVehicleDb([board()], { events: [held] });
    const r = await read(openHtml.replace('<h2>', () => band(label, '$30,000') + stats + '<h2>').replace('</dl>', '<div><dt>Ended</dt><dd>Dec 20, 2026, 7:40 PM</dd></div></dl>'));
    assertEquals([r.status, held.event_status, held.current_price, held.high_bid, held.final_price ?? null], [200, status, 30000, high, final], JSON.stringify(r.body));
  });
}

test('a page without the block changes no price and no outcome, whatever a model or its script says', async () => {
  const asked = globalThis.fetch;
  Deno.env.set('FIRECRAWL_API_KEY', 'fixture');
  const bare = '<title>1996 Porsche 911 Turbo | PCARMARKET</title><meta property="og:url" content="' + url + '"/><p>Final bid: $50,000</p><p>12 bids</p>';
  const said = { price: 50000, sold: true, bid_count: 12, mileage: 5, seller: 'someone', exterior_color: 'Red' };
  globalThis.fetch = ((input: RequestInfo | URL, init?: RequestInit) => {
    const to = String(input instanceof Request ? input.url : input);
    if (to.endsWith('/rpc/firecrawl_allowance_for_url')) return Promise.resolve(Response.json(100));
    if (to.startsWith('https://api.firecrawl.dev/')) return Promise.resolve(Response.json({ success: true, data: { rawHtml: bare, html: bare, markdown: 'x', metadata: { statusCode: 200 }, extract: said } }));
    return asked(input, init);
  }) as typeof fetch;
  try {
    for (const held of [{ sale_status: 'auction_live', high_bid: 27000 }, { sale_status: 'sold', sale_price: 61000, high_bid: 61000, auction_outcome: 'sold' }, { sale_status: null }]) {
      pages = {};
      const before = car(LIVE, { discovery_url: url, listing_url: url, vin: VIN, mileage: 37300, bid_count: 7, color: null, ...held }) as any;
      const event = { id: 'e1', vehicle_id: LIVE, source_platform: 'pcarmarket', source_url: url, event_status: 'active', current_price: 27000 };
      db = fakeVehicleDb([{ ...before }], { events: [{ ...event }] });
      const r = await readByUrl();
      const v = db.vehicles[0];
      assertEquals([r.status, r.body.vehicle_id, r.body.result_not_stated, episodes()], [200, LIVE, true, []], JSON.stringify(r.body));
      for (const k of ['sale_price', 'high_bid', 'sale_status', 'auction_outcome', 'bid_count', 'mileage', 'vin', 'color']) assertEquals(v[k] ?? null, before[k] ?? null, k);
    }
  } finally { globalThis.fetch = asked; Deno.env.delete('FIRECRAWL_API_KEY'); }
});

const soldPage = html.replace('<p data-slot="text">$127,000</p>', band('Sold', '$127,000'));
const noMiles = (page: string) => page.replace(/<div><dt>Mileage Shown<\/dt><dd>[^<]*<\/dd><\/div>/, '');
const told = { mileage: 37300, trim: 'Turbo', color: 'Black', transmission: 'Manual', engine_type: '3.6L', description: 'Its own words.' };

test('a stated result: what the page leaves out stays on the row, and so do the board keys of the same lot', async () => {
  assertEquals(noMiles(soldPage) === soldPage, false);
  db = fakeVehicleDb([board({ ...told, bid_count: 7, origin_metadata: { ...boardMeta, basta_item_id: 'item_1' } })]);
  const r = await read(noMiles(soldPage));
  const v = db.vehicles[0], m = v.origin_metadata;
  assertEquals([r.status, v.sale_status, v.sale_price, v.high_bid], [200, 'sold', 127000, 127000], JSON.stringify(r.body));
  assertEquals([v.mileage, v.trim, v.engine_type, v.description, v.bid_count], [37300, 'Turbo', '3.6L', 'Its own words.', 7]);
  assertEquals([m.basta_item_id, m.last_sync, m.currency, m.sold_status, m.pcarmarket_url], ['item_1', boardMeta.last_sync, 'USD', 'sold', url]);
});

test("a car's next lot: the car keeps its facts, the earlier lot's bid count and keys go", async () => {
  const earlier = 'https://www.pcarmarket.com/auction/an-earlier-lot';
  db = fakeVehicleDb([car(LIVE, { ...told, vin: VIN, listing_url: earlier, discovery_url: earlier, sale_status: 'not_sold', bid_count: 66, origin_metadata: { basta_item_id: 'item_0' } })]);
  const r = await read(noMiles(soldPage));
  const v = db.vehicles[0];
  assertEquals([r.status, db.vehicles.length, v.sale_status, v.mileage, v.description], [200, 1, 'sold', 37300, 'Its own words.'], JSON.stringify(r.body));
  assertEquals([v.bid_count === 66, v.origin_metadata.basta_item_id], [false, undefined]);
});
