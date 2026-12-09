// What a Joopiter lot becomes in Nuke's tables. Pure: no reads, no writes (the caller does both), so the mapping is tested.
import { odometerColumns } from '../_shared/odometer.ts';
import { lotPhase, type JoopiterLot } from '../_shared/joopiterLot.ts';
import type { VehicleEventRow } from '../_shared/vehicleEventWrite.ts';

export const PLATFORM = 'joopiter';
export const WRITER = 'extract-joopiter';
export const VERSION = '1.2.0';

export type Phase = NonNullable<ReturnType<typeof lotPhase>>;

/** vehicles.sale_status vocabulary shared with the other live-auction sources. */
export function saleStatusFor(phase: Phase): string | null {
  return phase === 'live' ? 'auction_live' : phase === 'upcoming' ? 'upcoming' : phase === 'sold' ? 'sold' : phase === 'unsold' ? 'not_sold' : null;
}

/** vehicle_events.event_status: the values the Broad Arrow / Collecting Cars landers write. */
export function eventStatusFor(phase: Phase): string {
  return phase === 'live' || phase === 'listed' ? 'active' : phase === 'unsold' ? 'unsold' : phase;
}

const eligibleBids = (lot: Pick<JoopiterLot, 'bids' | 'closeDate'>) => {
  const close = lot.closeDate ? Date.parse(lot.closeDate) : NaN;
  return lot.bids.filter((b) => !Number.isFinite(close) || Date.parse(b.date) <= close + 60_000);
};

/**
 * The hammer price of a closed, sold lot. It is the house's own `finalPrice` (Basta, cents / 100) and it lands only when the
 * lot's bid ledger agrees: the bid flagged WON (else the highest eligible bid) must equal it. A page that cannot corroborate its
 * own final price, or a lot whose final price the house hides, lands no price. The Shopify product price of a single-lot sale is
 * never used: for Michael Jordan's Ferrari it reads $2,450,000 while the press reports $2,700,000, so a price the page cannot
 * explain stays null. Joopiter charges the buyer's premium on top of the hammer, so this is the hammer, never premium-inclusive.
 */
export function hammerFor(lot: Pick<JoopiterLot, 'lotStatus' | 'bids' | 'closeDate' | 'hideFinalPrice' | 'house'>): number | null {
  if (lot.lotStatus !== 'CLOSED_SOLD' || lot.hideFinalPrice === true) return null;
  const final = lot.house?.finalPriceUsd;
  if (final == null || !(final > 0)) return null;
  const top = Math.max(0, ...eligibleBids(lot).map((b) => b.amountUsd));
  const won = lot.house?.wonBidUsd != null && lot.house.wonBidCount === 1 ? lot.house.wonBidUsd : null;
  const ledger = won ?? (top > 0 ? top : null);
  return ledger != null && ledger === final ? final : null;
}

/** The high bid of a closed, unsold lot: the top eligible bid in the lot's ledger (at or before the close), and only when the house's own current bid agrees. */
export function highBidFor(lot: Pick<JoopiterLot, 'lotStatus' | 'bids' | 'closeDate' | 'currentBidUsd'>): number | null {
  if (lot.lotStatus !== 'CLOSED_UNSOLD') return null;
  const el = eligibleBids(lot);
  if (!el.length) return null;
  const top = Math.max(...el.map((b) => b.amountUsd));
  return lot.currentBidUsd != null && lot.currentBidUsd !== top ? null : top;
}

export interface EventContext { runId: string; auctionName: string | null; consignorBusinessId: string | null; now: Date; vehicleFill?: { columns: string[]; values: Record<string, unknown> } | null; vehicleSaleStatus?: { from: string | null; to: string } | null }

/** Event columns that state the outcome. Written only when the page states them (never as null over a value another run cited). */
export const OUTCOME_COLUMNS = ['sale_outcome', 'sale_outcome_source_url', 'sale_outcome_evidence', 'sale_outcome_run_id', 'sale_outcome_observed_at', 'final_price', 'hammer_price', 'hammer_price_source', 'hammer_price_confidence', 'price_basis', 'price_basis_run_id', 'price_kind', 'price_kind_source', 'high_bid', 'high_bid_currency'] as const;

