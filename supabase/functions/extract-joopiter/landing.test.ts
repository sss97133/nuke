import { assertEquals } from 'jsr:@std/assert@1';
import { eventRowFor, fillOnly, hammerFor, highBidFor, saleStatusFor, vehicleColumnsFor } from './landing.ts';
import type { JoopiterLot } from '../_shared/joopiterLot.ts';
import { patchForLiveRow } from '../_shared/vehicleEventWrite.ts';

const lot = (over: Partial<JoopiterLot> = {}): JoopiterLot => ({
  name: 'Mike Tyson 1996 Lamborghini Diablo VT Roadster', slug: 'lamborghini-mike-tyson-1996-lamborghini-diablo-vt-roadster', auctionSlug: 'icons-rare-and-extraordinary-automobiles',
  url: 'https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles/lamborghini-mike-tyson-1996-lamborghini-diablo-vt-roadster',
  brand: 'LAMBORGHINI', lotNumber: 1, estimateLow: 650000, estimateHigh: 850000, buyersPremiumPct: 25, bastaItemId: 'x', productType: 'Vehicle', isPrivateSale: false,
  lotStatus: null, pagePriceUsd: null, hideFinalPrice: null, year: 1996, make: 'Lamborghini', model: 'Diablo VT Roadster', vin: 'ZA9RU37P5TLA12544', chassisNumber: null,
  engineNumber: 'L522 1589', odometer: { value: 32244, unit: 'km' }, exteriorColor: 'Giallo Fly', interiorColor: 'Nero', engine: '5.7 V12', power: '492 hp', transmission: 'Five-speed manual',
  drive: 'Mid-engine, AWD', description: 'text', ownershipHistory: [], serviceHistory: [], consignor: 'CURATED', images: [], openDate: '2026-11-19T17:00:00Z', closeDate: '2026-12-09T01:02:00Z',
  currentBidUsd: 420000, bids: [{ amountUsd: 380000, date: '2026-11-25T21:30:10Z' }, { amountUsd: 420000, date: '2026-11-30T19:52:02Z' }], uniqueBidders: 3, house: null, sourceRef: { bidding: 'basta_presubscription' }, ...over,
});
const ctx = { runId: 'run-1', auctionName: 'ICONS', consignorBusinessId: 'biz-1', now: new Date('2026-12-08T13:00:00Z') };

Deno.test('live lot: active event with the current bid, no final price, lot number cited', () => {
  const e = eventRowFor(lot(), 'live', 'joopiter.com/auctions/a/b', ctx);
  assertEquals([e.event_type, e.event_status, e.current_price, e.final_price, e.sold_at, e.bid_count], ['auction', 'active', 420000, undefined, null, 2]);
  assertEquals([e.lot_number, e.lot_number_source_url, e.lot_number_run_id], ['1', lot().url, 'run-1']);
  assertEquals(e.ended_at, '2026-12-09T01:02:00.000Z');
  assertEquals(e.seller_identifier, 'CURATED');
  assertEquals((e.metadata as Record<string, unknown>).consignor_business_id, 'biz-1');
});

const soldHouse = { itemStatus: 'ITEM_CLOSED', reserveStatus: 'MET', finalPriceUsd: 700000, wonBidUsd: 700000, wonBidCount: 1 };
const soldLot = (over: Partial<JoopiterLot> = {}) => lot({
  lotStatus: 'CLOSED_SOLD', hideFinalPrice: false, pagePriceUsd: 2450000, house: soldHouse, currentBidUsd: 700000,
  bids: [{ amountUsd: 650000, date: '2026-12-09T00:23:01Z' }, { amountUsd: 700000, date: '2026-12-09T01:01:07Z' }], closeDate: '2026-12-09T01:03:07Z', ...over,
});
const unsoldLot = (over: Partial<JoopiterLot> = {}) => lot({
  lotStatus: 'CLOSED_UNSOLD', house: { itemStatus: 'ITEM_CLOSED', reserveStatus: 'NOT_MET', finalPriceUsd: null, wonBidUsd: null, wonBidCount: 0 }, currentBidUsd: 650000,
  bids: [{ amountUsd: 600000, date: '2026-12-08T16:23:28Z' }, { amountUsd: 650000, date: '2026-12-08T16:57:46Z' }], closeDate: '2026-12-09T01:16:02Z', ...over,
});

Deno.test('sold lot: hammer is the house finalPrice, corroborated by the WON bid; never the page price', () => {
  const l = soldLot();
  assertEquals(hammerFor(l), 700000);
  const e = eventRowFor(l, 'sold', 'k', ctx);
  assertEquals([e.event_status, e.sale_outcome, e.final_price, e.hammer_price, e.price_basis, e.price_kind, e.current_price, e.high_bid], ['sold', 'sold', 700000, 700000, 'hammer', 'sale', null, undefined]);
  assertEquals([e.sold_at, e.sale_outcome_source_url, e.hammer_price_confidence, e.currency_code], ['2026-12-09T01:03:07.000Z', l.url, 'reported', 'USD']);
  assertEquals(typeof e.sale_outcome_evidence, 'string');
  assertEquals([e.extraction_method, e.extraction_run_id, e.sale_outcome_run_id, e.price_basis_run_id], ['extract-joopiter', 'run-1', 'run-1', 'run-1']);
  assertEquals(typeof e.updated_at, 'string');
  assertEquals((e.metadata as Record<string, unknown>).page_price_usd_unverified, 2450000);
  assertEquals((e.metadata as Record<string, unknown>).final_price_basis, 'hammer_final_price_equals_won_bid');
});

