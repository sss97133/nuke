// Pure mapping from a Collecting Cars sold-index document to the rows the settlement writes. Tested in results.test.ts.
import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";

export const PLATFORM = "collecting_cars";
export const WRITER = "collecting-cars-results";

export interface CcSoldDocument {
  auctionId: number;
  slug: string;
  title?: string;
  makeName?: string;
  modelName?: string;
  productYear?: string;
  mainImageUrl?: string;
  priceSold?: number | null;
  currentBid?: number | null;
  noBids?: number | null;
  isSoldPriceHidden?: boolean;
  currencyCode?: string | null;
  dtAuctionEndedUTC?: string | null;
  dtSoldUTC?: string | null;
  priceNormalisedUSD?: number | null;
  reserveMet?: boolean | null;
  noReserve?: boolean | string | null;
  lotType?: string;
}

/** "YYYY-MM-DD HH:MM:SS" in UTC with no zone mark (the house's format) to ISO, or null. */
export function ccTime(s: string | null | undefined): string | null {
  if (typeof s !== "string" || !/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}$/.test(s)) return null;
  const t = Date.parse(`${s.replace(" ", "T")}Z`);
  return Number.isFinite(t) ? new Date(t).toISOString() : null;
}

export const lotUrl = (d: CcSoldDocument) => `https://collectingcars.com/for-sale/${d.slug}`;
export const validDoc = (d: CcSoldDocument) =>
  d != null && Number.isSafeInteger(d.auctionId) && d.auctionId > 0 && typeof d.slug === "string"
  && /^[a-zA-Z0-9+-]+$/.test(d.slug) && (d.lotType === undefined || d.lotType === "car")
  && ccTime(d.dtSoldUTC ?? d.dtAuctionEndedUTC) !== null;

export function currencyOf(d: CcSoldDocument): string | null {
  const c = typeof d.currencyCode === "string" ? d.currencyCode.trim().toUpperCase() : "";
  return /^[A-Z]{3}$/.test(c) ? c : null;
}

/** The hammer the house publishes, in its own currency; null when hidden or absent. */
export function soldPrice(d: CcSoldDocument): number | null {
  if (d.isSoldPriceHidden === true) return null;
  return typeof d.priceSold === "number" && Number.isFinite(d.priceSold) && d.priceSold > 0 ? d.priceSold : null;
}

/** A vehicles row for a sold lot Nuke never saw live, in upsert_live_auction_vehicles' payload shape. */
export function vehicleRow(d: CcSoldDocument, readAt: string) {
  const year = d.productYear ? parseInt(d.productYear, 10) : NaN;
  return {
    listing_url: lotUrl(d),
    title: d.title ?? null,
    year: Number.isFinite(year) ? year : null,
    make: d.makeName || null,
    model: d.modelName || null,
    auction_status: "ended",
    sale_status: "ended", // the sale itself is set by the verified event below (sync_vehicle_sale_price_from_verified_event)
    auction_end_date: ccTime(d.dtAuctionEndedUTC),
    sale_price: null,
    primary_image_url: d.mainImageUrl || undefined,
    platform_source: "collecting-cars",
    origin_metadata: {
      platform: "collecting-cars", external_id: String(d.auctionId), currency: currencyOf(d),
      source: "typesense_production_listings_sold", slug: d.slug, auction_id: d.auctionId, synced_at: readAt,
    },
    updated_at: readAt,
  };
}

/** The sold vehicle_events row. A shown price is 'verified' against the house's own sold index, which lets the
 * existing trigger carry it to the vehicle with fx; a hidden price is still a sale, written without a price. */
