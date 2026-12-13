import type { PriceFacts } from './hooks/useVehiclePriceFacts';
import { formatCurrencyAmount } from '../../utils/currency';

// Explicit ISO codes supported by the existing currency utility; never a default denomination.
const currencies = new Set((Intl as typeof Intl & { supportedValuesOf?: (key: 'currency') => string[] }).supportedValuesOf?.('currency')
  ?? ['USD', 'EUR', 'GBP', 'AED', 'CHF', 'JPY', 'CAD', 'AUD']);
export function recordedCurrency(value: unknown): string | null {
  const code = typeof value === 'string' ? value.trim().toUpperCase() : '';
  return currencies.has(code) ? code : null;
}
const lotKey = (value: unknown): string | null => {
  try {
    const u = new URL(String(value));
    if (!['https:', 'http:'].includes(u.protocol)) return null;
    return `${u.origin}${u.pathname.replace(/\/$/, '')}${u.search}`;
  } catch { return null; }
};

type BidFact = Pick<PriceFacts, 'price_amount' | 'source_url' | 'price_live'> & Partial<PriceFacts>;

export function isEndedBatBid(fact: BidFact | null): boolean {
  return !!fact?.vehicle_id && fact.price_live === false && fact.price_kind === 'bid'
    && fact.outcome === 'reserve_not_met' && fact.bid_from === 'high_bid'
    && fact.sold_amount === null && fact.sold_on === null && !!fact.bid_on
    && !!fact.price_amount && fact.price_amount === fact.bid_amount
    && /^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+\/?$/.test(fact.source_url ?? '');
}

// The price and its optional proof arrive independently. Never attach an old
// result to another route, a later sale, or even a different bid on this lot.
export function endedBidEvidence(fact: BidFact, proof: unknown) {
  if (!isEndedBatBid(fact) || !proof || typeof proof !== 'object') return null;
  const row = proof as Record<string, unknown>;
  if (typeof row.source_url !== 'string' || row.basis !== 'bat_reserve_not_met_offer_v1' || row.vehicle_id !== fact.vehicle_id
    || row.source_url !== fact.source_url?.replace(/\/$/, '') || row.amount !== fact.price_amount
    || typeof row.auction_event_id !== 'string' || !row.auction_event_id
    || typeof row.ended_at !== 'string' || typeof row.observed_at !== 'string'
    || !(Date.parse(row.ended_at) <= Date.parse(row.observed_at))
    || new Date(row.ended_at).toISOString().slice(0, 10) !== fact.bid_on) return null;
  const currency_code = recordedCurrency(row.currency_code);
  return currency_code ? {
    currency_code, source_url: row.source_url, auction_event_id: row.auction_event_id,
    ended_at: row.ended_at, observed_at: row.observed_at,
  } : null;
}

export function endedCurrency(fact: BidFact, proof: unknown): string | null {
  return endedBidEvidence(fact, proof)?.currency_code ?? null;
}

export function currentBidEvidenceAmount(
  fact: BidFact,
  pulse: { listing_url: string; current_bid: number | null; currency_code?: string | null } | null,
  endedProof?: unknown,
): string {
  const amount = fact.price_amount;
  if (amount == null || !Number.isFinite(amount)) return 'Unrecorded';
  const sameLot = lotKey(fact.source_url) != null && lotKey(fact.source_url) === lotKey(pulse?.listing_url);
  const currency = fact.price_live === true && sameLot && pulse?.current_bid === amount
    ? recordedCurrency(pulse.currency_code) : endedCurrency(fact, endedProof);
  return currency
    ? formatCurrencyAmount(amount, { currency, maximumFractionDigits: 2 })
    : `${amount.toLocaleString('en-US')} (currency unrecorded)`;
}

/** Legacy event counters default to zero; zero alone is not a source measurement. */
export function recordedAudienceCount(value: unknown, explicit: unknown): number | null {
  if (typeof explicit === 'number' && Number.isSafeInteger(explicit) && explicit >= 0) return explicit;
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0 ? value : null;
}

