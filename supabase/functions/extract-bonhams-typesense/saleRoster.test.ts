// Run: deno test supabase/functions/extract-bonhams-typesense/saleRoster.test.ts
// Documents carry the fields read from Bonhams' search index on 2026-12-10 (sale 32045, The Zoute Sale, MOT-CAR).
import { readSale, rosterEvent, rosterLot, salesInWindow } from './saleRoster.ts';

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}
const READ = '2026-12-10T20:00:00.000Z';
const SALE = { id: '32045', auctionTitle: 'The Zoute Sale', dates: { start: [{ date: { datetime: '2026-10-11T14:00:00+00:00' } }], end: { datetime: '2026-10-11T21:59:59+00:00' } } };
const lot = (lotId: number, status: string, hammer = 0) => ({ id: `32045-${lotId}`, auctionId: '32045', lotId, slug: `lot-${lotId}`, status,
  price: { hammerPrice: hammer }, hammerTime: { datetime: '2026-10-11T14:00:00+00:00' } });

Deno.test('a sold lot keys to the lot page the walk lands, with its sale key and result', () => {
  equal(rosterLot(lot(174, 'SOLD', 250000), READ), { url: 'https://www.bonhams.com/auction/32045/lot/174/lot-174', sale_event_key: 'bonhams-32045',
    sale_at: '2026-10-11T14:00:00.000Z', lot_kind: 'auto', roster_result: 'sold', read_at: READ });
});

Deno.test('bought in and withdrawn are not sold; a lot before its sale has no result', () => {
  equal(rosterLot(lot(1, 'BI', 65000), READ)?.roster_result, 'not_sold');
  equal(rosterLot(lot(2, 'WD'), READ)?.roster_result, 'not_sold');
  equal(rosterLot({ ...lot(3, 'NEW'), hammerTime: { datetime: '2027-02-05T11:00:00+00:00' } }, READ)?.roster_result, null);
});

Deno.test('the event row: name, first and last day, stated lots', () => {
  equal(rosterEvent(SALE, 74, READ), { sale_event_key: 'bonhams-32045', name: 'The Zoute Sale', starts_on: '2026-10-11', ends_on: '2026-10-11', stated_lots: 74, read_at: READ });
  equal(rosterEvent({ id: '1', dates: { end: { datetime: '2026-10-11' } } }, 3, READ), null);
});

Deno.test('sales are kept by their last day, oldest first', () => {
  const s = (id: string, d: string) => ({ id, dates: { end: { datetime: `${d}T20:00:00+00:00` } } });
  equal(salesInWindow([s('a', '2026-12-01'), s('b', '2026-10-30'), s('c', '2025-01-01')], '2026-10-01', '2027-01-01').map((x) => x.id), ['b', 'a']);
});

Deno.test('a sale read in full is returned; a short read writes nothing', async () => {
  const docs = [lot(1, 'SOLD', 10), lot(2, 'BI')];
  const full = await readSale(async () => ({ found: 2, hits: docs.map((document) => ({ document })) }), SALE, READ);
  equal([full.refused, full.lots.length, full.event?.stated_lots], [null, 2, 2]);
  const short = await readSale(async () => ({ found: 3, hits: docs.map((document) => ({ document })) }), SALE, READ);
  equal([short.refused, short.lots.length, short.event], ['read 2 of 3 lots', 0, null]);
});