Deno.test('sold lot: a final price the WON bid does not corroborate, a hidden price, or no final price lands outcome sold with no price', () => {
  for (const l of [
    soldLot({ house: { ...soldHouse, wonBidUsd: 650000 } }),
    soldLot({ house: { ...soldHouse, finalPriceUsd: 600000 } }),
    soldLot({ hideFinalPrice: true }),
    soldLot({ house: { ...soldHouse, finalPriceUsd: null } }),
    soldLot({ house: null }),
    soldLot({ house: { ...soldHouse, wonBidUsd: null, wonBidCount: 0 }, bids: [{ amountUsd: 650000, date: '2026-12-09T01:01:07Z' }] }),
  ]) {
    assertEquals(hammerFor(l), null);
    const e = eventRowFor(l, 'sold', 'k', ctx);
    assertEquals([e.event_status, e.sale_outcome, e.final_price, e.hammer_price, e.price_basis], ['sold', 'sold', undefined, undefined, undefined]);
    assertEquals(typeof (e.metadata as Record<string, unknown>).price_withheld_reason, 'string');
  }
  // without a WON flag the top eligible bid corroborates
  assertEquals(hammerFor(soldLot({ house: { ...soldHouse, wonBidUsd: null, wonBidCount: 0 } })), 700000);
  assertEquals(hammerFor(lot({ lotStatus: null, house: soldHouse })), null);
});

Deno.test('unsold lot: no_sale, high bid = top eligible bid, no hammer or final price', () => {
  const l = unsoldLot();
  assertEquals(highBidFor(l), 650000);
  const e = eventRowFor(l, 'unsold', 'k', ctx);
  assertEquals([e.event_status, e.sale_outcome, e.high_bid, e.high_bid_currency, e.price_kind, e.current_price], ['unsold', 'no_sale', 650000, 'USD', 'high_bid_unsold', 650000]);
  assertEquals([e.final_price, e.hammer_price, e.price_basis, e.sold_at], [undefined, undefined, undefined, null]);
  assertEquals([e.ended_at, e.sale_outcome_source_url], ['2026-12-09T01:16:02.000Z', l.url]);
});

Deno.test('unsold lot: bids after the close are not eligible, and a house current bid that disagrees lands no high bid', () => {
  assertEquals(highBidFor(unsoldLot({ currentBidUsd: null, bids: [{ amountUsd: 600000, date: '2026-12-09T01:15:00Z' }, { amountUsd: 999999, date: '2026-12-09T05:00:00Z' }] })), 600000);
  assertEquals(highBidFor(unsoldLot({ currentBidUsd: 640000 })), null);
  assertEquals(highBidFor(unsoldLot({ bids: [], currentBidUsd: null })), null);
  assertEquals(highBidFor(soldLot()), null);
  const e = eventRowFor(unsoldLot({ bids: [], currentBidUsd: null }), 'unsold', 'k', ctx);
  assertEquals([e.sale_outcome, e.high_bid, e.price_kind], ['no_sale', undefined, undefined]);
});

Deno.test('live lot rows carry no outcome columns; saleStatus follows the phase', () => {
  const e = eventRowFor(lot(), 'live', 'k', ctx);
  assertEquals([e.sale_outcome, e.final_price, e.hammer_price, e.high_bid], [undefined, undefined, undefined, undefined]);
  assertEquals([saleStatusFor('sold'), saleStatusFor('unsold'), saleStatusFor('live')], ['sold', 'not_sold', 'auction_live']);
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

Deno.test('a re-run of a known live row updates it in place: outcome and prices, sold_at filled, extraction_run_id and updated_at advance, other writers\' metadata kept', () => {
  const live = { id: 'e1', metadata: { house_lot_status: null, other_writer: 'kept', created_run_id: 'run-0' }, sold_at: null, ended_at: '2026-12-09T01:02:00Z' };
  const row = { ...eventRowFor(soldLot(), 'sold', 'k', ctx), vehicle_id: 'v1' };
  const { patch, locked } = patchForLiveRow(live, row);
  assertEquals(locked, false);
  assertEquals([patch.event_status, patch.sale_outcome, patch.final_price, patch.hammer_price, patch.price_basis], ['sold', 'sold', 700000, 700000, 'hammer']);
  assertEquals([patch.extraction_run_id, patch.extraction_method, patch.sold_at], ['run-1', 'extract-joopiter', '2026-12-09T01:03:07.000Z']);
  assertEquals(typeof patch.updated_at, 'string');
  assertEquals('ended_at' in patch, false); // a stated end clock is fill-only
  assertEquals([(patch.metadata as Record<string, unknown>).other_writer, (patch.metadata as Record<string, unknown>).created_run_id], ['kept', 'run-0']);
});

Deno.test('listed private-sale lot: an active listing, no clocks, no price, no outcome; the Basta placeholder close is never an end date', () => {
  const l = lot({ isPrivateSale: true, estimateLow: 2500000, estimateHigh: 3500000, bids: [], currentBidUsd: null, house: null, openDate: '2026-05-12T14:00:00Z', closeDate: null, lotNumber: 1,
    listing: { itemStatus: 'ITEM_OPEN', openDate: '2026-05-12T14:00:00Z' }, sourceRef: { bidding: 'basta_public_api' } });
  assertEquals(saleStatusFor('listed'), null);
  const e = eventRowFor(l, 'listed', 'k', ctx);
  assertEquals([e.event_type, e.event_status, e.started_at, e.ended_at, e.sold_at], ['listing', 'active', '2026-05-12T14:00:00.000Z', null, null]);
  assertEquals([e.current_price, e.final_price, e.hammer_price, e.high_bid, e.sale_outcome, e.bid_count], [null, undefined, undefined, undefined, undefined, 0]);
  const m = e.metadata as Record<string, unknown>;
  assertEquals([m.private_sale, m.house_item_status, m.estimate_low, m.estimate_high], [true, 'ITEM_OPEN', 2500000, 3500000]);
});
