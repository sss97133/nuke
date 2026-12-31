import { sha256Hex, vinCheckDigitOk } from "../_shared/batAuctionRecord.ts";
import { aspectsOf, canonicalUrl, linkVin, priceOf } from "../extract-ebay-motors/browseMap.ts";

export type AdPin = { snapshot_id: string; html_sha256: string };
export function adPins(value: unknown): value is AdPin[] {
  return Array.isArray(value) && value.length >= 1 && value.length <= 2 &&
    value.every(p => p && typeof p.snapshot_id === "string" && typeof p.html_sha256 === "string" &&
      /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(p.snapshot_id) && /^[a-f0-9]{64}$/.test(p.html_sha256)) &&
    new Set(value.map(p => p.snapshot_id)).size === value.length;
}

function fixed(options: unknown) {
  return Array.isArray(options) && options.length === 2 && options.includes("FIXED_PRICE") && options.includes("BEST_OFFER");
}

// No inference that an ad is still available or that it sold. Its fixed
// ask and identifiers must agree across the retained getItem response,
// its original observation and the existing listing event. An ended ad
// can only precede the auction. The other must have been posted later.
export async function corroborateAd(
  v: { id: string; vin: string; year: number; make: string; model: string },
  closed: string, pin: AdPin, e: any, s: any, o: any,
) {
  const id = e.source_listing_id, at = e.metadata, raw = o.extraction_metadata?.raw;
  const url = "https://www.ebay.com/itm/" + id;
  if (!/^[0-9]{12}$/.test(id) || !e.id || e.vehicle_id !== v.id || e.source_url !== url ||
      e.event_type !== "listing" || e.source_platform !== "ebay_motors" || !["active", "ended"].includes(e.event_status) ||
      e.duplicate_of_event_id || e.merged_from_vehicle_id || e.source_suspect?.length || e.identity_check != null ||
      e.sale_truth_role != null || e.price_basis_conflict || e.price_verification != null || e.sold_at || e.final_price != null ||
      e.high_bid != null || e.sale_outcome != null || (e.bid_count ?? 0) !== 0 || e.currency_code !== "USD" ||
      !Number.isSafeInteger(e.current_price) || e.current_price <= 0 ||
      !at || at.withdrawn_at || at.post_auction_sale || at.price_kind !== "buy_it_now" || at.currency !== "USD" ||
      !fixed(at.buying_options) || at.item_id !== "v1|" + id + "|0" || at.listing_vin !== v.vin ||
      at.snapshot_id !== pin.snapshot_id || s.id !== pin.snapshot_id || s.listing_url !== url ||
      s.platform !== "ebay_motors" || s.fetch_method !== "ebay_browse_getItem" || s.success !== true ||
      s.http_status !== 200 || s.metadata?.api !== "buy/browse/v1/item" || s.metadata?.marketplace !== "EBAY_MOTORS_US" ||
      s.metadata?.caller !== "extract-ebay-motors" || s.metadata?.redacted || s.metadata?.withdrawn_at ||
      (s.metadata.vehicle_id != null && s.metadata.vehicle_id !== v.id) || s.metadata.vehicle_matched === false ||
      !s.html || s.html_sha256 !== pin.html_sha256 || await sha256Hex(s.html) !== pin.html_sha256 ||
      !o.id || at.observation_id !== o.id || o.vehicle_id !== v.id || o.kind !== "listing" || o.is_superseded !== false ||
      o.source_url !== url || o.source_identifier !== id || o.extraction_method !== "ebay_browse_api_v1" ||
      o.observed_at !== s.fetched_at || !(Date.parse(s.fetched_at) <= Date.now()) ||
      o.structured_data?.vin !== v.vin || o.structured_data?.make !== v.make || o.structured_data?.model !== v.model ||
      o.structured_data?.year !== v.year || raw?.snapshot_id !== s.id || raw.item_id !== at.item_id ||
      raw.listing_vin?.vin !== v.vin || raw.listing_vin?.modern !== true || raw.price?.amount !== e.current_price ||
      raw.price?.kind !== "buy_it_now" || raw.price?.currency !== "USD") return null;
  let item;
  try { item = JSON.parse(s.html); } catch { return null; }
  if (!item || item.itemId !== at.item_id || item.legacyItemId !== id || canonicalUrl(item) !== url ||
      typeof item.itemWebUrl !== "string" ||
      /^https:\/\/(?:api|www)\.ebay\.com\/itm\/(?:[a-zA-Z0-9_!%-]+\/)?([0-9]{12})(?:\?[^#\s]*)?$/.exec(item.itemWebUrl)?.[1] !== id ||
      item.listingMarketplaceId !== "EBAY_MOTORS_US" || !fixed(item.buyingOptions) ||
      item.currentBidPrice || item.bidCount || item.price?.currency !== "USD" || item.price?.convertedFromCurrency ||
      item.price.convertedFromValue != null || typeof item.price.value !== "string" || !/^[1-9]\d*(?:\.00)?$/.test(item.price.value) ||
      priceOf(item).amount !== e.current_price || item.title !== raw.title ||
      typeof item.title !== "string" || !item.title.startsWith([v.year, v.make, v.model, ""].join(" ")) ||
      item.itemCreationDate !== at.listing_posted_at || item.itemCreationDate !== raw.listing_posted_at ||
      item.itemEndDate !== at.listing_ends_at || item.itemEndDate !== raw.listing_ends_at ||
      !Array.isArray(item.localizedAspects) || !vinCheckDigitOk(v.vin) || linkVin(v.vin, v.year)?.grade !== "vin17") return null;
  // Use the source reader's normalization but require exactly one answer
  // per field, including aliases. A first-match lookup hides contradictions.
  const fields = new Map<string, string>();
  for (const p of item.localizedAspects) {
    if (typeof p?.name !== "string" || typeof p.value !== "string") return null;
    const [label] = Object.keys(aspectsOf({ localizedAspects: [p] }));
    const name = label === "vehicle identification number" ? "vin" : label;
    if (!["vin", "year", "make", "model"].includes(name)) continue;
    if (fields.has(name)) return null;
    fields.set(name, p.value);
  }
  if (fields.get("vin") !== v.vin || fields.get("year") !== String(v.year) ||
      fields.get("make") !== v.make || fields.get("model") !== v.model) return null;
  const start = Date.parse(item.itemCreationDate), end = Date.parse(item.itemEndDate), close = Date.parse(closed);
  const read = Date.parse(s.fetched_at);
  if (!(start < end && start <= read) || (e.event_status === "ended"
    ? !(end < close && read < close && Date.parse(e.ended_at) >= end)
    : !(close < start && read < end && e.ended_at == null))) return null;
  return { event_id: e.id as string, snapshot_id: s.id as string, html_sha256: pin.html_sha256,
    listing_id: id as string, observation_id: o.id as string };
}