/** The vehicle_events row for a lot (the auction episode). vehicle_id is added by the caller. */
export function eventRowFor(lot: JoopiterLot, phase: Phase, listingKey: string, ctx: EventContext): VehicleEventRow {
  const hammer = phase === 'sold' ? hammerFor(lot) : null;
  const highBid = phase === 'unsold' ? highBidFor(lot) : null;
  const closeIso = lot.closeDate ? new Date(lot.closeDate).toISOString() : null;
  const nowIso = ctx.now.toISOString();
  const h = lot.house;
  // Same conventions as the Collecting Cars rows: sold = sale_outcome sold + price_basis hammer + price_kind sale; unsold = sale_outcome
  // no_sale + price_kind high_bid_unsold with the top bid (also in current_price). sale_outcome is typed and cited (url + evidence).
  const evidence = h ? `Joopiter lot page preSubscriptionData: status=${h.itemStatus} reserveStatus=${h.reserveStatus}${h.finalPriceUsd != null ? ` finalPrice=${Math.round(h.finalPriceUsd * 100)} (cents)` : ''}` : `Joopiter lot page: lot_status=${lot.lotStatus}`;
  const outcome: Record<string, unknown> = {};
  if (phase === 'sold' || phase === 'unsold') {
    Object.assign(outcome, {
      sale_outcome: phase === 'sold' ? 'sold' : 'no_sale', sale_outcome_source_url: lot.url, sale_outcome_evidence: evidence, sale_outcome_run_id: ctx.runId, sale_outcome_observed_at: nowIso,
    });
  }
  if (hammer != null) {
    Object.assign(outcome, {
      final_price: hammer, hammer_price: hammer, price_basis: 'hammer', price_basis_run_id: ctx.runId, price_kind: 'sale',
      price_kind_source: `${WRITER}:${VERSION}: ITEM_CLOSED reserve MET, finalPrice equals the WON bid in the lot's Basta ledger`,
      hammer_price_source: 'joopiter lot page preSubscriptionData.finalPrice, equal to the WON bid; buyer premium is charged on top (Joopiter FAQ)', hammer_price_confidence: 'reported',
    });
  }
  if (highBid != null) {
    Object.assign(outcome, {
      high_bid: highBid, high_bid_currency: 'USD', price_kind: 'high_bid_unsold',
      price_kind_source: `${WRITER}:${VERSION}: ITEM_CLOSED reserve NOT_MET, top bid in the lot's Basta ledger at or before the close`,
    });
  }
  return {
    vehicle_id: null,
    source_platform: PLATFORM,
    event_type: phase === 'listed' ? 'listing' : 'auction',
    source_url: lot.url,
    source_listing_id: listingKey,
    event_status: eventStatusFor(phase),
    started_at: lot.openDate ? new Date(lot.openDate).toISOString() : null,
    ended_at: phase === 'upcoming' || phase === 'live' || phase === 'ended' || phase === 'sold' || phase === 'unsold' ? closeIso : null,
    sold_at: phase === 'sold' ? closeIso : null,
    current_price: phase === 'live' || phase === 'upcoming' ? lot.currentBidUsd : phase === 'unsold' ? highBid : null,
    ...outcome,
    bid_count: lot.bids.length,
    currency_code: 'USD',
    seller_identifier: lot.consignor,
    lot_number: lot.lotNumber != null ? String(lot.lotNumber) : null,
    lot_number_source_url: lot.lotNumber != null ? lot.url : null,
    lot_number_run_id: lot.lotNumber != null ? ctx.runId : null,
    lot_number_read_at: lot.lotNumber != null ? nowIso : null,
    extraction_method: WRITER,
    extraction_run_id: ctx.runId,
    updated_at: nowIso,
    extractor_version: `${WRITER}:${VERSION}`,
    metadata: {
      auction_name: ctx.auctionName,
      auction_slug: lot.auctionSlug,
      lot_number: lot.lotNumber,
      estimate_low: lot.estimateLow,
      estimate_high: lot.estimateHigh,
      buyers_premium_pct: lot.buyersPremiumPct,
      house_lot_status: lot.lotStatus,
      house_item_status: h?.itemStatus ?? lot.listing?.itemStatus ?? null,
      private_sale: lot.isPrivateSale,
      house_reserve_status: h?.reserveStatus ?? null,
      house_final_price_usd: h?.finalPriceUsd ?? null,
      house_won_bid_usd: h?.wonBidUsd ?? null,
      unique_bidders: lot.uniqueBidders,
      bidding_source: lot.sourceRef.bidding,
      basta_item_id: lot.bastaItemId,
      chassis_number: lot.chassisNumber ?? lot.vin,
      engine_number: lot.engineNumber,
      consignor: lot.consignor,
      consignor_business_id: lot.consignor ? ctx.consignorBusinessId : null,
      final_price_basis: hammer != null ? 'hammer_final_price_equals_won_bid' : null,
      price_withheld_reason: phase === 'sold' && hammer == null ? (lot.hideFinalPrice === true ? 'house hides final price' : h?.finalPriceUsd == null ? 'page states no final price' : 'final price and WON bid disagree') : null,
      page_price_usd_unverified: lot.pagePriceUsd,
      hide_final_price: lot.hideFinalPrice,
      last_run_id: ctx.runId,
      ...(ctx.vehicleFill ? { vehicle_fill: { run_id: ctx.runId, ...ctx.vehicleFill } } : {}),
      ...(ctx.vehicleSaleStatus ? { vehicle_sale_status: { run_id: ctx.runId, ...ctx.vehicleSaleStatus } } : {}),
    },
  };
}

