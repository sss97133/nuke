// The outcome of one Bonhams lot, from its search-index document.
//
// The lot document carries the result in `status` (facet of the MOT-CAR department read 2026-12-09: SOLD 24,952, BI 8,501,
// WD 556, CS 64, NEW 32). It carries no `flags.isAuctionEnded` (that flag is on the sale, in the auctions collection), so the
// earlier rule "hammer ? sold : (flags.isAuctionEnded ? unsold : upcoming)" landed every bought-in or withdrawn lot as
// `upcoming` on every pass of the walk: 4,583 Bonhams episodes from 280 sales (2003-05-10 to 2026-10-27) still read upcoming.
// The status outranks the hammer: 10 BI lots carry a hammerPrice (the high bid, some of them 10.0) and are not sales.
// CS is not documented by the house; it keeps the old rule (a hammer is a sale) and is reported, not guessed.

export type BonhamsLotOutcome = 'sold' | 'unsold' | 'withdrawn' | 'upcoming' | null;

export interface OutcomeDoc {
  status?: string | null;
  price?: { hammerPrice?: number | null } | null;
  hammerTime?: { datetime?: string | null } | null;
  auctionEndDate?: { datetime?: string | null } | null;
}

/** How long after the sale day a lot with no stated result stays `upcoming` before it reads as ended with no known result. */
const RESULT_GRACE_MS = 36 * 3600 * 1000;

export function bonhamsLotOutcome(doc: OutcomeDoc, now: Date = new Date()): { auction_status: BonhamsLotOutcome; sale_price: number | null } {
  const hammer = (doc.price?.hammerPrice ?? 0) > 0 ? Math.round(Number(doc.price!.hammerPrice)) : null;
  const st = String(doc.status ?? '').trim().toUpperCase();
  if (st === 'SOLD') return { auction_status: 'sold', sale_price: hammer };
  if (st === 'BI') return { auction_status: 'unsold', sale_price: null };
  if (st === 'WD') return { auction_status: 'withdrawn', sale_price: null };
  if (hammer && st !== 'NEW') return { auction_status: 'sold', sale_price: hammer };
  const day = Date.parse(String(doc.hammerTime?.datetime || doc.auctionEndDate?.datetime || ''));
  if (Number.isFinite(day) && day < now.getTime() - RESULT_GRACE_MS) return { auction_status: null, sale_price: null };
  return { auction_status: 'upcoming', sale_price: null };
}
