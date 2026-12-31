// Reads saved, trimmed pages and a stub client: no request leaves this file and no database is written.
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { canonicalDupontUrl, dupontHammer, type DupontLot, dupontPhase, openDupontLots, parseDupontLot } from '../_shared/dupontLot.ts';
import { eventRow, landLot, refused, run } from './index.ts';

const fx = (n: string) => Deno.readTextFileSync(new URL(`./fixtures/${n}`, import.meta.url));
const URL_5265 = 'https://live.dupontregistry.com/auction/2021-ferrari-812gts4433milesblutourdefrance70overbeigetradizione-5265';
const sold = parseDupontLot(fx('lot-5265-sold.html'), URL_5265)!;
const open: DupontLot = { ...sold, status: 'started', sold: false, printedPrice: null, soldAt: null, endsAt: '2027-01-02T21:00:00.000Z' };
const now = new Date('2026-12-31T08:00:00Z'), o = { runId: 'test', now, snapshotId: 'snap', dryRun: false };
const CAR = { id: 'car-1', year: 2021, make: 'Ferrari', model: '812 GTS', vin: 'ZFF97CMA7M0260572', sale_status: 'auction_live', discovery_url: URL_5265, listing_url: URL_5265, status: 'active', deleted_at: null, merged_into_vehicle_id: null };

/** Answers every read from `tables`; records every write. */
function stub(tables: Record<string, any[]>) {
  const writes: { table: string; op: string; row: any }[] = [], reads: string[] = [];
  const from = (table: string) => {
    let op = 'select', row: any = null;
    const answer = () => {
      if (op === 'select') { reads.push(table); return { data: tables[table] ?? [], error: null }; }
      writes.push({ table, op, row });
      return { data: [{ id: 'written' }], error: null };
    };
    const q: any = new Proxy({}, { get: (_t, k: string) => {
      if (k === 'then') return (ok: any, no: any) => Promise.resolve(answer()).then(ok, no);
      if (k === 'maybeSingle' || k === 'single') return () => { const a = answer(); return Promise.resolve({ ...a, data: a.data[0] ?? null }); };
      if (['insert', 'update', 'upsert', 'delete'].includes(k)) return (r: any) => { op = k; row = r; return q; };
      return () => q;
    } });
    return q;
  };
  const rpcs: { fn: string; args: any }[] = [];
  return { writes, reads, rpcs, sb: { from, rpc: (fn: string, args: any) => { rpcs.push({ fn, args }); return Promise.resolve({ data: null, error: null }); } } };
}