export interface NativeListingHistory {
  observation_id: string; source_url: string; source_listing_id: string;
  source: 'collecting-cars'; qualification: 'publisher_reported_unverified';
  reported_outcome: 'sold' | 'unsold' | 'unknown'; reported_amount: number | null; currency: string | null;
  reported_listing_stage?: 'sold' | 'unsold' | 'ended'; sale_format?: 'auction' | 'sealed' | 'classified' | null;
  reported_amount_kind: 'sale_price' | 'high_bid' | null;
  reported_event_at: string | null; source_captured_at: string; ingested_at: string;
  mileage: number | null; mileage_unit: 'mi' | 'km' | null; bid_count: number | null;
}
const validInstant = (value: unknown) => typeof value === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(value)
  && Number.isFinite(Date.parse(value)) && Date.parse(value) <= Date.now();
/** Only the existing sanitized profile RPC may supply this source history.
 * It is separate from canonical properties and verified sale-price facts. */
export function readNativeListingHistory(input: unknown, vehicleId: string): { entries: NativeListingHistory[]; hasMore: boolean } {
  const rows = input as any;
  if (!Array.isArray(rows) || rows.length !== 1 || rows[0]?.vehicle_id !== vehicleId
    || rows[0]?.schema_version !== 'vehicle_data_model_v1') throw Error('Source history unavailable');
  const history = rows[0].native_listing_history;
  if (history === undefined) return { entries: [], hasMore: false }; // older deployed reader
  if (!['cc_native_profile_history_v1', 'cc_native_profile_history_v2'].includes(history?.reader) || history.capture_limit !== 50
    || typeof history.has_more_captures !== 'boolean' || !Array.isArray(history.entries) || history.entries.length > 50
    || !history.entries.every((r: NativeListingHistory) => r && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(r.observation_id)
      && r.source === 'collecting-cars' && r.qualification === 'publisher_reported_unverified'
      && /^https:\/\/collectingcars\.com\/for-sale\/[a-zA-Z0-9+-]+$/.test(r.source_url) && /^\d+$/.test(r.source_listing_id)
      && ['sold', 'unsold', 'unknown'].includes(r.reported_outcome)
      && (r.reported_listing_stage === undefined || ['sold', 'unsold', 'ended'].includes(r.reported_listing_stage))
      && (r.sale_format === undefined || [null, 'auction', 'sealed', 'classified'].includes(r.sale_format))
      && (r.reported_listing_stage !== 'ended' || (r.reported_event_at !== null
        && (r.sale_format === 'classified' ? r.reported_outcome === 'unknown'
          : ['auction', 'sealed'].includes(r.sale_format ?? '') && r.reported_outcome === 'unsold')))
      && (r.reported_outcome !== 'unknown' || (r.reported_listing_stage === 'ended' && r.sale_format === 'classified'
        && r.reported_amount === null && r.reported_amount_kind === null))
      && (r.reported_amount_kind === null || (r.reported_outcome === 'sold' ? r.reported_amount_kind === 'sale_price' : r.reported_outcome === 'unsold' && r.reported_amount_kind === 'high_bid'))
      && (r.reported_amount === null || (r.reported_amount_kind !== null && typeof r.reported_amount === 'number' && Number.isFinite(r.reported_amount) && r.reported_amount > 0))
      && (r.currency === null || (typeof r.currency === 'string' && recordedCurrency(r.currency) === r.currency))
      && validInstant(r.source_captured_at) && validInstant(r.ingested_at) && Date.parse(r.ingested_at) >= Date.parse(r.source_captured_at)
      && (r.reported_event_at === null || (validInstant(r.reported_event_at) && Date.parse(r.reported_event_at) <= Date.parse(r.source_captured_at)))
      && (r.mileage === null || (typeof r.mileage === 'number' && Number.isFinite(r.mileage) && r.mileage >= 0 && r.mileage < 10000000))
      && [null, 'mi', 'km'].includes(r.mileage_unit)
      && (r.bid_count === null || (Number.isSafeInteger(r.bid_count) && r.bid_count >= 0 && r.bid_count <= 10000000)))) {
    throw Error('Invalid source history');
  }
  if (new Set(history.entries.map((r: NativeListingHistory) => r.source_url)).size !== history.entries.length) throw Error('Ambiguous source history');
  return { entries: history.entries, hasMore: history.has_more_captures };
}

