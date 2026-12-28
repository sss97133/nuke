import { listingBidUnit } from '../../lib/listingBidUnit';
import { useEffect, useRef, useState, useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

// One live auction as market_pulse_live() returns it (compact array, see
// supabase/migrations/20260927193000_market_pulse_live_board.sql).
export interface LiveAuction {
  id: string;
  year: number | null;
  make: string;
  model: string | null;
  currentBid: number | null;
  endsAt: number; // epoch ms
  updatedAt: number; // epoch ms — vehicles.updated_at, the last write to the row by any process
  listedAt: number; // epoch ms — first time Nuke saw the listing
  imageUrl: string | null;
  noReserve: boolean;
  listingUrl: string | null;
  title: string | null; // the listing's own title as its house publishes it
  house: string; // platform slug: 'bringatrailer' for the BaT board, the house's own for the others
  currency: string; // Source currency or XXX when the current listing has no verified unit
  // Expected-price band from comparable BaT sales on the lot's model page (hammer_predictions, model 31;
  // scripts/market/live-bands.mjs). Null when the lot isn't priced (no confident model page or < 5 comps).
  band: { p10: number; p50: number; p90: number; tier: string; comps: number } | null;
  // The verdict the read computed (market_pulse_live v3, slot 17, heat_of() with the server's clock); null when the
  // read made none. Absent on older payloads, where the page computes it with heatOf.
  serverHeat?: ServerHeat | null;
  /** The published rate a bid in another currency is converted to dollars at; absent for dollar lots and for a
   *  currency with no published rate in the read's window. */
  fx?: FxRate | null;
}

/** USD per one unit of a currency as fx_usd_rate(currency, date) returns it: the most-preferred provider's latest
 *  reference date on or before the date asked, within 7 days (fx_rates, appended daily from the ECB file). */
export interface FxRate { currency: string; rate: number; rateDate: string; source: string; sourceUrl: string | null }

export interface ServerHeat { ratio: number; state: 'hot' | 'cold' | 'in line'; typicalNow: number; share: number; hoursLeft: number }

/** One horizon of the hot/cold track record (heat_tag_backtest, latest run), as the read sends it. */
export interface BacktestRow {
  horizonHours: number; label: string; hotAbove: number; coldBelow: number;
  nHot: number | null; nCold: number | null; runAt: string | null; population: string | null; lotsSold: number | null; source: string | null;
}

// Median share of the final price that sold BaT cars had been bid at each hours-left mark, per price tier.
export type BidCurve = Record<string, [number, number][]>;

// The same board, read at an earlier moment (BAT-LIVE-BIDS index, migration 20260927210000).
export interface BoardReading {
  at: number; // epoch ms
  bids: number;
  n: number;
  byMake: Record<string, [number, number]> | null; // make -> [bids, auctions with a bid]; live readings only
  source: 'live' | 'archive' | string; // archive = rebuilt from BaT bid history (96% of auctions)
}

export interface SameHourRange {
  hourUtc: string;
  weekdayUtc: string;
  low: number;
  high: number;
  weeks: number;
  firstDay: string;
  readings: { day: string; bids: number }[]; // the same weekday and hour in each earlier week
}

export interface MarketPulse {
  syncedAt: number | null;
  source: string;
  auctions: LiveAuction[];
  weekAgo: BoardReading | null;
  sameHour: SameHourRange | null;
  curve: BidCurve | null;
  /** v3 payloads: the three numbers the verdict uses and the track record behind its sentence; null before v3. */
  thresholds: { hot: number; cold: number; maxHours: number } | null;
  backtest: BacktestRow[] | null;
  /** Houses that have open lots and how they stand: on this board, or held off because their reader stopped. Empty
   *  when only the BaT board was read. */
  houses: HouseStatus[];
  /** The other houses' read failed; the board is BaT's alone. */
  housesFailed: boolean;
  /** BaT failed but other venues supplied a board. No BaT baseline or clock. */
  batFailed?: boolean;
}

export interface HouseStatus { house: string; lots: number; readAt: number | null; onBoard: boolean }

export const BAT_HOUSE = 'bringatrailer';

/** Display names for the houses the live board reads. */
export const HOUSE_NAMES: Record<string, string> = {
  bringatrailer: 'Bring a Trailer', 'collecting-cars': 'Collecting Cars', pcarmarket: 'PCarMarket', 'cars-and-bids': 'Cars & Bids',
};
export const HOUSE_SHORT: Record<string, string> = {
  bringatrailer: 'BaT', 'collecting-cars': 'Collecting Cars', pcarmarket: 'PCarMarket', 'cars-and-bids': 'Cars & Bids',
};
// Labels the houses read sent with the payload (live_board_houses.label): a house added there needs no edit here.
const SENT_LABELS = new Map<string, string>();
export function houseName(house: string, short = false): string {
  return (short ? HOUSE_SHORT : HOUSE_NAMES)[house] ?? SENT_LABELS.get(house) ?? house;
}

/** The bid in US dollars: a dollar bid as recorded, a bid in another currency at its published rate (a.fx), or null
 *  when the lot has no bid or its currency has no rate. A converted bid is a derived value; its rate travels with it. */
export function usdBid(a: Pick<LiveAuction, 'currentBid' | 'currency' | 'fx'>): number | null {
  if (a.currentBid == null || a.currency === 'XXX') return null;
  if (a.currency === 'USD') return a.currentBid;
  return a.fx && a.fx.currency === a.currency ? Math.round(a.currentBid * a.fx.rate) : null;
}

/** The bid as recorded in US dollars, never converted: the unit live_board_snapshots keeps (bid_usd), so a comparison
 *  with those readings stays like for like. */
export function recordedUsdBid(a: Pick<LiveAuction, 'currentBid' | 'currency'>): number | null {
  return a.currency === 'USD' ? a.currentBid : null;
}

const FX_PROVIDERS: [RegExp, string][] = [
  [/ecb\.europa\.eu/, 'ECB reference rate'], [/bankofengland\.co\.uk/, 'Bank of England'], [/(federalreserve\.gov|stlouisfed\.org)/, 'Federal Reserve H.10'],
];
/** The publisher of a rate in a few words, from its source URL; otherwise the source text it was recorded with. */
export function fxSourceName(fx: Pick<FxRate, 'source' | 'sourceUrl'>): string {
  return FX_PROVIDERS.find(([re]) => re.test(fx.sourceUrl ?? ''))?.[1] ?? fx.source;
}

/** "≈ $52,140 at 1.3385 USD per GBP (ECB reference rate, 2026-11-06)", or null for a dollar lot or one not converted. */
export function fxNote(a: Pick<LiveAuction, 'currentBid' | 'currency' | 'fx'>): string | null {
  const usd = usdBid(a);
  if (usd == null || a.currency === 'USD' || !a.fx) return null;
  return `≈ ${moneyIn(usd, 'USD')} at ${Number(a.fx.rate.toPrecision(5))} USD per ${a.currency} (${fxSourceName(a.fx)}, ${a.fx.rateDate})`;
}

/** The rate for each currency on a date, one fx_usd_rate read per currency. A currency whose read fails or finds no
 *  rate in the window is left out, and its lots stay unconverted. */
export async function fetchFxRates(currencies: string[], on: string): Promise<Map<string, FxRate>> {
  const read = await Promise.all(currencies.map(async (currency): Promise<FxRate | null> => {
    try {
      const { data, error } = await supabase.rpc('fx_usd_rate', { p_currency: currency, p_on: on });
      const r = !error && Array.isArray(data) ? data[0] : null;
      const rate = Number(r?.rate);
      if (!r || !(rate > 0) || typeof r.rate_date !== 'string') return null;
      return { currency, rate, rateDate: r.rate_date, source: String(r.source ?? ''), sourceUrl: r.source_url ?? null };
    } catch {
      return null;
    }
  }));
  return new Map(read.filter((r): r is FxRate => r != null).map((r) => [r.currency, r]));
}

/** Each lot bid in another currency with the rate of the board's read date (UTC), when one is published. */
export async function withFx(auctions: LiveAuction[], at: number): Promise<LiveAuction[]> {
  const currencies = [...new Set(auctions.filter((a) => a.currency !== 'USD' && a.currency !== 'XXX').map((a) => a.currency))].sort();
  if (!currencies.length) return auctions;
  const rates = await fetchFxRates(currencies, new Date(at).toISOString().slice(0, 10));
  return auctions.map((a) => (a.currency !== 'USD' && rates.has(a.currency) ? { ...a, fx: rates.get(a.currency) } : a));
}

/** A bid in its own currency, e.g. "£44,694" or "€38,250"; dollars read "$65,000". */
export function moneyIn(n: number | null | undefined, currency: string, compact = false): string {
  if (n == null) return '—';
  const opts: Intl.NumberFormatOptions = compact && Math.abs(n) >= 10_000
    ? { notation: 'compact', maximumFractionDigits: Math.abs(n) >= 1_000_000 ? 1 : 0 } : { maximumFractionDigits: 0 };
  if (currency === 'XXX') return new Intl.NumberFormat('en-US', opts).format(n) + ' (currency unknown)';
  try {
    return new Intl.NumberFormat('en-US', { style: 'currency', currency, currencyDisplay: 'symbol', ...opts }).format(n);
  } catch {
    return `${currency} ${Math.round(n).toLocaleString('en-US')}`;
  }
}

// Lots BaT lists without a parsed make (wheel sets, replicas) are grouped under this label.
export const NO_MAKE = 'NO MAKE';

// Disjoint ranges of the current bid in US dollars (a foreign bid at its published rate); missing is not zero.
// 'Other currency' holds only bids in a currency with no published rate.
export const BID_BUCKETS = [
  { id: 'under10k', label: 'Under $10K' },
  { id: '10k25k', label: '$10K–25K' },
  { id: '25k50k', label: '$25K–50K' },
  { id: '50k100k', label: '$50K–100K' },
  { id: '100kplus', label: '$100K+' },
  { id: 'unknown', label: 'No bid recorded' },
  { id: 'otherCurrency', label: 'Other currency' },
] as const;
export type BidBucket = typeof BID_BUCKETS[number]['id'];

export function bidBucket(bid: number | null, currency = 'USD'): BidBucket {
  if (bid != null && currency !== 'USD') return 'otherCurrency';
  if (bid == null || !Number.isFinite(bid) || bid < 0) return 'unknown';
  if (bid < 10_000) return 'under10k';
  if (bid < 25_000) return '10k25k';
  if (bid < 50_000) return '25k50k';
  if (bid < 100_000) return '50k100k';
  return '100kplus';
}

/** A lot's range: its dollar bid, converted when its currency has a rate; otherwise as recorded. */
export function lotBidBucket(a: Pick<LiveAuction, 'currentBid' | 'currency' | 'fx'>): BidBucket {
  const usd = usdBid(a);
  return usd != null ? bidBucket(usd) : bidBucket(a.currentBid, a.currency);
}

export function currentBidDistribution(auctions: LiveAuction[]) {
  const counts = Object.fromEntries(BID_BUCKETS.map(b => [b.id, 0])) as Record<BidBucket, number>;
  const bids: number[] = [];
  for (const a of auctions) {
    const bucket = lotBidBucket(a);
    counts[bucket] += 1;
    if (bucket !== 'unknown' && bucket !== 'otherCurrency') bids.push(usdBid(a) as number);
  }
  bids.sort((a, b) => a - b);
  const mid = Math.floor(bids.length / 2);
  return {
    counts, recorded: bids.length, total: bids.reduce((sum, bid) => sum + bid, 0),
    median: bids.length === 0 ? null : bids.length % 2 ? bids[mid] : (bids[mid - 1] + bids[mid]) / 2,
  };
}

type Row = [
  string, number | null, string | null, string | null, number | null, string, string, string, string | null, boolean,
  string | null, (string | null)?, (number | null)?, (number | null)?, (number | null)?, (string | null)?, (number | null)?,
];

/** Slot 17 of a v3 row: the read's verdict, or null. Anything that is not that shape reads as no verdict. */
function serverHeatOf(v: unknown): ServerHeat | null {
  if (!v || typeof v !== 'object') return null;
  const h = v as Record<string, unknown>;
  const state = h.state;
  if (state !== 'hot' && state !== 'cold' && state !== 'in line') return null;
  const ratio = Number(h.ratio), typicalNow = Number(h.typical_now), share = Number(h.share), hoursLeft = Number(h.hours_left);
  if (![ratio, typicalNow, share, hoursLeft].every(Number.isFinite)) return null;
  return { ratio, state, typicalNow, share, hoursLeft };
}

/** The 17 slots of a market_pulse_live row, in the order this decode reads them. A v2 payload names its slots in
 *  'columns'; the names must be these, or the payload is refused rather than decoded into the wrong fields.
 *  supabase/sql/test_market_pulse_live_columns.sql pins the same list on the read. */
export const PULSE_COLUMNS = [
  'id', 'year', 'make', 'model', 'current_bid', 'ends_at', 'updated_at', 'listed_at',
  'image_url', 'no_reserve', 'listing_url', 'title',
  'band_p10', 'band_p50', 'band_p90', 'band_tier', 'band_comps',
] as const;

/** A payload that names its slots must name these first, in this order. Slots appended after them are fine (a
 *  later version may add a server-computed verdict at the end); a slot moved, renamed or missing is refused. The
 *  phone's BoardContract applies the same rule. */
export function assertPulseColumns(columns: unknown): void {
  if (!Array.isArray(columns)) return; // a v1 payload names nothing; the positions are taken on trust as before
  const got = columns.map(String);
  if (got.length < PULSE_COLUMNS.length || PULSE_COLUMNS.some((c, i) => c !== got[i])) {
    throw new Error(`market_pulse_live names its slots [${got.join(', ')}]; this reader expects [${PULSE_COLUMNS.join(', ')}] first`);
  }
}

export function readPulseAuctions(data: { bid_units?: unknown; auctions?: unknown; columns?: unknown; synced_at?: string | null }) {
  if (!Array.isArray(data?.auctions)) throw new Error('Missing Bring a Trailer board');
  assertPulseColumns(data.columns);
  const rows = data.auctions as Row[];
  return {
    syncedAt: data.synced_at ? Date.parse(data.synced_at) : null,
    auctions: rows.map((r) => {
      // Only the original payload predates per-listing currencies. An
      // incomplete or contradictory current map cannot imply dollars.
      const currency = 'bid_units' in data ? listingBidUnit(data.bid_units, r[10]) : 'USD';
      return {
        id: r[0],
        year: r[1],
        make: r[2] ? r[2].toUpperCase() : NO_MAKE,
        model: r[3],
        currentBid: r[4] == null ? null : Number(r[4]),
        endsAt: Date.parse(r[5]),
        updatedAt: Date.parse(r[6]),
        listedAt: Date.parse(r[7]),
        imageUrl: r[8],
        noReserve: r[9] === true,
        listingUrl: r[10],
        title: r[11] ?? null,
        house: BAT_HOUSE,
        currency,
        band: currency === 'USD' && r[13] != null && r[12] != null && r[14] != null
          ? { p10: Number(r[12]), p50: Number(r[13]), p90: Number(r[14]), tier: String(r[15] ?? ''), comps: Number(r[16] ?? 0) }
          : null,
        serverHeat: currency === 'USD' ? serverHeatOf(r[17]) : null,
      };
    }),
  };
}

export async function fetchPulse(): Promise<MarketPulse> {
  const { data, error } = await supabase.rpc('market_pulse_live');
  if (error) throw error;
  const board = readPulseAuctions(data);
  const wk = data?.baseline?.week_ago;
  const sh = data?.baseline?.same_hour;
  return {
    ...board,
    source: data?.source ?? '',
    weekAgo: wk && wk.bids != null
      ? { at: Date.parse(wk.at), bids: Number(wk.bids), n: Number(wk.n), byMake: wk.by_make ?? null, source: wk.source ?? 'live' }
      : null,
    sameHour: sh && sh.low != null && sh.high != null && Number(sh.weeks) > 0
      ? {
          hourUtc: sh.hour_utc, weekdayUtc: sh.weekday_utc, low: Number(sh.low), high: Number(sh.high), weeks: Number(sh.weeks), firstDay: sh.first_day,
          readings: Array.isArray(sh.readings) ? sh.readings.map((r: [string, number]) => ({ day: r[0], bids: Number(r[1]) })) : [],
        }
      : null,
    houses: [], housesFailed: false,
    curve: (data?.curve as BidCurve | undefined) ?? null,
    thresholds: data?.thresholds && data.thresholds.hot != null
      ? { hot: Number(data.thresholds.hot), cold: Number(data.thresholds.cold), maxHours: Number(data.thresholds.max_hours) }
      : null,
    backtest: Array.isArray(data?.backtest)
      ? (data.backtest as any[]).map((b) => ({
          horizonHours: Number(b.horizon_hours), label: String(b.label ?? ''), hotAbove: Number(b.hot_above), coldBelow: Number(b.cold_below),
          nHot: b.n_hot == null ? null : Number(b.n_hot), nCold: b.n_cold == null ? null : Number(b.n_cold),
          runAt: b.run_at ?? null, population: b.population ?? null, lotsSold: b.lots_sold == null ? null : Number(b.lots_sold), source: b.source ?? null,
        })).filter((b) => Number.isFinite(b.horizonHours) && Number.isFinite(b.hotAbove) && Number.isFinite(b.coldBelow))
      : null,
  };
}

type HouseRow = [
  string, number | null, string | null, string | null, number | null, string, string, string, string | null, boolean,
  string | null, string | null, string, string,
];

/** The other houses' open lots (market_pulse_live_houses), in the board's shape; no band or verdict (those are BaT's). */
export async function fetchHouses(): Promise<{ auctions: LiveAuction[]; houses: HouseStatus[] }> {
  const { data, error } = await supabase.rpc('market_pulse_live_houses');
  if (error) throw error;
  if (!Array.isArray(data?.auctions)) throw new Error('Missing auction house board');
  const rows = data.auctions as HouseRow[];
  return {
    auctions: rows.map((r) => ({
      id: r[0], year: r[1], make: r[2] ? r[2].toUpperCase() : NO_MAKE, model: r[3],
      currentBid: r[4] == null ? null : Number(r[4]),
      endsAt: Date.parse(r[5]), updatedAt: Date.parse(r[6]), listedAt: Date.parse(r[7]),
      imageUrl: r[8], noReserve: r[9] === true, listingUrl: r[10], title: r[11] ?? null,
      house: r[12], currency: String(r[13] || 'USD').toUpperCase(), band: null, serverHeat: null,
    })),
    houses: Array.isArray(data?.houses)
      ? (data.houses as { house: string; label?: string | null; lots: number; read_at: string | null; on_board: boolean }[]).map((h) => {
          if (h.label) SENT_LABELS.set(h.house, h.label);
          return { house: h.house, lots: Number(h.lots), readAt: h.read_at ? Date.parse(h.read_at) : null, onBoard: h.on_board === true };
        })
      : [],
  };
}

/** Every live auction on the board: BaT's (with its bands, verdicts and baseline) and the other houses' beside it,
 *  each bid in another currency carrying the published rate of the board's read date. Without the other houses' read
 *  the board is BaT's alone. Without BaT the other houses can still supply an explicitly partial board. */
export async function fetchBoard(): Promise<MarketPulse> {
  const [primary, secondary] = await Promise.allSettled([fetchPulse(), fetchHouses()]);
  if (primary.status === 'rejected') {
    // Don't turn two failures (or an empty fallback) into a reported zero.
    if (secondary.status === 'rejected' || !secondary.value.auctions.length) throw primary.reason;
    const { auctions, houses } = secondary.value;
    const priced = await withFx(auctions, Date.now());
    return {
      syncedAt: null, source: '', weekAgo: null, sameHour: null, curve: null, thresholds: null, backtest: null,
      auctions: priced.slice().sort((a, b) => a.endsAt - b.endsAt),
      houses, housesFailed: false, batFailed: true,
    };
  }
  const bat = primary.value;
  if (secondary.status === 'rejected') {
    return { ...bat, auctions: await withFx(bat.auctions, bat.syncedAt ?? Date.now()), housesFailed: true };
  }
  const others = secondary.value;
  const batHouse: HouseStatus = { house: BAT_HOUSE, lots: bat.auctions.length, readAt: bat.syncedAt, onBoard: true };
  const priced = await withFx([...bat.auctions, ...others.auctions], bat.syncedAt ?? Date.now());
  return {
    ...bat,
    auctions: priced.sort((a, b) => a.endsAt - b.endsAt),
    houses: [batHouse, ...others.houses],
  };
}

// One BAT-LIVE-BIDS reading at an hour (market_index_values, public read): current bids and live auctions with a
// bid across the board, and, on live readings (from 2026-09-27), the same two per make. Written hourly by the
// bat-live-bids-snapshot job; 100 readings from 2026-06-29 on 2026-10-13.
export interface HourReading {
  day: string; // value_date, UTC
  bids: number;
  n: number | null;
  byMake: Record<string, [number, number]> | null; // make -> [bids, auctions with a bid]
  source: string; // live | archive (rebuilt from BaT bid history, 96% of auctions)
}

const WEEK_MS = 7 * 86_400_000;

// The same UTC weekday and hour in each of the 12 weeks before today: the window market_pulse_live() uses for
// same_hour, read with every field of the reading instead of the bids alone.
async function fetchSameHour(hourUtc: string, todayUtc: string): Promise<HourReading[]> {
  const days = Array.from({ length: 12 }, (_, i) => new Date(Date.parse(todayUtc) - (i + 1) * WEEK_MS).toISOString().slice(0, 10));
  const { data, error } = await supabase
    .from('market_index_values')
    .select(`value_date, h:components_snapshot->hourly->"${hourUtc}", src:calculation_metadata->sources->>"${hourUtc}", src_all:calculation_metadata->>source, market_indexes!inner(index_code)`)
    .eq('market_indexes.index_code', 'BAT-LIVE-BIDS')
    .in('value_date', days)
    .order('value_date');
  if (error) throw error;
  return ((data ?? []) as any[])
    .filter((r) => r.h && r.h.bids != null)
    .map((r) => ({
      day: String(r.value_date),
      bids: Number(r.h.bids),
      n: r.h.n == null ? null : Number(r.h.n),
      byMake: r.h.by_make ?? null,
      source: String(r.src ?? r.src_all ?? 'live'),
    }));
}

// Re-read when the UTC hour turns; within the hour the readings don't change. Off until the board names its hour.
export function useSameHourReadings(hourUtc: string, todayUtc: string) {
  return useQuery({
    queryKey: ['market-same-hour', todayUtc, hourUtc],
    queryFn: () => fetchSameHour(hourUtc, todayUtc),
    enabled: hourUtc !== '',
    staleTime: 30 * 60_000,
    retry: 1,
  });
}

export interface InventoryTaxonomy {
  id: string;
  listing_url: string | null;
  canonical_vehicle_type: string | null;
  canonical_body_style: string | null;
}

// Current recorded taxonomy, read only when that lens is requested. Keep unknowns in the map;
// do not infer a body/type from a title, model name, or a different listing episode.
export async function readInventoryTaxonomy(ids: string[], signal?: AbortSignal): Promise<InventoryTaxonomy[]> {
  const rows: InventoryTaxonomy[] = [];
  // At most three bounded PK reads in flight; no unbounded URL or per-lot request.
  for (let offset = 0; offset < ids.length; offset += 300) {
    const batches = [0, 100, 200].map(start => ids.slice(offset + start, offset + start + 100)).filter(batch => batch.length);
    const results = await Promise.all(batches.map(async batch => {
      let query = supabase.from('vehicles')
        .select('id,listing_url,canonical_vehicle_type,canonical_body_style')
        .in('id', batch).eq('is_public', true).is('deleted_at', null)
        .or('listing_kind.is.null,listing_kind.neq.non_vehicle_item').limit(100);
      if (signal) query = query.abortSignal(signal);
      const { data, error } = await query;
      if (error) throw error;
      return data ?? [];
    }));
    rows.push(...results.flat());
  }
  return rows;
}

export function useInventoryTaxonomy(auctions: LiveAuction[], enabled: boolean) {
  const ids = [...new Set(auctions.map(a => a.id))].sort();
  return useQuery({
    queryKey: ['market-inventory-taxonomy', ids],
    queryFn: ({ signal }) => readInventoryTaxonomy(ids, signal),
    enabled: enabled && ids.length > 0,
    staleTime: 5 * 60_000, retry: 1,
  });
}

export function listingKey(auction: Pick<LiveAuction, 'id' | 'listingUrl'>): string | null {
  if (!/^https:\/\/bringatrailer\.com\/listing\/[^/?#]+\/?$/.test(auction.listingUrl ?? '')) return null;
  return `${auction.id}:${auction.listingUrl!.replace(/\/$/, '')}`;
}

/** A snapshot increase is not an individual bid event or evidence of source freshness. */
export function increasedBids(previous: LiveAuction[], current: LiveAuction[]): Set<string> {
  const before = new Map(previous.map(a => [listingKey(a), a]));
  return new Set(current.filter(a => {
    const key = listingKey(a), earlier = key ? before.get(key) : null;
    const prior = earlier && earlier.currency === a.currency && a.currency !== 'XXX' ? earlier.currentBid : null;
    return prior != null && Number.isFinite(prior) && prior >= 0 && a.currentBid != null
      && Number.isFinite(a.currentBid) && a.currentBid > prior;
  }).map(a => a.id));
}

// This polls recorded state, not the source or a complete stream of bid events.
const REFETCH_MS = 60_000;

// Public receipts from native bid events and qualified source snapshots, read every 15 seconds.
// Their source, receipt and admission clocks stay separate; only the matching auction episode can be lifted.
const TAPE_MS = 15_000;
export interface TapeBid {
  id: string; vehicleId: string; amount: number; bidAt: number; endAt: number | null;
  observationId?: string; house?: string; sourceUrl?: string; currency?: string;
  eventKind?: 'bid' | 'bid_snapshot' | 'price_snapshot'; recovered?: boolean; ingestedAt?: number; receivedAt?: number; latestBidAt?: number;
  transport?: string; clockBasis?: string; bidCount?: number; sourceEventId?: string; projectionError?: string;
}

export const tapeEpisode = (url: string | null | undefined) => {
  try { const u = new URL(url ?? ''); return `${u.hostname.replace(/^www\./, '')}${u.pathname.replace(/\/$/, '')}`; } catch { return null; }
};
export function tapeMatches(a: LiveAuction, b: TapeBid): boolean {
  return b.eventKind !== 'price_snapshot' && a.id === b.vehicleId && b.house === a.house && b.currency === a.currency
    && tapeEpisode(a.listingUrl) != null && tapeEpisode(a.listingUrl) === tapeEpisode(b.sourceUrl) && !b.projectionError;
}

export function parseTape(data: unknown): TapeBid[] {
  const bids = (data as { bids?: unknown } | null)?.bids;
  if (!Array.isArray(bids)) return [];
  return bids.flatMap((b) => {
    const r = (b ?? {}) as Record<string, unknown>;
    const amount = Number(r.amount);
    const bidAt = Date.parse(String(r.bid_at ?? ''));
    const endAt = Date.parse(String(r.end_at ?? r.listing_end_at ?? ''));
    if (typeof r.id !== 'string' || typeof r.vehicle_id !== 'string' || !(amount > 0) || !Number.isFinite(bidAt)) return [];
    const extra: Partial<TapeBid> = {};
    for (const [wire, field] of [['observation_id', 'observationId'], ['house', 'house'], ['source_url', 'sourceUrl'], ['currency', 'currency'],
      ['clock_basis', 'clockBasis'], ['transport', 'transport'], ['source_event_id', 'sourceEventId'], ['projection_error', 'projectionError']] as const) {
      if (typeof r[wire] === 'string') extra[field] = r[wire] as string;
    }
    if (typeof r.recovered === 'boolean') extra.recovered = r.recovered;
    if (r.event_kind === 'bid' || r.event_kind === 'bid_snapshot' || r.event_kind === 'price_snapshot') extra.eventKind = r.event_kind;
    for (const [wire, field] of [['ingested_at', 'ingestedAt'], ['received_at', 'receivedAt'], ['latest_bid_at', 'latestBidAt']] as const) {
      const at = Date.parse(String(r[wire] ?? '')); if (Number.isFinite(at)) extra[field] = at;
    }
    if (typeof r.bid_count === 'number' && Number.isInteger(r.bid_count) && r.bid_count >= 0) extra.bidCount = r.bid_count;
    return [{ id: r.id, vehicleId: r.vehicle_id, amount, bidAt, endAt: Number.isFinite(endAt) ? endAt : null, ...extra }];
  });
}

export interface DeliveryQueueStatus { state: 'recorded' | 'invalid' | 'unrecorded'; count?: number; measuredAt: number | null; updatedAt?: number; oldestReadAt?: number | null }
export function parseDeliveryQueue(raw: any, now = Date.now()): DeliveryQueueStatus | undefined {
  if (!raw || !['recorded','invalid','unrecorded'].includes(raw.state)) return undefined;
  const measured = Date.parse(raw.measured_at), updated = Date.parse(raw.state_updated_at), oldest = Date.parse(raw.oldest_source_read_at);
  const measuredAt = Number.isFinite(measured) && measured <= now ? measured : null;
  if (raw.state !== 'recorded') return { state: raw.state, measuredAt };
  if (measuredAt == null || !Number.isFinite(updated) || updated > measuredAt
    || !Number.isInteger(raw.queued_receipts) || raw.queued_receipts < 0 || raw.queued_receipts > 1000
    || (raw.queued_receipts > 0 && (!Number.isFinite(oldest) || oldest > updated))
    || (raw.queued_receipts === 0 && raw.oldest_source_read_at != null)) return { state: 'invalid', measuredAt };
  return { state: 'recorded', count: raw.queued_receipts, measuredAt, updatedAt: updated, oldestReadAt: raw.queued_receipts ? oldest : null };
}
export interface SourceReceiptStatus { house: string; readAt: number | null; lots: number | null; state: string | null; hasError: boolean; discoveryState?: string; discoveryAttemptAt?: number | null; collectionState?: string; deliveryQueue?: DeliveryQueueStatus; nativePollMinutes?: number }
async function fetchTape(): Promise<{ bids: TapeBid[]; sources: string[]; status: SourceReceiptStatus[] }> {
  const { data, error } = await supabase.rpc('live_bid_tape', { p_minutes: 5 });
  if (error) throw error;
  if (data?.receipt_version !== 2) throw new Error('Source receipt reader is not deployed');
  const status: SourceReceiptStatus[] = (Array.isArray(data.source_status) ? data.source_status : []).flatMap((s: any) => {
    if (typeof s.house !== 'string') return [];
    if (typeof s.label === 'string') SENT_LABELS.set(s.house, s.label);
    const readAt = Date.parse(s.read_at);
    const discoveryAttemptAt = Date.parse(s.discovery_attempt_at);
    return [{ house:s.house, readAt:Number.isFinite(readAt) ? readAt : null, lots:typeof s.lots === 'number' ? s.lots : null, state:typeof s.state === 'string' ? s.state : null, hasError:s.has_error === true,
      discoveryState: ['unrecorded','disabled','no_listings_parsed','blocked','error','unverified'].includes(s.discovery_state) ? s.discovery_state : undefined,
      discoveryAttemptAt: Number.isFinite(discoveryAttemptAt) ? discoveryAttemptAt : null,
      collectionState: ['paused','scheduled'].includes(s.collection_state) ? s.collection_state : undefined,
      deliveryQueue: s.house === 'ebay-motors' ? parseDeliveryQueue(s.delivery_queue) : undefined,
      nativePollMinutes: s.house === 'purplewave' && Number.isInteger(s.native_poll_minutes) && s.native_poll_minutes > 0 && s.native_poll_minutes <= 10080 ? s.native_poll_minutes : undefined }];
  });
  return { status, bids: parseTape(data), sources: Array.isArray(data?.sources) ? data.sources.filter((s: unknown): s is string => typeof s === 'string') : [] };
}

export function useAuctionReceipts() {
  return useQuery({
    queryKey: ['live-bid-tape'],
    queryFn: fetchTape,
    refetchInterval: TAPE_MS,
    staleTime: TAPE_MS / 2,
    retry: 0,
  });
}

/** Each lot at the newest bid Nuke holds: the board's recorded bid, or a newer tape bid (and the end it moved to). */
export function withTapeBids(auctions: LiveAuction[], best: ReadonlyMap<string, TapeBid>): LiveAuction[] {
  if (!best.size) return auctions;
  return auctions.map((a) => {
    const b = [...best.values()].filter(b => tapeMatches(a, b)).sort((x, y) => y.bidAt - x.bidAt)[0];
    // updatedAt is a conservative row-write clock, not proof of a bid. Withhold an overlay
    // unless its source observation is strictly newer; this also permits qualified corrections downward.
    if (!b || !Number.isFinite(a.updatedAt) || a.updatedAt <= 0 || !(b.bidAt > a.updatedAt)) return a;
    return { ...a, currentBid: b.amount, updatedAt: Math.max(a.updatedAt, b.bidAt),
      endsAt: b.endAt != null && b.endAt > a.endsAt ? b.endAt : a.endsAt };
  });
}

export function useMarketPulse() {
  const query = useQuery({
    queryKey: ['market-pulse-board'],
    queryFn: fetchBoard,
    refetchInterval: REFETCH_MS,
    staleTime: REFETCH_MS / 2,
    retry: 1,
  });
  const tape = useAuctionReceipts();

  // The newest tape bid per lot; bids already read are not replayed. The first read sets the baseline quietly.
  // New receipts display immediately on arrival; never add playback delay or call a snapshot an individual bid.
  const best = useRef(new Map<string, TapeBid>());
  const seen = useRef<Set<string> | null>(null);
  const timers = useRef(new Set<number>());
  const shown = useRef(new Map<string, { amount: number; at: number }>());
  const [tapeTick, setTapeTick] = useState(0);
  const [tapeRisen, setTapeRisen] = useState<Set<string>>(new Set());
  const [newBids, setNewBids] = useState<TapeBid[]>([]);
  useEffect(() => () => { timers.current.forEach((t) => window.clearTimeout(t)); timers.current.clear(); }, []);
  useEffect(() => {
    const bids = tape.data?.bids;
    if (!bids) return;
    const first = seen.current == null;
    const known = seen.current ?? new Set<string>();
    const fresh = bids.filter((b) => !known.has(b.id)).sort((a, b) => a.bidAt - b.bidAt);
    seen.current = known.size > 5000 ? new Set(bids.map((b) => b.id)) : known;
    for (const b of fresh) seen.current.add(b.id);
    if (!fresh.length) return;
    const land = (b: TapeBid) => {
      const key = `${b.house}:${tapeEpisode(b.sourceUrl)}:${b.vehicleId}`;
      const cur = best.current.get(key);
      if (!cur || b.bidAt >= cur.bidAt) best.current.set(key, b);
    };
    if (first) {
      fresh.forEach(land);
      setTapeTick((t) => t + 1);
      return;
    }
    setNewBids(fresh.filter(b => b.eventKind !== 'price_snapshot' && !b.recovered && b.bidAt <= Date.now() && Date.now() - b.bidAt < 60_000));
    for (const b of fresh) {
      const play = () => {
        land(b);
        shown.current.set(b.vehicleId, { amount: b.amount, at: Date.now() });
        setTapeTick((t) => t + 1);
        if (!b.recovered && Date.now() - b.bidAt < 60_000 && query.data?.auctions.some(a => tapeMatches(a, b))) setTapeRisen((prev) => new Set(prev).add(b.vehicleId));
        const off = window.setTimeout(() => {
          timers.current.delete(off);
          setTapeRisen((prev) => { const next = new Set(prev); next.delete(b.vehicleId); return next; });
        }, 1800);
        timers.current.add(off);
      };
      play();
    }
  }, [tape.data]);
  const data = useMemo(() => {
    const d = query.data;
    if (!d) return d;
    // A tape bid stops lifting its lot once the board's own read has caught up with it.
    for (const [key, b] of best.current) {
      if ((b.ingestedAt != null && Date.now() - b.ingestedAt > 1800_000) || d.auctions.some(a => tapeMatches(a, b) && a.updatedAt >= b.bidAt)) best.current.delete(key);
    }
    return { ...d, auctions: withTapeBids(d.auctions, best.current) };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [query.data, tapeTick]);

  // Bids that rose since the previous fetch. Motion on the page is driven by this set only.
  const prevBids = useRef<LiveAuction[] | null>(null);
  const [risenIds, setRisenIds] = useState<Set<string>>(new Set());
  useEffect(() => {
    const auctions = query.data?.auctions;
    if (!auctions) return;
    const prev = prevBids.current;
    // A lot the tape already moved to this bid in the last two minutes is not flashed again when the board catches up.
    const cutoff = Date.now() - 120_000;
    const byId = new Map(auctions.map((a) => [a.id, a.currentBid ?? 0]));
    const rose = prev ? increasedBids(prev, auctions) : new Set<string>();
    for (const id of rose) {
      const s = shown.current.get(id);
      if (s && s.at >= cutoff && s.amount >= (byId.get(id) ?? 0)) rose.delete(id);
    }
    setRisenIds(rose);
    prevBids.current = auctions;
    const timer = window.setTimeout(() => setRisenIds(new Set()), 1800);
    return () => window.clearTimeout(timer);
  }, [query.data]);

  const risen = useMemo(() => (tapeRisen.size ? new Set([...risenIds, ...tapeRisen]) : risenIds), [risenIds, tapeRisen]);
  return { ...query, data, risenIds: risen, newBids, tape: tape.data?.bids ?? [], tapeSources: tape.data?.sources ?? [], tapeStatus: tape.data?.status ?? [], tapeError: tape.isError, tapeUpdatedAt: tape.dataUpdatedAt };
}
