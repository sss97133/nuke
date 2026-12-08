// What a Joopiter lot becomes in Nuke's tables. Pure: no reads, no writes (the caller does both), so the mapping is tested.
import { odometerColumns } from '../_shared/odometer.ts';
import { lotPhase, type JoopiterLot } from '../_shared/joopiterLot.ts';
import type { VehicleEventRow } from '../_shared/vehicleEventWrite.ts';

export const PLATFORM = 'joopiter';
export const WRITER = 'extract-joopiter';
export const VERSION = '1.0.0';

export type Phase = NonNullable<ReturnType<typeof lotPhase>>;

/** vehicles.sale_status vocabulary shared with the other live-auction sources. */
export function saleStatusFor(phase: Phase): string | null {
  return phase === 'live' ? 'auction_live' : phase === 'upcoming' ? 'upcoming' : phase === 'sold' ? 'sold' : phase === 'unsold' ? 'not_sold' : null;
}

/** vehicle_events.event_status: the values the Broad Arrow / Collecting Cars landers write. */
export function eventStatusFor(phase: Phase): string {
  return phase === 'live' ? 'active' : phase === 'unsold' ? 'unsold' : phase;
}

/**
 * The hammer price of a closed, sold lot, from the lot's own bid ledger: the highest bid placed at or before the close.
 * The page's Shopify product price is NOT used: for Michael Jordan's Ferrari it reads $2,450,000 while the house and the
 * press report $2,700,000 (hammer plus premium or not is not stated on the page), so a price the page cannot explain is
 * left null rather than guessed. Null unless the lot is CLOSED_SOLD, the house shows its final price, and bids exist.
 */
export function hammerFromBids(lot: Pick<JoopiterLot, 'lotStatus' | 'bids' | 'closeDate' | 'hideFinalPrice'>): number | null {
  if (lot.lotStatus !== 'CLOSED_SOLD' || lot.hideFinalPrice === true || !lot.bids.length) return null;
  const close = lot.closeDate ? Date.parse(lot.closeDate) : NaN;
  const eligible = lot.bids.filter((b) => !Number.isFinite(close) || Date.parse(b.date) <= close + 60_000);
  if (!eligible.length) return null;
  return Math.max(...eligible.map((b) => b.amountUsd));
}

export interface EventContext { runId: string; auctionName: string | null; consignorBusinessId: string | null; now: Date; vehicleFill?: { columns: string[]; values: Record<string, unknown> } | null }

/** The vehicle_events row for a lot (the auction episode). vehicle_id is added by the caller. */
export function eventRowFor(lot: JoopiterLot, phase: Phase, listingKey: string, ctx: EventContext): VehicleEventRow {
  const hammer = phase === 'sold' ? hammerFromBids(lot) : null;
  const closeIso = lot.closeDate ? new Date(lot.closeDate).toISOString() : null;
  return {
    vehicle_id: null,
    source_platform: PLATFORM,
    event_type: 'auction',
    source_url: lot.url,
    source_listing_id: listingKey,
    event_status: eventStatusFor(phase),
    started_at: lot.openDate ? new Date(lot.openDate).toISOString() : null,
    ended_at: phase === 'upcoming' || phase === 'live' || phase === 'ended' || phase === 'sold' || phase === 'unsold' ? closeIso : null,
    sold_at: phase === 'sold' && hammer != null ? closeIso : null,
    current_price: phase === 'live' || phase === 'upcoming' ? lot.currentBidUsd : null,
    final_price: hammer,
    bid_count: lot.bids.length,
    currency_code: 'USD',
    seller_identifier: lot.consignor,
    lot_number: lot.lotNumber != null ? String(lot.lotNumber) : null,
    lot_number_source_url: lot.lotNumber != null ? lot.url : null,
    lot_number_run_id: lot.lotNumber != null ? ctx.runId : null,
    lot_number_read_at: lot.lotNumber != null ? ctx.now.toISOString() : null,
    extractor_version: `${WRITER}:${VERSION}`,
    metadata: {
      auction_name: ctx.auctionName,
      auction_slug: lot.auctionSlug,
      lot_number: lot.lotNumber,
      estimate_low: lot.estimateLow,
      estimate_high: lot.estimateHigh,
      buyers_premium_pct: lot.buyersPremiumPct,
      house_lot_status: lot.lotStatus,
      unique_bidders: lot.uniqueBidders,
      bidding_source: lot.sourceRef.bidding,
      basta_item_id: lot.bastaItemId,
      chassis_number: lot.chassisNumber ?? lot.vin,
      engine_number: lot.engineNumber,
      consignor: lot.consignor,
      consignor_business_id: lot.consignor ? ctx.consignorBusinessId : null,
      final_price_basis: hammer != null ? 'hammer_from_basta_bid_ledger' : null,
      page_price_usd_unverified: lot.pagePriceUsd,
      hide_final_price: lot.hideFinalPrice,
      last_run_id: ctx.runId,
      ...(ctx.vehicleFill ? { vehicle_fill: { run_id: ctx.runId, ...ctx.vehicleFill } } : {}),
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