export function nativeListingObservationData(row: NativeListingHistory): Record<string, unknown> {
  return { source_reported_outcome: row.reported_outcome, source_reported_amount: row.reported_amount,
    source_reported_listing_stage: row.reported_listing_stage, source_reported_sale_format: row.sale_format,
    source_reported_amount_type: row.reported_amount_kind,
    source_reported_amount_status: row.reported_amount === null ? 'not_stated' : 'reported',
    source_reported_currency: row.currency ?? 'not_stated', source_reported_event_at: row.reported_event_at,
    source_captured_at: row.source_captured_at, source_reported_fee_basis: 'unknown',
    mileage: row.mileage, mileage_unit: row.mileage_unit, reported_bid_count: row.bid_count };
}

// Both rows carry the same publisher's reading. Agreement between them guards
// the link to the lot. It does not independently confirm payment or a transfer.
export function cabAuctionId(url: unknown) {
  return typeof url === 'string'
    ? /^https:\/\/carsandbids\.com\/auctions\/([A-Za-z0-9]+)\/[A-Za-z0-9-]+\/?$/.exec(url)?.[1] ?? null
    : null;
}

type EvidenceRow = Record<string, unknown>;
function isEvidenceRow(value: unknown): value is EvidenceRow {
  return !!value && typeof value === 'object' && !Array.isArray(value);
}

// Use the header's already-bounded lot reads. A full page may hide a
// conflicting alias, so a reported agreement is withheld in that case.
export function cabAgreement(vehicleId: string, url: string, auctions: unknown[], events: unknown[]) {
  const lot = cabAuctionId(url);
  if (!lot || auctions.length >= 10 || events.length >= 10 ||
    !auctions.every(isEvidenceRow) || !events.every(isEvidenceRow)) return null;
  const matching = (rows: EvidenceRow[]) => rows.filter(r =>
    r.source_listing_id === lot || cabAuctionId(r.source_url) === lot);
  const a = matching(auctions);
  const e = matching(events);
  if (a.length !== 1 || e.length !== 1) return null;
  const auction = a[0], event = e[0];
  const canonical = url.replace(/\/$/, '');
  if ([auction, event].some(r => r.vehicle_id !== vehicleId || r.source_listing_id !== lot ||
    typeof r.source_url !== 'string' || r.source_url.replace(/\/$/, '') !== canonical ||
    (r.price_basis_conflict != null && r.price_basis_conflict !== false) || (r.currency_code != null && r.currency_code !== 'USD'))) return null;
  if (auction.source !== 'cars_and_bids' || auction.outcome !== 'reserve_not_met' || auction.winning_bid !== null ||
    (auction.lot_number != null && auction.lot_number !== lot) ||
    event.source_platform !== 'cars_and_bids' || event.event_type !== 'auction' || event.event_status !== 'reserve_not_met' ||
    event.final_price !== null || event.sold_at !== null || event.sale_outcome != null ||
    event.duplicate_of_event_id !== null || event.sale_truth_role === 'duplicate' || event.sale_truth_role === 'ask' || event.identity_check === 'mismatch' ||
    (event.source_suspect != null && !(Array.isArray(event.source_suspect) && !event.source_suspect.length)) ||
    event.price_verification === 'unverified' || event.price_verification === 'contradicted') return null;
  const close = typeof auction.auction_end_date === 'string' ? Date.parse(auction.auction_end_date) : NaN;
  if (typeof event.ended_at !== 'string' || Date.parse(event.ended_at) !== close || close >= Date.now()) return null;

  const later = isEvidenceRow(event.metadata) ? event.metadata.post_auction_sale : null;
  const amount = auction.agreement_price;
  const high = auction.high_bid;
  if (!isEvidenceRow(later) || auction.agreement_kind !== 'post_auction_sale' || later.kind !== 'post_auction_sale' ||
    auction.agreement_on !== null || later.occurred_at !== null ||
    typeof amount !== 'number' || !Number.isSafeInteger(amount) || amount <= 0 || later.price !== amount ||
    typeof high !== 'number' || !Number.isSafeInteger(high) || high <= 0 || event.current_price !== high) return null;
  return { url: canonical, amount, high, bidDay: new Date(close).toISOString().slice(0, 10) };
}
