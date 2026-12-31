import type { AuctionPulse } from './types';

/** What one read of a listing answered: its events, then [comment count, last bid, last comment, last seller comment]. */
export type AuctionPulseReads = {
  events: { data: any[]; error: null };
  comments: [any, any, any, any];
};

/**
 * Build a stable "auction pulse" for the header from external listing rows.
 * Merges duplicate rows that share the same listing_url (from multiple import pipelines)
 * so the UI doesn't flip to SOLD just because a stale duplicate row updated last.
 *
 * This is a pure function -- no React state or side effects.
 */
/** Changes that require the existing price, sequence and comment readers to refresh.
 * Session/receipt clocks alone never turn a collector heartbeat into a data read.
 */
export function auctionReaderRevision(row: any): string {
  return JSON.stringify([row.source_url, row.source_platform, row.event_type, row.event_status, row.ended_at, row.current_price, row.final_price, row.sold_at,
    row.bid_count, row.view_count, row.watcher_count, row.metadata?.comment_count, row.metadata?.live_stream?.last_comment_id]);
}

/** Only the optional trailing path slash is equivalent; keep host, query and episode identity exact. */
export function auctionSourceUrlVariants(value: unknown): string[] {
  if (typeof value !== 'string' || !value) return [];
  try {
    const url = new URL(value);
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.port) return [];
    if (url.search || url.hash || url.pathname === '/' || /\/\/$/.test(url.pathname)) return [value];
    const bare = value.replace(/\/$/, '');
    return [bare, `${bare}/`];
  } catch { return []; }
}

/** Normalize a listing/lot URL into a comparable lot key so multi-event vehicles match the right sale episode. */
export function comparableLotKey(url: string | null | undefined): string | null {
  if (!url || typeof url !== 'string') return null;
  const trimmed = url.trim();
  if (!trimmed) return null;
  let parsed: URL;
  try { parsed = new URL(trimmed); } catch { return null; }
  if (!['http:', 'https:'].includes(parsed.protocol) || parsed.username || parsed.password || parsed.port) return null;
  const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
  const mecumMatch = host === 'mecum.com' ? parsed.pathname.match(/^\/lots\/(?:[A-Za-z]{2}\d{2}-)?(\d+)(?:\/|$)/) : null;
  if (mecumMatch?.[1]) {
    return `mecum:${mecumMatch[1]}${parsed.search}${parsed.hash}`;
  }
  return host + parsed.pathname.replace(/\/+$/, '') + parsed.search + parsed.hash;
}

/** A historical asset sale is not the outcome of a later, distinct auction episode. */
export function buildAuctionPulseForVehicle(rows: any[], vehicle: any): any | null {
  rows = rows.filter(row => !row?.duplicate_of_event_id);
  const sold = String(vehicle?.sale_status || '').toLowerCase() === 'sold'
    || String(vehicle?.auction_outcome || '').toLowerCase() === 'sold';
  if (!sold) return buildAuctionPulseFromExternalListings(rows, vehicle.id);
  const candidate = buildAuctionPulseFromExternalListings(rows, vehicle.id);
  const currentUrls = auctionSourceUrlVariants(candidate?.listing_url);
  const historicalUrls = auctionSourceUrlVariants(vehicle?.listing_url || vehicle?.bat_auction_url);
  const distinctCurrent = currentUrls.length === 2 && historicalUrls.length > 0
    && !currentUrls.some(url => historicalUrls.includes(url));
  const typedCurrent = rows.some(row => row.event_type === 'auction' && currentUrls.includes(row.source_url));
  const terminalCurrent = rows.some(row => currentUrls.includes(row.source_url)
    && (Number.isFinite(Date.parse(row.sold_at || ''))
      || ['sold', 'reserve_not_met', 'no_sale', 'unsold', 'ended', 'expired', 'cancelled', 'canceled'].includes(String(row.event_status || '').toLowerCase())));
  if (distinctCurrent && typedCurrent && !terminalCurrent && ['active', 'live'].includes(candidate?.listing_status)
    && Date.parse(candidate?.end_date || '') > Date.now()) return candidate;
  return buildAuctionPulseFromExternalListings(rows.filter(row =>
    !['active', 'live'].includes(String(row.event_status || row.listing_status || '').toLowerCase())), vehicle.id);
}

