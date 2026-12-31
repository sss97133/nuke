const amount = (v: unknown): number | null => {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};

/**
 * The two amounts of an auction_events row, as a reader shows them. On a sold lot the result is winning_bid: some sold rows
 * carry another lot's bid in high_bid, so that column is only used there when the row has no winning_bid.
 */
export function lotBids(row: { outcome?: unknown; winning_bid?: unknown; high_bid?: unknown } | null | undefined) {
  const winning_bid = amount(row?.winning_bid);
  const sold = String(row?.outcome ?? '').toLowerCase() === 'sold' && winning_bid !== null && winning_bid > 0;
  return { winning_bid, high_bid: sold ? winning_bid : amount(row?.high_bid) };
}