export function soldEventRow(d: CcSoldDocument, vehicleId: string, readAt: string, runId: string) {
  const url = lotUrl(d);
  const price = soldPrice(d);
  const cur = currencyOf(d);
  const bid = typeof d.currentBid === "number" && d.currentBid > 0 ? d.currentBid : null;
  return {
    vehicle_id: vehicleId,
    source_platform: PLATFORM,
    source_listing_id: normalizeListingUrlKey(url),
    source_url: url,
    event_type: "auction",
    event_status: "sold",
    sold_at: ccTime(d.dtSoldUTC) ?? ccTime(d.dtAuctionEndedUTC),
    ended_at: ccTime(d.dtAuctionEndedUTC) ?? ccTime(d.dtSoldUTC),
    final_price: price,
    current_price: price ?? bid,
    currency_code: cur,
    currency_source: cur ? "collectingcars typesense currencyCode" : null,
    high_bid: bid,
    high_bid_currency: bid != null ? cur : null,
    bid_count: Number.isSafeInteger(d.noBids) ? d.noBids : null,
    price_kind: price != null ? "sale" : "unknown",
    price_kind_source: "collectingcars typesense stage=sold",
    sale_type: "online",
    lot_category: "car",
    price_verification: price != null && cur ? "verified" : null,
    price_verification_source: price != null && cur ? `collectingcars typesense production_listings stage=sold auctionId=${d.auctionId}` : null,
    price_verification_run_id: price != null && cur ? runId : null,
    price_verification_at: price != null && cur ? readAt : null,
    metadata: {
      cc_result: {
        auction_id: d.auctionId, price_sold: price, price_hidden: d.isSoldPriceHidden === true, currency: cur,
        price_normalised_usd_by_house: d.priceNormalisedUSD ?? null, reserve_met: d.reserveMet ?? null,
        no_reserve: d.noReserve === true || d.noReserve === "true", read_at: readAt,
        basis: "the house's sold index (Typesense production_listings, stage sold)",
      },
    },
  };
}

/** The slug of a Collecting Cars lot URL (https://collectingcars.com/for-sale/<slug>), or null. */
export function slugOfLot(url: string | null | undefined): string | null {
  const m = /^https?:\/\/(?:www\.)?collectingcars\.com\/for-sale\/([a-z0-9][a-z0-9-]*)\/?(?:[?#].*)?$/i.exec(url ?? "");
  return m ? m[1].toLowerCase() : null;
}

export interface CcClosedEvent {
  vehicle_id: string; source_listing_id: string | null; source_url: string; ended_at: string | null;
  current_price: number | null; high_bid: number | null; bid_count: number | null; currency_code: string | null;
}

/**
 * A lot Nuke followed that closed at least `settleMs` ago and is absent from the house's index is recorded as not sold.
 * The index lists a lot as sold, live or coming soon only, so an ended lot with no sold record is a no-sale (or a
 * withdrawn lot, which the index does not distinguish). The high bid is the last one Nuke read before the close; it can
 * miss bids placed in the final minutes, and the metadata says so. The row is keyed like the sold row, so a later sale
 * (an accepted post-auction offer) still replaces it through the sold path.
 */
export function unsoldEventRow(e: CcClosedEvent, readAt: string, runId: string) {
  const bid = typeof e.high_bid === "number" && e.high_bid > 0 ? e.high_bid : (typeof e.current_price === "number" && e.current_price > 0 ? e.current_price : null);
  return {
    vehicle_id: e.vehicle_id,
    source_platform: PLATFORM,
    source_listing_id: e.source_listing_id ?? normalizeListingUrlKey(e.source_url),
    source_url: e.source_url,
    event_type: "auction",
    event_status: "unsold",
    ended_at: e.ended_at,
    final_price: null,
    high_bid: bid,
    high_bid_currency: bid != null ? e.currency_code : null,
    price_kind: bid != null ? "high_bid_unsold" : "unknown",
    price_kind_source: "collectingcars typesense: closed lot absent from the sold index",
    sale_type: "online",
    lot_category: "car",
    metadata: {
      cc_result: {
        outcome: "not_sold", read_at: readAt, run_id: runId,
        basis: "closed at least the settle window ago and absent from the house's index (Typesense production_listings lists sold, live and coming soon lots only); a withdrawn lot looks the same",
        high_bid_basis: "the last bid Nuke read before the close; it can miss bids placed in the final minutes",
      },
    },
  };
}