const platformKey = (value: unknown) => String(value ?? '').toLowerCase().replace(/[_\-\s]+/g, '');
export const AUCTION_FEED_FRESH_MS = 15 * 60 * 1000;
export function hasFreshAuctionFeed(status: string | null, endDate: string | null, sourceAt: string | null | undefined, now = Date.now()): boolean {
  const observed = sourceAt ? Date.parse(sourceAt) : NaN;
  return ['active', 'live'].includes(status ?? '') && Date.parse(endDate ?? '') > now
    && observed <= now && now - observed <= AUCTION_FEED_FRESH_MS;
}
const CLASSIFIED_PLATFORMS = new Set(['craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite']);
const AUCTION_PLATFORMS = new Set(['bat', 'bringatrailer', 'carsandbids', 'mecum', 'barrettjackson', 'rmsothebys', 'gooding', 'bonhams', 'pcarmarket', 'collectingcars', 'broadarrow', 'sbx', 'autohunter']);

export function isClassifiedPresentation(row: any): boolean {
  return CLASSIFIED_PLATFORMS.has(platformKey(row?.source_platform ?? row?.platform));
}

// An active presentation and a numeric price are not auction/bid evidence.
// Mixed venues require their explicit auction path; an ambiguous item stays out
// of auction controls while its typed asking-price reader remains available.
export function isAuctionPresentation(row: any): boolean {
  // The database has already qualified it: vehicle_open_lot returns only an open lot at a house of the auctions board.
  if (row?.open_lot) return true;
  const platform = platformKey(row?.source_platform ?? row?.platform);
  if (isClassifiedPresentation(row)) return false;
  const type = String(row?.event_type ?? '').toLowerCase();
  if (type && type !== 'auction') return false;
  if (AUCTION_PLATFORMS.has(platform)) return true;
  try {
    const url = new URL(row?.source_url ?? row?.listing_url ?? '');
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.port) return false;
    const host = url.hostname.replace(/^www\./, '');
    return (platform === 'hagerty' && host === 'hagerty.com' && /^\/marketplace\/auction\//.test(url.pathname))
      || (platform === 'purplewave' && type === 'auction' && host === 'purplewave.com'
        && /^\/auction\/[A-Za-z0-9]+\/item\/[A-Za-z0-9]+\/?$/.test(url.pathname))
      || (platform === 'hemmings' && host === 'hemmings.com' && /^\/auctions?\//.test(url.pathname));
  } catch { return false; }
}

/** The same price is never owned by both the live header and the dossier. */
export function hasLiveAuction(pulse: AuctionPulse | null | undefined): boolean {
  return !!pulse?.listing_url && isAuctionPresentation(pulse) && ['active', 'live'].includes(pulse.listing_status);
}

const AUCTION_SETTLE_MS = 24 * 60 * 60 * 1000;
/** Nothing is left to wait for: the lot has its outcome, or its deadline passed over a day ago.
 * 'ended' alone is not an outcome (the result is still due), and an unknown deadline proves nothing. */
export function isAuctionSettled(pulse: { listing_status?: string | null; end_date?: string | null; sold_at?: string | null } | null | undefined, now = Date.now()): boolean {
  if (!pulse) return false;
  const end = Date.parse(String(pulse.end_date ?? ''));
  if (end > now) return false;
  return Number.isFinite(Date.parse(String(pulse.sold_at ?? '')))
    || ['sold', 'reserve_not_met', 'no_sale', 'unsold', 'cancelled', 'canceled'].includes(String(pulse.listing_status ?? '').toLowerCase())
    || now - end > AUCTION_SETTLE_MS;
}

// A successful empty/disqualified read clears a prior pulse. A failed read
// cannot establish that an auction disappeared; callers retain their state.
export function buildAuctionPulseFromReadResult(result: { data: any[] | null; error: unknown }, vehicleId: string): any | null {
  if (result.error) throw result.error;
  return buildAuctionPulseFromExternalListings(result.data ?? [], vehicleId);
}

export function buildAuctionPulseFromExternalListings(rows: any[], vehicleIdForRows: string): any | null {
  // vehicle_events is the canonical reader; its IDs must not enter the legacy listing sync writer.
  const arr = (Array.isArray(rows) ? rows : []).filter(r => !r?.duplicate_of_event_id).filter(isAuctionPresentation).map((r) => r?.source_url ? {
    ...r, id: null, platform: r.source_platform, listing_url: r.source_url,
    listing_status: r.event_status, end_date: r.ended_at, current_bid: r.current_price,
  } : r).filter((r) => r && r.listing_url && r.platform);
  if (arr.length === 0) return null;
  // NOTE: We intentionally do NOT globally drop active listings when a vehicle has a historical sale.
  // Relists exist (e.g. BaT "-2" URLs), and we want the pulse to reflect the current live auction when present.
  // Duplicate rows for the *same* listing URL are merged below.

  const now = Date.now();
  const toLower = (v: any) => String(v || '').toLowerCase();
  const parseTs = (v: any) => {
    try {
      if (v === null || typeof v === 'undefined') return NaN;
      // Support unix timestamps (seconds or millis) in addition to ISO strings.
      if (typeof v === 'number' && Number.isFinite(v)) {
        const ms = v < 1e12 ? v * 1000 : v;
        return Number.isFinite(ms) ? ms : NaN;
      }
      const s = String(v).trim();
      if (!s) return NaN;
      if (/^\d{9,14}$/.test(s)) {
        const n = Number(s);
        if (!Number.isFinite(n)) return NaN;
        return n < 1e12 ? n * 1000 : n;
      }
      const t = new Date(s).getTime();
      return Number.isFinite(t) ? t : NaN;
    } catch {
      return NaN;
    }
  };

  const maxAuctionHorizonMs = (platform: string, url: string) => {
    const p = toLower(platform);
    const u = toLower(url);
    // Auction-style platforms should never show 30+ day countdowns.
    if (p === 'bat' || u.includes('bringatrailer.com')) return 10 * 24 * 60 * 60 * 1000;
    if (p === 'cars_and_bids' || u.includes('carsandbids.com')) return 10 * 24 * 60 * 60 * 1000;
    if (p.includes('ebay') || u.includes('ebay.com')) return 21 * 24 * 60 * 60 * 1000;
    // Default: 14 days (keeps us from rendering obvious garbage timers).
    return 14 * 24 * 60 * 60 * 1000;
  };

  const byUrl = new Map<string, any[]>();
  for (const r of arr) {
    const url = String(r.listing_url || '').trim();
    if (!url) continue;
    const list = byUrl.get(url) || [];
    list.push(r);
    byUrl.set(url, list);
  }

  const scoreRow = (r: any) => {
    const status = toLower(r?.listing_status);
    const end = parseTs(r?.end_date);
    const endFuture = Number.isFinite(end) ? end > now : false;
    const hasTelemetry =
      typeof r?.current_bid === 'number' ||
      typeof r?.bid_count === 'number' ||
      typeof r?.watcher_count === 'number' ||
      typeof r?.view_count === 'number' ||
      (typeof r?.metadata?.comment_count === 'number');
    const hasFinalPrice = typeof r?.final_price === 'number' && Number.isFinite(r.final_price) && r.final_price > 0;
    const hasLiveSignals =
      endFuture ||
      (typeof r?.current_bid === 'number' && Number.isFinite(r.current_bid) && r.current_bid > 0) ||
      (typeof r?.bid_count === 'number' && Number.isFinite(r.bid_count) && r.bid_count > 0);

    // Prefer rows that are demonstrably live or demonstrably sold.
    if (status === 'sold' && hasFinalPrice) return 5;
    if ((status === 'active' || status === 'live') && hasLiveSignals) return 4;
    if (status === 'sold') return 3;
    if (status === 'active' || status === 'live') return 2;
    if (endFuture) return 2;
    if (hasTelemetry) return 1;
    return 0;
  };

  const maxNum = (vals: any[]) => {
    const nums = vals.map((v) => (typeof v === 'number' ? v : Number.NaN)).filter((n) => Number.isFinite(n));
    return nums.length ? Math.max(...nums) : null;
  };

  const mergeGroup = (group: any[]) => {
    const sorted = (group || []).slice().sort((a, b) => {
      const as = scoreRow(a);
      const bs = scoreRow(b);
      if (as !== bs) return bs - as;
      const au = parseTs(a?.updated_at);
      const bu = parseTs(b?.updated_at);
      if (Number.isFinite(au) && Number.isFinite(bu) && au !== bu) return bu - au;
      return 0;
    });

    const best = sorted[0];
    if (!best) return null;

    // Prefer telemetry values from the "best" (highest-signal, freshest) row instead of max() across duplicates.
    const pickNum = (key: string) => {
      for (const r of sorted) {
        const v = (r as any)?.[key];
        if (typeof v === 'number' && Number.isFinite(v)) return v;
      }
      return null;
    };

    const statuses = sorted.map((r) => toLower(r?.listing_status)).filter(Boolean);
    const hasActive = statuses.some((s) => s === 'active' || s === 'live');
    const hasSold = statuses.some((s) => s === 'sold');
    const hasRNM = statuses.some((s) => s === 'reserve_not_met');
    const hasNoSale = statuses.some((s) => s === 'no_sale');
    const hasEnded = statuses.some((s) => s === 'ended' || s === 'expired' || s === 'cancelled');
    const mergedStatus = (() => {
      const anyFinal = maxNum(sorted.map((r) => r?.final_price));
      const anySoldAt = sorted.some((r) => {
        const t = parseTs(r?.sold_at);
        return Number.isFinite(t);
      });
      // SOLD requires a real "sold" signal (status or sold_at), not merely a numeric final_price.
      const soldEvidence = (hasSold && typeof anyFinal === 'number' && anyFinal > 0) || anySoldAt;
      if (soldEvidence) return 'sold';
      // Explicit unsold outcomes should override stale/ambiguous numeric prices.
      if (hasRNM) return 'reserve_not_met';
      if (hasNoSale) return 'no_sale';
      // Otherwise, keep active if we have active/live.
      if (hasActive) return 'active';
      if (hasSold) return 'sold';
      if (hasEnded) return 'ended';
      return String(best.listing_status || '');
    })();

    const commentCounts = sorted.map((r) => (typeof r?.metadata?.comment_count === 'number' ? r.metadata.comment_count : null));
    const mergedCommentCount = maxNum(commentCounts);

    const endCandidates = sorted
      .flatMap((r) => {
        const direct = r?.end_date ? [r.end_date] : [];
        const meta = r?.metadata?.auction_end_date ? [r.metadata.auction_end_date] : [];
        return [...direct, ...meta];
      })
      .filter(Boolean)
      .map((iso) => ({ iso: String(iso), t: parseTs(iso) }))
      .filter((x) => Number.isFinite(x.t));
    const horizonMs = maxAuctionHorizonMs(String(best.platform || ''), String(best.listing_url || ''));
    const futureEnd = endCandidates
      .filter((x) => x.t > now && (x.t - now) <= horizonMs)
      .sort((a, b) => b.t - a.t)[0];
    // Keep the recorded deadline after zero: elapsed time alone cannot confirm a soft close.
    const pastEnd = endCandidates.filter((x) => x.t <= now).sort((a, b) => b.t - a.t)[0];
    const mergedEndDate = (futureEnd?.iso || pastEnd?.iso || null) as string | null;

    const updatedAt = (() => {
      const ts = sorted
        .map((r) => ({ iso: r?.updated_at ? String(r.updated_at) : null, t: parseTs(r?.updated_at) }))
        .filter((x) => x.iso && Number.isFinite(x.t))
        .sort((a, b) => b.t - a.t)[0];
      return ts?.iso || null;
    })();

    const soldAt = (() => {
      const ts = sorted
        .map((r) => ({ iso: r?.sold_at ? String(r.sold_at) : null, t: parseTs(r?.sold_at) }))
        .filter((x) => x.iso && Number.isFinite(x.t))
        .sort((a, b) => b.t - a.t)[0];
      return ts?.iso || null;
    })();

    // Ensure current_bid is a number (handle string values from DB)
    const parseCurrentBid = (val: any): number | null => {
      if (typeof val === 'number' && Number.isFinite(val)) return val;
      if (typeof val === 'string') {
        const parsed = parseFloat(val.replace(/[^0-9.]/g, ''));
        return Number.isFinite(parsed) && parsed > 0 ? parsed : null;
      }
      return null;
    };

    const currentBidCandidates = sorted
      .map((r) => parseCurrentBid(r?.current_bid))
      .filter((v): v is number => v !== null);
    const mergedCurrentBid = currentBidCandidates.length > 0 ? Math.max(...currentBidCandidates) : null;

    return {
      external_listing_id: String(best.id || ''),
      platform: String(best.platform || ''),
      listing_url: String(best.listing_url || ''),
      listing_status: mergedStatus,
      end_date: mergedEndDate,
      current_bid: mergedCurrentBid,
      currency_code: best?.currency_code || null,
      bid_count: pickNum('bid_count'),
      watcher_count: pickNum('watcher_count'),
      view_count: pickNum('view_count'),
      comment_count: mergedCommentCount,
      final_price: maxNum(sorted.map((r) => r?.final_price)),
      sold_at: soldAt,
      last_bid_at: best?.metadata?.live_stream?.last_bid_at || null,
      last_comment_at: best?.metadata?.live_stream?.last_comment_at || null,
      source_observed_at: best?.metadata?.live_stream?.last_frame_received_at || best?.metadata?.source_observed_at || null,
      updated_at: updatedAt,
      metadata: (best?.metadata && typeof best.metadata === 'object') ? best.metadata : null,
      _vehicle_id: vehicleIdForRows,
    };
  };

  const mergedGroups = Array.from(byUrl.values()).map(mergeGroup).filter(Boolean) as any[];
  if (mergedGroups.length === 0) return null;

  // Selection rules:
  // - Prefer a *real* active auction (future end_date within platform horizon)
  // - Else prefer the most recent SOLD by sold_at (handles relists cleanly)
  // - Else fall back to freshest updated_at
  const activeCandidates = mergedGroups.filter((g) => {
    const status = toLower(g?.listing_status);
    if (status !== 'active' && status !== 'live') return false;
    const end = parseTs(g?.end_date);
    return Number.isFinite(end) && end > now;
  });

  if (activeCandidates.length > 0) {
    activeCandidates.sort((a, b) => {
      const ae = parseTs(a?.end_date);
      const be = parseTs(b?.end_date);
      if (Number.isFinite(ae) && Number.isFinite(be) && ae !== be) return ae - be; // soonest-ending first
      const au = parseTs(a?.updated_at);
      const bu = parseTs(b?.updated_at);
      if (Number.isFinite(au) && Number.isFinite(bu) && au !== bu) return bu - au;
      return 0;
    });
    return activeCandidates[0] || null;
  }

  const soldCandidates = mergedGroups.filter((g) => {
    const status = toLower(g?.listing_status);
    const final = typeof g?.final_price === 'number' ? g.final_price : Number.NaN;
    const soldAt = parseTs(g?.sold_at);
    return status === 'sold' && ((Number.isFinite(final) && final > 0) || Number.isFinite(soldAt));
  });

  if (soldCandidates.length > 0) {
    soldCandidates.sort((a, b) => {
      const as = parseTs(a?.sold_at);
      const bs = parseTs(b?.sold_at);
      if (Number.isFinite(as) && Number.isFinite(bs) && as !== bs) return bs - as; // newest sale first
      const au = parseTs(a?.updated_at);
      const bu = parseTs(b?.updated_at);
      if (Number.isFinite(au) && Number.isFinite(bu) && au !== bu) return bu - au;
      return 0;
    });
    return soldCandidates[0] || null;
  }

  mergedGroups.sort((a, b) => {
    const au = parseTs(a?.updated_at);
    const bu = parseTs(b?.updated_at);
    if (Number.isFinite(au) && Number.isFinite(bu) && au !== bu) return bu - au;
    return 0;
  });

  return mergedGroups[0] || null;
}
