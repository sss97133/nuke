/**
 * What a Hagerty lot page states about its result. The page's own `hasBeenSold` is not enough: a lot sold after its close still
 * says false (the 1964 Chevy II Nova of 2026-12-22, "Sold after for $35,500"). The figure is in `auction.salePriceInfo`, in cents,
 * and a page without a sale carries the same block with zeros. A zero is "no sale price stated", never a price.
 */
// deno-lint-ignore-file no-explicit-any

export type HagertyStatus = 'active' | 'ended' | 'sold' | 'unsold' | 'unknown';

export interface HagertySale {
  /** What the page prints after "Sold for": the premium is in it. */
  total: number;
  /** The page's salePrice, before the premium. */
  hammer: number | null;
  premium: number | null;
  /** A fraction; the page states a percentage. */
  premium_rate: number | null;
  currency: string | null;
  /** Agreed after the auction closed, so the close is not the sale's date and the last bidder is not known to be the buyer. */
  after_end: boolean;
}

const stated = (m: any): number | null => typeof m?.amount === 'number' && Number.isFinite(m.amount) ? m.amount / 100 : null;

export function hagertyResult(auction: any): { status: HagertyStatus; sale: HagertySale | null } {
  const raw = String(auction?.status ?? '').toUpperCase();
  if (raw === 'ACTIVE' || raw === 'LIVE') return { status: 'active', sale: null };
  if (raw !== 'ENDED' && raw !== 'CLOSED' && raw !== 'SOLD') return { status: 'unknown', sale: null };
  const info = auction.salePriceInfo;
  const total = stated(info?.totalSalePrice);
  if (total && total > 0) {
    const rate = info.buyerPremiumFeeRate;
    return {
      status: 'sold',
      sale: {
        total, hammer: stated(info.salePrice) || null, premium: stated(info.buyerPremiumCalculatedFee),
        premium_rate: typeof rate === 'number' && Number.isFinite(rate) ? rate / 100 : null,
        currency: info.totalSalePrice.currency ?? null, after_end: info.soldAfterEndTime === true,
      },
    };
  }
  // "Not sold" needs both: the block with no figure in it, and hasBeenSold false. Anything else closed, with no result known.
  return { status: total === 0 && auction.hasBeenSold === false ? 'unsold' : 'ended', sale: null };
}

/** The result as vehicle_events columns: each amount under its own name, as the page states it, with the page as its source. */
export function resultColumns(status: HagertyStatus, sale: HagertySale | null, lastBid: number | null, url: string, readAt: string): Record<string, unknown> {
  if (status !== 'sold' && status !== 'unsold') return {};
  const cited = (evidence: string) => ({ sale_outcome_source_url: url, sale_outcome_evidence: evidence, sale_outcome_observed_at: readAt });
  const bid = lastBid ? { current_price: lastBid } : {};
  if (!sale) {
    return { ...bid, sale_outcome: lastBid ? 'bid_to' : 'no_sale', ...cited(`lot page: hasBeenSold false, no sale price stated, last bid ${lastBid ?? 'none'}`) };
  }
  const source = `${url} (salePriceInfo)`;
  return {
    ...bid,
    price_kind: 'sale', price_kind_source: source, price_basis: 'gross_incl_premium',
    gross_price: sale.total, gross_price_source: source, gross_price_confidence: 'observed',
    ...(sale.hammer !== null ? { hammer_price: sale.hammer, hammer_price_source: source, hammer_price_confidence: 'observed' } : {}),
    ...(sale.premium !== null
      ? { buyer_premium_amount: sale.premium, buyer_premium_rate: sale.premium_rate, buyer_premium_source: source, buyer_premium_confidence: 'observed' } : {}),
    ...(sale.currency ? { currency_code: sale.currency, currency_source: source } : {}),
    sale_outcome: 'sold',
    ...cited(`lot page: "Sold ${sale.after_end ? 'after ' : ''}for", totalSalePrice ${sale.total}, salePrice ${sale.hammer ?? 'not stated'}`),
  };
}

/**
 * What an update of a known car may carry (the shape of settledLotFields for PCarMarket). A field the page leaves out is not an
 * answer: the car keeps what it has. A mileage of "TMU" parses to NaN, which JSON would send as null, so it is left out too.
 * Two nulls are answers: the bid of another lot does not stand beside this one, and a price without a day (sale_date comes
 * only with sale_price) clears the day of an earlier sale.
 */
export function statedFields(fields: Record<string, unknown>, sameLot: boolean): Record<string, unknown> {
  return Object.fromEntries(Object.entries(fields).filter(([k, v]) =>
    (v !== null && v !== undefined && v !== '' && !Number.isNaN(v)) || k === 'sale_date' || (k === 'high_bid' && !sameLot)));
}
