// A closed auction's final bid survives a later sale. A price displayed in the
// publisher's result line can therefore differ from current_bid. bat_listings
// has two *USD* integers and no settlement field. Keep a distinct result in
// raw_data, where the original line can be checked against the lot record.
const line = /^(Sold for|Bid to) (USD \$|GBP £|EUR €)([1-9]\d{0,2}(?:,\d{3})+|[1-9]\d*)(?:\s+<span>\s*on \d{1,2}\/\d{1,2}\/\d{2,4}\s*<\/span>)?$/;
const positive = (v) => {
  if (typeof v === "string" && /^[1-9]\d{0,9}$/.test(v)) v = Number(v);
  return Number.isInteger(v) && v > 0 && v <= 2147483647 ? v : null;
};
function utcDay(ts) {
  const n = typeof ts === "string" && /^\d{1,10}$/.test(ts) ? Number(ts) : ts;
  return Number.isInteger(n) && n > 0 && n < 1e10 ? new Date(n * 1000).toISOString().slice(0, 10) : null;
}

export function catalogTerms(item) {
  const text = typeof item.sold_text === "string" ? item.sold_text.trim() : "";
  const result = text.match(line);
  const closed = item.active === false;
  const sold = closed && result?.[1] === "Sold for";
  const usd = closed && item.currency === "USD" && result?.[2] === "USD $";
  const final_bid = usd ? positive(item.current_bid) : null;
  const reported = usd && sold ? positive(result[3].replaceAll(",", "")) : null;
  const end = utcDay(item.timestamp_end);
  const stamp = utcDay(item.sold_text_timestamp);
  // A different amount is evidence of a sale, but cannot supply the hammer
  // or its date. The result timestamp can still be the original close.
  const comparable = sold && end && (item.sold_text_timestamp == null || end === stamp) &&
    final_bid && reported === final_bid;
  const sale_price = comparable ? reported : null;
  const basis = !closed ? "open_or_unknown" : !sold ? "no_sale_reported"
    : !usd || !reported ? "unqualified_result" : !final_bid ? "missing_bid"
    : reported !== final_bid ? "different_amounts" : !comparable ? "check_clock" : "matching_amounts";
  return {
    final_bid, sale_price, auction_end_date: end, sale_date: comparable ? end : null,
    listing_status: sold ? "sold" : closed ? "ended" : "active",
    evidence: { reported_sale_usd: reported, basis },
  };
}

// A hold must not erase a positive price, downgrade an existing sale or let
// an unreadable bid clear a previous one. Preserve the earlier observation.
export function preserveCatalogRow(existing, row) {
  return !!existing && (
    (existing.listing_status === "sold" && row.listing_status !== "sold") ||
    (existing.sale_price != null && row.sale_price == null) ||
    (existing.final_bid != null && row.final_bid == null) ||
    (existing.sale_price != null && row.sale_price != null && Number(existing.sale_price) !== row.sale_price)
  );
}

export function queuePrice(row) {
  return row.listing_status === "sold" ? row.sale_price : row.final_bid;
}

// BaT gives a seller and the high bidder 72 h after a missed reserve to agree a price
// (auction_source_post_auction_rules) and turns the lot to "Sold for" when they do. The catalog is
// read back this far on every run, so each lot is seen after its last chance to change.
export const DEAL_WINDOW_MS = 96 * 60 * 60 * 1000;

export function closedInDealWindow(item, nowMs) {
  const end = Number(item?.timestamp_end) * 1000;
  return Number.isFinite(end) && end > 0 && nowMs - end < DEAL_WINDOW_MS;
}

// Lots the catalog now reports sold in dollars whose own lot row still says unsold: the page was
// read once, before the sale was agreed. Decided from the stored result, not from the catalog's
// change, so a failed re-read is asked for again on the next run. Other currencies are left out:
// the page reader takes dollar amounts only.
export function soldSinceRead(rows, lotRows) {
  const slug = (u) => String(u ?? "").match(/bringatrailer\.com\/listing\/([^/?#]+)/i)?.[1].toLowerCase() ?? null;
  const unsold = new Set(), sold = new Set();
  for (const l of lotRows) (l.outcome === "sold" ? sold : unsold).add(slug(l.source_url));
  return rows.filter((r) => {
    const s = slug(r.bat_listing_url);
    return s && r.listing_status === "sold" && r.raw_data?.catalog_result?.reported_sale_usd > 0 && unsold.has(s) && !sold.has(s);
  });
}
