import { assertEquals } from 'jsr:@std/assert@1';
import { eventRowFor, fillOnly, hammerFromBids, saleStatusFor, vehicleColumnsFor } from './landing.ts';
import type { JoopiterLot } from '../_shared/joopiterLot.ts';

const lot = (over: Partial<JoopiterLot> = {}): JoopiterLot => ({
  name: 'Mike Tyson 1996 Lamborghini Diablo VT Roadster', slug: 'lamborghini-mike-tyson-1996-lamborghini-diablo-vt-roadster', auctionSlug: 'icons-rare-and-extraordinary-automobiles',
  url: 'https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles/lamborghini-mike-tyson-1996-lamborghini-diablo-vt-roadster',
  brand: 'LAMBORGHINI', lotNumber: 1, estimateLow: 650000, estimateHigh: 850000, buyersPremiumPct: 25, bastaItemId: 'x', productType: 'Vehicle', isPrivateSale: false,
  lotStatus: null, pagePriceUsd: null, hideFinalPrice: null, year: 1996, make: 'Lamborghini', model: 'Diablo VT Roadster', vin: 'ZA9RU37P5TLA12544', chassisNumber: null,
  engineNumber: 'L522 1589', odometer: { value: 32244, unit: 'km' }, exteriorColor: 'Giallo Fly', interiorColor: 'Nero', engine: '5.7 V12', power: '492 hp', transmission: 'Five-speed manual',
  drive: 'Mid-engine, AWD', description: 'text', ownershipHistory: [], serviceHistory: [], consignor: 'CURATED', images: [], openDate: '2026-11-19T17:00:00Z', closeDate: '2026-12-09T01:02:00Z',
  currentBidUsd: 420000, bids: [{ amountUsd: 380000, date: '2026-11-25T21:30:10Z' }, { amountUsd: 420000, date: '2026-11-30T19:52:02Z' }], uniqueBidders: 3, sourceRef: { bidding: 'basta_presubscription' }, ...over,
});
const ctx = { runId: 'run-1', auctionName: 'ICONS', consignorBusinessId: 'biz-1', now: new Date('2026-12-08T13:00:00Z') };

Deno.test('live lot: active event with the current bid, no final price, lot number cited', () => {
  const e = eventRowFor(lot(), 'live', 'joopiter.com/auctions/a/b', ctx);
  assertEquals([e.event_type, e.event_status, e.current_price, e.final_price, e.sold_at, e.bid_count], ['auction', 'active', 420000, null, null, 2]);
  assertEquals([e.lot_number, e.lot_number_source_url, e.lot_number_run_id], ['1', lot().url, 'run-1']);
  assertEquals(e.ended_at, '2026-12-09T01:02:00.000Z');
  assertEquals(e.seller_identifier, 'CURATED');
  assertEquals((e.metadata as Record<string, unknown>).consignor_business_id, 'biz-1');
});

Deno.test('closed sold lot: hammer is the top bid in the lot ledger, never the page price', () => {
  const l = lot({ lotStatus: 'CLOSED_SOLD', hideFinalPrice: false, pagePriceUsd: 2450000 });
  assertEquals(hammerFromBids(l), 420000);
  const e = eventRowFor(l, 'sold', 'k', ctx);
  assertEquals([e.event_status, e.final_price, e.current_price, e.sold_at], ['sold', 420000, null, '2026-12-09T01:02:00.000Z']);
  assertEquals((e.metadata as Record<string, unknown>).page_price_usd_unverified, 2450000);
});

Deno.test('closed sold lot without a ledger or with the final price hidden lands no price', () => {
  assertEquals(hammerFromBids(lot({ lotStatus: 'CLOSED_SOLD', bids: [] })), null);
  assertEquals(hammerFromBids(lot({ lotStatus: 'CLOSED_SOLD', hideFinalPrice: true })), null);
  assertEquals(hammerFromBids(lot({ lotStatus: null })), null);
  const e = eventRowFor(lot({ lotStatus: 'CLOSED_SOLD', hideFinalPrice: true, bids: [] }), 'sold', 'k', ctx);
  assertEquals([e.event_status, e.final_price, e.sold_at], ['sold', null, null]);
});

Deno.test('bids after the close do not set the hammer', () => {
  const l = lot({ lotStatus: 'CLOSED_SOLD', bids: [{ amountUsd: 100, date: '2026-12-09T01:01:00Z' }, { amountUsd: 999, date: '2026-12-09T05:00:00Z' }] });
  assertEquals(hammerFromBids(l), 100);
});

Deno.test('vehicle columns: km stays km, normalized miles recorded; sale status follows phase', () => {
  const v = vehicleColumnsFor(lot(), 'live', 'run-1');
  assertEquals([v.odometer_reading, v.odometer_unit, v.mileage, v.sale_status], [32244, 'km', 20035, 'auction_live']);
  assertEquals([v.discovery_source, v.auction_source, v.vin, v.auction_end_date], ['joopiter', 'joopiter', 'ZA9RU37P5TLA12544', '2026-12-09']);
  assertEquals(saleStatusFor('ended'), null);
});

Deno.test('fillOnly never overwrites what another source already holds', () => {
  const cand = vehicleColumnsFor(lot(), 'live', 'r');
  const { patch, columns } = fillOnly({ color: 'Red', transmission: null, description: '', mileage: null }, cand);
  assertEquals(patch.color, undefined);
  assertEquals(patch.transmission, 'Five-speed manual');
  assertEquals(patch.description, 'text');
  assertEquals(columns.includes('year') || columns.includes('vin') || columns.includes('discovery_url'), false);
});

Deno.test('fillOnly leaves the odometer alone when another source stored a reading', () => {
  const cand = vehicleColumnsFor(lot(), 'live', 'r');
  const held = fillOnly({ mileage: 1907, odometer_reading: null }, cand);
  assertEquals(Object.keys(held.patch).some((c) => c.startsWith('odometer') || c.startsWith('mileage')), false);
  const empty = fillOnly({ mileage: null, odometer_reading: null }, cand);
  assertEquals([empty.patch.odometer_reading, empty.patch.odometer_unit, empty.patch.mileage], [32244, 'km', 20035]);
});