/** The vehicles columns this lot can state. Used whole for a new vehicle, fill-only on an existing one. */
export function vehicleColumnsFor(lot: JoopiterLot, phase: Phase, runId: string): Record<string, unknown> {
  return {
    year: lot.year,
    make: lot.make,
    model: lot.model,
    vin: lot.vin ?? lot.chassisNumber,
    ...odometerColumns(lot.odometer, WRITER, lot.url),
    color: lot.exteriorColor,
    interior_color: lot.interiorColor,
    transmission: lot.transmission,
    drivetrain: lot.drive,
    engine_type: lot.engine,
    description: lot.description,
    listing_url: lot.url,
    discovery_url: lot.url,
    discovery_source: PLATFORM,
    profile_origin: 'joopiter_import',
    auction_source: PLATFORM,
    sale_status: saleStatusFor(phase),
    auction_end_date: lot.closeDate ? lot.closeDate.slice(0, 10) : null,
    is_public: true,
    status: 'active',
    extractor_version: `${WRITER}:${VERSION}`,
    origin_metadata: {
      source: 'joopiter_import',
      joopiter_run_id: runId,
      auction_slug: lot.auctionSlug,
      lot_number: lot.lotNumber,
      estimate_low: lot.estimateLow,
      estimate_high: lot.estimateHigh,
      consignor: lot.consignor,
      imported_at: new Date().toISOString(),
    },
  };
}

/** Columns safe to set on a vehicle that already exists (held by another source): only where it holds nothing yet. Identity and listing keys are never filled here. */
const FILLABLE = ['mileage', 'odometer_reading', 'odometer_unit', 'odometer_source_url', 'mileage_normalized_miles', 'mileage_normalized_method', 'mileage_normalized_confidence', 'mileage_normalized_source', 'color', 'interior_color', 'transmission', 'drivetrain', 'engine_type', 'description'] as const;

/** One reading, several columns: filled together or not at all, and never beside a reading another source already stored (it would pair a km figure with someone else's miles). */
const ODOMETER_GROUP = ['mileage', 'odometer_reading', 'odometer_unit', 'odometer_source_url', 'mileage_normalized_miles', 'mileage_normalized_method', 'mileage_normalized_confidence', 'mileage_normalized_source'];
const isEmpty = (v: unknown) => v === null || v === undefined || v === '';

export function fillOnly(existing: Record<string, unknown>, candidate: Record<string, unknown>): { patch: Record<string, unknown>; columns: string[] } {
  const patch: Record<string, unknown> = {};
  const readingHeld = !isEmpty(existing.mileage) || !isEmpty(existing.odometer_reading);
  for (const c of FILLABLE) {
    if (ODOMETER_GROUP.includes(c) && readingHeld) continue;
    if (isEmpty(existing[c]) && !isEmpty(candidate[c])) patch[c] = candidate[c];
  }
  return { patch, columns: Object.keys(patch) };
}

export const FILLABLE_COLUMNS: readonly string[] = FILLABLE;