Deno.test('a closed lot page states the bid, the end, the bids and the printed price', () => {
  assertEquals([sold.lotNumber, sold.year, sold.make, sold.model, sold.vin], ['5265', 2021, 'Ferrari', '812 GTS', 'ZFF97CMA7M0260572']);
  assertEquals([sold.highBid, sold.printedPrice, sold.premiumPct, sold.bidCount, sold.commentsCount], [576000, 604800, 5, 245, 246]);
  assertEquals([sold.endsAt, sold.soldAt], ['2026-12-15T21:00:00.000Z', '2026-12-15T21:00:00.000Z']);
  assertEquals([dupontPhase(sold, now), dupontHammer(sold)], ['sold', { hammer: 576000, withheld: null }]);
  assertEquals(JSON.stringify(sold).includes('removed'), false, 'a bidder or seller name left the parser');
});
Deno.test('another lot on the same page is never taken for this one', () => {
  assertEquals(parseDupontLot(fx('lot-5265-sold.html'), 'https://live.dupontregistry.com/auction/1990-ferrari-f40-5279'), null);
  assertEquals(canonicalDupontUrl(`${URL_5265}?utm_source=x`), URL_5265);
  assertEquals(canonicalDupontUrl('https://www.dupontregistry.com/autos/listing/2024/porsche/911/4016155'), null);
});
Deno.test('a price lands only when page and data agree on a plain sale', () => {
  for (const [change, why] of [
    [{ acceptedOffer: true }, 'sold through an accepted offer'], [{ makeWhole: 500 }, 'the house states a make-whole'], [{ printedPrice: 600000 }, 'printed price is not the highest bid plus the premium'],
    [{ printedPrice: null }, 'page prints no single price or premium'], [{ highBid: null }, 'page states no bid'],
  ] as [Partial<DupontLot>, string][]) {
    const row = eventRow({ ...sold, ...change }, 'sold', { ...o, vehicleId: 'car-1' });
    assertEquals([row.event_status, row.sale_outcome, 'final_price' in row, row.metadata!.price_withheld_reason], ['sold', 'sold', false, why]);
  }
});
Deno.test('open, past its end, unsold and unclear lots', () => {
  assertEquals(dupontPhase(open, now), 'active');
  assertEquals(dupontPhase({ ...open, endsAt: '2026-12-31T07:59:00.000Z' }, now), 'closing');
  assertEquals(dupontPhase({ ...sold, sold: false }, now), 'ended');
  const row = eventRow({ ...sold, sold: false, unsold: true, printedPrice: null }, 'unsold', { ...o, vehicleId: 'car-1' });
  assertEquals([row.sale_outcome, row.high_bid, row.price_kind, row.sold_at, 'final_price' in row], ['no_sale', 576000, 'high_bid_unsold', null, false]);
});
Deno.test('a sold lot writes one record and the status of the car that is this lot', async () => {
  const s = stub({ vehicles: [CAR] }), r = await landLot(s.sb, sold, o);
  assertEquals([r.action, r.vehicle_id, r.price], ['inserted', 'car-1', 576000]);
  assertEquals(s.writes.map((w) => [w.table, w.op]), [['vehicle_events', 'insert'], ['vehicles', 'update']]);
  assertEquals([s.writes[0].row.price_basis, s.writes[0].row.metadata.price_with_premium], ['hammer', 604800]);
  assertEquals(Object.keys(s.writes[1].row).sort(), ['sale_status', 'updated_at']);
});
Deno.test('a car another house listed gets the record and keeps its status', async () => {
  const s = stub({ vehicles: [{ ...CAR, sale_status: 'not_sold', discovery_url: 'https://bringatrailer.com/listing/x', listing_url: null }] });
  assertEquals((await landLot(s.sb, sold, o)).action, 'inserted');
  assertEquals(s.writes.map((w) => w.table), ['vehicle_events']);
});
Deno.test('another VIN is refused and filed, a car not held is left to the first read', async () => {
  const s = stub({ vehicles: [{ ...CAR, vin: 'ZFF97CMA7M0000000' }] });
  assertEquals([(await landLot(s.sb, sold, o)).action, s.writes.length, s.rpcs.some((c) => c.fn === 'record_revision_item')], ['refused', 0, true]);
  const none = stub({});
  assertEquals([(await landLot(none.sb, sold, o)).action, none.writes.length], ['not_held', 0]);
});
Deno.test('a run reads the home page, the lots past their end and the open lots without a record; a dry run writes nothing', async () => {
  const lots = openDupontLots(fx('home.html'));
  assertEquals([lots.length, lots.some((u) => u.endsWith('-5000'))], [3, false]);
  const s = stub({ vehicles: [CAR], vehicle_events: [
    { source_url: URL_5265, event_status: 'active', ended_at: '2026-12-30T21:00:00Z' }, { source_url: lots[0], event_status: 'active', ended_at: '2027-01-02T21:00:00Z' },
    { source_url: 'https://live.dupontregistry.com/auction/gone-1', event_status: 'active', ended_at: '2026-12-01T21:00:00Z' } ] });
  const asked: string[] = [], waits: number[] = [];
  const read = (u: string) => { asked.push(u); return Promise.resolve({ html: fx(u.endsWith('.com/') ? 'home.html' : 'lot-5265-sold.html'), snapshotId: null }); };
  const out = await run(s.sb, { urls: null, dryRun: true, runId: 't', read, sleep: (ms) => { waits.push(ms); return Promise.resolve(); }, now: () => now });
  assertEquals(asked, ['https://live.dupontregistry.com/', URL_5265, lots[1], lots[2]]);
  assertEquals([waits, out.lots.map((l) => l.action), s.writes.length], [[2000, 2000, 2000], ['would_write', 'unreadable', 'unreadable'], 0]);
});
Deno.test('a refusal ends the run at once', async () => {
  let asked = 0;
  const out = await run(stub({}).sb, { urls: [URL_5265, URL_5265.replace('5265', '5266')], dryRun: false, runId: 't', read: () => { asked++; throw refused('HTTP 403'); }, sleep: () => Promise.resolve() });
  assertEquals([asked, out.stopped, out.lots.length], [1, 'HTTP 403', 0]);
});
