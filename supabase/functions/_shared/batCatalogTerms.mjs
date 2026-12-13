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
