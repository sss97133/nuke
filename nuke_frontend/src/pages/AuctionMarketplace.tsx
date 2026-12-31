import React, { useState, useEffect, useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { publicFact, publicIdentity, publicSourceFavicon, publicSourceName, publicTimeLeft } from '../lib/publicCopy';
import { useIsPublicViewer } from '../lib/publicCopy/useIsPublicViewer';
import { resolveCurrencyCode } from '../utils/currency';
import { openUntilMs, SALE_DAY_MS, saleDayOf, saleDayText, type SaleDayRule } from '../lib/saleDay';
import '../styles/unified-design-system.css';
import '../styles/auction-card.css';
import { AuctionFlow } from './market/AuctionFlow';
import { useAuctionReceipts, fetchBoard, tapeEpisode, withTapeBids, type MarketPulse, type TapeBid, type LiveAuction as ReceiptAuction } from './market/useMarketPulse';
import { optimizeImageUrl } from '../lib/imageOptimizer';
import { VEHICLE_IMAGES_READ } from '../lib/vehicleImageColumns';

const AUCTION_PLATFORMS = [
  'bat', 'cars_and_bids', 'collecting_cars', 'broad_arrow',
  'rm-sothebys', 'rmsothebys', 'bonhams', 'hagerty', 'gooding', 'sbx', 'barrettjackson', 'mecum', 'ebay_motors', 'pcarmarket', 'purplewave',
] as const;

// vehicle_events has no reserve or currency columns; they live in metadata and are read by path, so the photo
// arrays in metadata stay on the server (1,000 live lots: 29 MB with metadata, 0.7 MB without, 2026-10-14).
const EVENT_SELECT = `
  id, vehicle_id, source_platform, source_url, ended_at, current_price, bid_count, event_status,
  currency:metadata->>currency, currency_code:metadata->>currency_code, price_currency:metadata->>priceCurrency,
  source_end:metadata->>auction_end_date, source_observed_at:metadata->>source_observed_at,
  no_reserve:metadata->no_reserve, reserve_status:metadata->>reserve_status,
  vehicle:vehicles (
    id, year, make, model, trim, mileage, primary_image_url,
    bat_comments
  )
`;

const PLATFORM_LABELS: Record<string, string> = {
  ebay_motors: 'EBAY', pcarmarket: 'PCAR', purplewave: 'PW',
  bat: 'BAT',
  cars_and_bids: 'C&B',
  collecting_cars: 'CC',
  broad_arrow: 'BA',
  rmsothebys: 'RM',
  'rm-sothebys': 'RM',
  bonhams: 'BONHAMS',
  hagerty: 'HAGERTY',
  gooding: 'GOODING',
  sbx: 'SBX',
  barrettjackson: 'B-J',
  mecum: 'MECUM',
};

const PAGE_ROWS = 1000;
/**
 * Every row of an ordered read, 1,000 at a time: the first page alone, then three at once until one comes back short.
 * The board stopped at 3,000 rows and dropped 1,881 of the lots inside its own 60 days (2026-12-20). A page that fails
 * ends the list there, so what is shown has no gap in its order.
 */
export async function readEveryPage<T>(
  read: (from: number, to: number) => PromiseLike<{ data: T[] | null }>, maxPages = 10,
): Promise<T[]> {
  const rows: T[] = [];
  for (let next = 0; next < maxPages;) {
    const batch = Array.from({ length: Math.min(next === 0 ? 1 : 3, maxPages - next) }, (_, i) => (next + i) * PAGE_ROWS);
    const pages = await Promise.all(batch.map((from) => read(from, from + PAGE_ROWS - 1)));
    for (const { data } of pages) {
      if (!data) return rows;
      rows.push(...data);
      if (data.length < PAGE_ROWS) return rows;
    }
    next += batch.length;
  }
  return rows;
}

const RECENT_AUCTION_WINDOW_MS = 30 * 24 * 60 * 60 * 1000;

/** Recent membership uses the terminal episode clock, never a future scheduled source close. */
export function recentAuctionEnd(rawEnd: unknown, asOf: number): string | null {
  if (typeof rawEnd !== 'string' || !Number.isFinite(asOf)) return null;
  const end = Date.parse(rawEnd);
  return Number.isFinite(end) && end <= asOf && end >= asOf - RECENT_AUCTION_WINDOW_MS
    ? new Date(end).toISOString() : null;
}

export interface MarketplaceAuction {
  id: string;
  vehicle_id: string;
  platform: string;
  source_url: string | null;
  end_time: string | null;
  /** Set when the house gave a sale day and no hour: end_time then orders the lot but is not a closing time. */
  sale_day?: string | null;
  current_price_cents: number | null;
  currency_code: string | null;
  bid_count: number | null;
  source_observed_at?: string | null;
  comment_count: number | null;
  no_reserve: boolean;
  /** The episode's status (event_status) when the read carries one; 'sold' labels an ended lot's price "Sold for". */
  status?: string | null;
  vehicle: {
    id: string;
    year: number;
    make: string;
    model: string;
    trim: string | null;
    mileage: number | null;
    primary_image_url: string | null;
  };
}

type SortType = 'ending_soon' | 'most_bids' | 'price_low' | 'price_high' | 'newest';

const TWO_HOURS_MS = 2 * 60 * 60 * 1000;
const SIXTY_DAYS_MS = 60 * 24 * 60 * 60 * 1000;

const HOUSE_TO_PLATFORM: Record<string,string> = { 'ebay-motors':'ebay_motors', bringatrailer:'bat', 'collecting-cars':'collecting_cars', 'cars-and-bids':'cars_and_bids', 'broad-arrow':'broad_arrow', 'hagerty-marketplace':'hagerty' };
export const auctionPlatform = (house: string) => HOUSE_TO_PLATFORM[house] ?? house;
export const auctionHouse = (platform: string) => Object.entries(HOUSE_TO_PLATFORM).find(([,value])=>value===platform)?.[0] ?? platform;

export function mergeMarketplaceAuctions(eventAuctions: MarketplaceAuction[], board: MarketPulse, bids: TapeBid[], nowTick: number): MarketplaceAuction[] {
    const platform = auctionPlatform;
    // A lot's record and its car can write the same address differently: Purple Wave's records carry www., its cars do not.
    const sameLot = (x: string | null, y: string | null) => tapeEpisode(x) !== null && tapeEpisode(x) === tapeEpisode(y);
    const owned = new Set(board.houses.map(h => platform(h.house)));
    const fresh = withTapeBids(board.auctions, new Map(bids.map(b => [b.id, b]))).filter(a => a.endsAt > nowTick).map(a => {
      const old = eventAuctions.find(e => e.vehicle_id === a.id && e.platform === platform(a.house) && sameLot(e.source_url, a.listingUrl));
      return { id: old?.id ?? `${a.house}:${a.id}`, vehicle_id: a.id, platform: platform(a.house), source_url: a.listingUrl,
        end_time: new Date(a.endsAt).toISOString(), current_price_cents: a.currentBid == null ? null : Math.round(a.currentBid * 100),
        currency_code: a.currency, bid_count: old?.bid_count ?? null, comment_count: old?.comment_count ?? null, no_reserve: a.noReserve,
        vehicle: { id:a.id, year:a.year ?? 0, make:a.make, model:a.model ?? '', trim:old?.vehicle.trim ?? null, mileage:old?.vehicle.mileage ?? null, primary_image_url:a.imageUrl } };
    });
    return [...eventAuctions.filter(a => {
      const openUntil = openUntilMs(a.end_time, a.sale_day);
      if (openUntil !== null && openUntil <= nowTick) return false;
      if (!owned.has(a.platform)) return true;
      // A canonical vehicle board is not an inventory census of independently captured episodes.
      // Retain freshly witnessed eBay/PW episodes even when that board has no equivalent lot.
      const witnessedAt = Date.parse(a.source_observed_at ?? '');
      return ['ebay_motors','purplewave'].includes(a.platform) && Number.isFinite(witnessedAt)
        && witnessedAt <= nowTick && nowTick - witnessedAt < 6 * 60 * 60_000
        && !fresh.some(b => b.vehicle_id === a.vehicle_id && b.platform === a.platform && sameLot(b.source_url, a.source_url));
    }), ...fresh];
}

/** The lots closing within two hours, the first to close first, and the others in the order they came: each lot in one of the two. */
export function splitByClose(lots: MarketplaceAuction[], now: number) {
  const closes = (a: MarketplaceAuction) => a.end_time && !a.sale_day ? Date.parse(a.end_time) : NaN;
  const soon = (a: MarketplaceAuction) => closes(a) > now && closes(a) <= now + TWO_HOURS_MS;
  return { endingNow: lots.filter(soon).sort((a, b) => closes(a) - closes(b)), endingLater: lots.filter(a => !soon(a)) };
}

export default function AuctionMarketplace() {
  const receipts = useAuctionReceipts();
  const navigate = useNavigate();
  // The source-delivery console (AuctionFlow) is an operations view: admins open it with ?view=ops or the toggle.
  const isPublicViewer = useIsPublicViewer();
  const [searchParams, setSearchParams] = useSearchParams();
  const showOps = !isPublicViewer && searchParams.get('view') === 'ops';
  const toggleOps = () => {
    const next = new URLSearchParams(searchParams);
    if (showOps) next.delete('view'); else next.set('view', 'ops');
    setSearchParams(next, { replace: true });
  };
  const [eventAuctions, setAuctions] = useState<MarketplaceAuction[]>([]);
  const [recentAuctions, setRecentAuctions] = useState<MarketplaceAuction[]>([]);
  const [eventsLoading, setLoading] = useState(true);
  const [searchQuery, setSearchQuery] = useState('');
  const [platformFilter, setPlatformFilter] = useState<string | null>(null);
  const [sort, setSort] = useState<SortType>('ending_soon');
  const [nowTick, setNowTick] = useState(Date.now());

  const board = useQuery({ queryKey: ['market-pulse-board'], queryFn: fetchBoard, refetchInterval: 30_000, staleTime: 15_000, retry: 1 });
  const loading = eventsLoading && !board.data;
  const auctions = useMemo<MarketplaceAuction[]>(() => {
    if (!board.data || board.isError) return eventAuctions;
    return mergeMarketplaceAuctions(eventAuctions, board.data, receipts.data?.bids ?? [], nowTick);
  }, [eventAuctions, board.data, board.isError, nowTick, receipts.data]);

  const receiptAuctions = useMemo<ReceiptAuction[]>(() => auctions.map(a => ({
    id: a.vehicle_id, year: a.vehicle.year, make: a.vehicle.make, model: a.vehicle.model,
    currentBid: a.current_price_cents == null ? null : a.current_price_cents / 100,
    endsAt: a.end_time ? Date.parse(a.end_time) : 0, updatedAt: 0, listedAt: 0,
    imageUrl: a.vehicle.primary_image_url, noReserve: a.no_reserve, listingUrl: a.source_url,
    title: null, house: auctionHouse(a.platform),
    currency: a.currency_code ?? '', band: null,
  })), [auctions]);

  useEffect(() => {
    loadAuctions();

    // The 60 s poll carries every change here, a seller's own listing included. No database channel beside it: an open one costs the
    // database about 330 s an hour, whatever it listens to (scripts/ci/live-listeners.test.mjs).
    const polling = window.setInterval(loadAuctions, 60_000);

    return () => window.clearInterval(polling);
  }, []);

  // Tick timer for countdowns
  useEffect(() => {
    const id = window.setInterval(() => setNowTick(Date.now()), 30_000);
    return () => window.clearInterval(id);
  }, []);

  const loadAuctions = async () => {
    setLoading(true);
    const nowIso = new Date().toISOString();
    const results: MarketplaceAuction[] = [];

    try {
      // 1. External auctions from vehicle_events — real auction platforms only. A lot is live while its end time
      // is ahead: event_status 'active' alone also matched 2,924 BaT lots that ended without a status update
      // (2026-10-14). PostgREST returns at most 1,000 rows a request, so page by end time.
      // Started here and awaited after the lots, so it adds no wait; without it every end reads as a time, as before.
      const saleDayRules: Promise<SaleDayRule[]> = Promise.resolve(
        supabase.from('sale_day_end_clock').select('source_platform, time_zone, day_clock'),
      ).then(({ data }) => (data as SaleDayRule[] | null) ?? [], () => []);
      // A house that gives only a day stores its clock at the start of that day, so its lots sell after ended_at:
      // read the last day of those houses alongside the lots ahead.
      const sinceIso = new Date(Date.now() - SALE_DAY_MS).toISOString();
      const onSaleDay: Promise<any[]> = saleDayRules.then((rules) => {
        const houses = [...new Set(rules.map((r) => r.source_platform))].filter((p) => (AUCTION_PLATFORMS as readonly string[]).includes(p));
        return houses.length ? readEveryPage<any>((from, to) => supabase
          .from('vehicle_events')
          .select(EVENT_SELECT)
          .in('source_platform', houses)
          .gt('ended_at', sinceIso)
          .lte('ended_at', nowIso)
          .order('ended_at', { ascending: true })
          .order('id', { ascending: true })
          .range(from, to)) : [];
      }).catch(() => []);
      const events: any[] = [];
      const untilIso = new Date(Date.now() + SIXTY_DAYS_MS).toISOString();
      events.push(...await readEveryPage<any>((from, to) => supabase
        .from('vehicle_events')
        .select(EVENT_SELECT)
        .in('source_platform', AUCTION_PLATFORMS.filter(p => p !== 'purplewave'))
        .gt('ended_at', nowIso)
        .lte('ended_at', untilIso)
        .order('ended_at', { ascending: true })
        .order('id', { ascending: true })
        .range(from, to)));
      events.unshift(...await onSaleDay);

      // Purple Wave preserves its moving close clock on its listing episode, not in the terminal ended_at field.
      for (let from = 0; from < 3000; from += 1000) {
        const { data: page } = await supabase.from('vehicle_events').select(EVENT_SELECT)
          .eq('source_platform', 'purplewave').in('event_status', ['active', 'live'])
          .gt('metadata->>auction_end_date', nowIso).order('id', { ascending: true }).range(from, from + 999);
        if (!page) break;
        events.push(...page);
        if (page.length < 1000) break;
      }

      if (events) {
        const nowMs = Date.now();
        const dayRules = await saleDayRules;
        for (const ev of events as any[]) {
          const platform = ev.source_platform;
          const v = ev.vehicle;
          if (!v?.id || !v?.year || !v?.make) continue;

          // Parse end time
          const rawEnd = ev.source_platform === 'purplewave' ? ev.source_end : ev.ended_at ?? ev.end_date;
          const endDate = rawEnd ? new Date(rawEnd) : null;
          const endMs = endDate && Number.isFinite(endDate.getTime()) ? endDate.getTime() : null;

          // Skip garbage dates (> 60 days out or already ended with non-active status)
          if (endMs !== null && (endMs - nowMs) > SIXTY_DAYS_MS) continue;

          const status = String(ev.event_status ?? ev.listing_status ?? '').toLowerCase();
          const isActive = status === 'active' || status === 'live';

          const saleDay = endMs !== null && ev.source_platform !== 'purplewave' ? saleDayOf(dayRules, platform, endDate!.toISOString()) : null;

          // Skip ended auctions (end time in past and not marked active); a day-only lot is open through its day
          if (endMs !== null && endMs < nowMs && !isActive && !(saleDay && endMs + SALE_DAY_MS > nowMs)) continue;
          // Skip if no end time and not active
          if (endMs === null && !isActive) continue;

          // Skip sold/ended
          const inactiveStatuses = new Set(['sold', 'ended', 'cancelled', 'no_sale', 'reserve_not_met', 'withdrawn', 'expired', 'closed', 'archived']);
          if (inactiveStatuses.has(status)) continue;

          // Price
          const rawPrice = ev.current_price ?? ev.current_bid;
          const priceCents = rawPrice ? Math.round(Number(rawPrice) * 100) : null;

          // Currency
          const currCode = resolveCurrencyCode(
            ev.currency, ev.currency_code, ev.price_currency,
            ev.metadata?.currency, ev.metadata?.currency_code,
            ev.metadata?.priceCurrency,
          );

          // Reserve
          const noReserve = ev.no_reserve === true ||
            ev.reserve_status === 'no_reserve' ||
            ev.metadata?.no_reserve === true ||
            String(ev.metadata?.reserve_status ?? '').toLowerCase() === 'no reserve';

          results.push({
            id: ev.id,
            vehicle_id: ev.vehicle_id,
            platform,
            source_observed_at: ev.source_observed_at ?? null,
            source_url: ev.source_url ?? null,
            end_time: endMs !== null ? endDate!.toISOString() : null,
            sale_day: saleDay,
            current_price_cents: Number.isFinite(priceCents) && priceCents! > 0 ? priceCents : null,
            currency_code: currCode,
            bid_count: typeof ev.bid_count === 'number' ? ev.bid_count : null,
            comment_count: typeof v.bat_comments === 'number' ? v.bat_comments : null,
            no_reserve: noReserve,
            vehicle: {
              id: v.id,
              year: v.year,
              make: v.make,
              model: v.model,
              trim: v.trim ?? null,
              mileage: typeof v.mileage === 'number' ? v.mileage : null,
              primary_image_url: v.primary_image_url ?? null,
            },
          });
        }
      }

      // 2. Native vehicle_listings (the few real ones): a seller's listing whose end time is ahead. The 1,154
      // 'active' rows without a seller are copies of BaT lots (sync-live-auctions, last written 2026-07-12), all
      // ended. The reserve amount is the seller's, so only the no-reserve flag is read.
      const { data: native } = await supabase
        .from('vehicle_listings')
        .select(`
          id, vehicle_id, sale_type, auction_end_time, current_high_bid_cents,
          bid_count, status, created_at, no_reserve:metadata->no_reserve,
          vehicle:vehicles (
            id, year, make, model, trim, mileage, primary_image_url
          )
        `)
        .eq('status', 'active')
        .in('sale_type', ['auction', 'live_auction'])
        .not('seller_id', 'is', null)
        .gt('auction_end_time', nowIso);

      if (native) {
        for (const nl of native as any[]) {
          const v = nl.vehicle;
          if (!v?.id) continue;
          const rawEnd = nl.auction_end_time;
          const endDate = rawEnd ? new Date(rawEnd) : null;
          const endMs = endDate && Number.isFinite(endDate.getTime()) ? endDate.getTime() : null;

          results.push({
            id: nl.id,
            vehicle_id: nl.vehicle_id,
            platform: 'nuke',
            source_url: null,
            end_time: endMs !== null ? endDate!.toISOString() : null,
            current_price_cents: nl.current_high_bid_cents ?? null,
            currency_code: null,
            bid_count: nl.bid_count ?? null,
            comment_count: null,
            no_reserve: nl.no_reserve === true,
            vehicle: {
              id: v.id,
              year: v.year,
              make: v.make,
              model: v.model,
              trim: v.trim ?? null,
              mileage: typeof v.mileage === 'number' ? v.mileage : null,
              primary_image_url: v.primary_image_url ?? null,
            },
          });
        }
      }

      // Backfill missing images from vehicle_images
      const noImage = results.filter(a => !a.vehicle.primary_image_url).map(a => a.vehicle_id);
      if (noImage.length > 0) {
        const { data: imgs } = await supabase
          .from(VEHICLE_IMAGES_READ)
          .select('vehicle_id, image_url')
          .in('vehicle_id', [...new Set(noImage)])
          .not('is_document', 'is', true)
          .not('is_duplicate', 'is', true)
          .order('is_primary', { ascending: false })
          .order('created_at', { ascending: false })
          .limit(500);

        if (imgs) {
          const best = new Map<string, string>();
          for (const row of imgs as any[]) {
            if (!best.has(row.vehicle_id) && row.image_url) {
              best.set(row.vehicle_id, row.image_url);
            }
          }
          for (const a of results) {
            if (!a.vehicle.primary_image_url && best.has(a.vehicle_id)) {
              a.vehicle.primary_image_url = best.get(a.vehicle_id)!;
            }
          }
        }
      }
    } catch {
      // fail silently
    }

    setAuctions(results);

    // Always load recently ended (last 30 days) — shown as fallback when no live,
    // and useful context even when live auctions exist
    {
      try {
        const recentNow = Date.now();
        const thirtyDaysAgo = new Date(recentNow - RECENT_AUCTION_WINDOW_MS).toISOString();
        const { data: recentEvents } = await supabase
          .from('vehicle_events')
          .select(EVENT_SELECT)
          .in('source_platform', [...AUCTION_PLATFORMS])
          .in('event_status', ['sold', 'ended', 'no_sale', 'reserve_not_met'])
          .gte('ended_at', thirtyDaysAgo)
          .lte('ended_at', new Date(recentNow).toISOString())
          // NULLS LAST matches idx_vehicle_events_ended (ended_at DESC NULLS LAST), so the read stops at 50 rows;
          // plain DESC sorts nulls first, matched no index and read every event of the month (9 s cold, 5 ms after)
          .order('ended_at', { ascending: false, nullsFirst: false })
          .limit(50);

        if (recentEvents) {
          const recent: MarketplaceAuction[] = [];
          for (const ev of recentEvents as any[]) {
            const v = ev.vehicle;
            if (!v?.id || !v?.year || !v?.make) continue;
            const endTime = recentAuctionEnd(ev.ended_at, recentNow);
            if (!endTime) continue;
            const rawPrice = ev.current_price ?? ev.current_bid;
            const priceCents = rawPrice ? Math.round(Number(rawPrice) * 100) : null;
            const currCode = resolveCurrencyCode(
              ev.currency, ev.currency_code, ev.price_currency,
              ev.metadata?.currency, ev.metadata?.currency_code,
              ev.metadata?.priceCurrency,
            );
            recent.push({
              id: ev.id,
              vehicle_id: ev.vehicle_id,
              platform: ev.source_platform,
              source_url: ev.source_url ?? null,
              end_time: endTime,
              current_price_cents: Number.isFinite(priceCents) && priceCents! > 0 ? priceCents : null,
              currency_code: currCode,
              bid_count: typeof ev.bid_count === 'number' ? ev.bid_count : null,
              comment_count: typeof v.bat_comments === 'number' ? v.bat_comments : null,
              no_reserve: ev.no_reserve === true || ev.reserve_status === 'no_reserve',
              status: ev.event_status ?? null,
              source_observed_at: ev.source_observed_at ?? null,
              vehicle: {
                id: v.id,
                year: v.year,
                make: v.make,
                model: v.model,
                trim: v.trim ?? null,
                mileage: typeof v.mileage === 'number' ? v.mileage : null,
                primary_image_url: v.primary_image_url ?? null,
              },
            });
          }
          setRecentAuctions(recent);
        }
      } catch (err) {
        console.warn('[Auctions] recently ended query failed:', err);
      }
    }

    setLoading(false);
  };

  // Derived data
  const activePlatforms = useMemo(() => {
    const counts = new Map<string, number>();
    for (const a of auctions) {
      counts.set(a.platform, (counts.get(a.platform) ?? 0) + 1);
    }
    return counts;
  }, [auctions]);

  const filtered = useMemo(() => {
    let list = auctions;

    // Platform filter
    if (platformFilter) {
      list = list.filter(a => a.platform === platformFilter);
    }

    // Search
    if (searchQuery) {
      const q = searchQuery.toLowerCase();
      list = list.filter(a => {
        const v = a.vehicle;
        return (
          String(v.year).includes(q) ||
          v.make.toLowerCase().includes(q) ||
          v.model.toLowerCase().includes(q) ||
          (v.trim && v.trim.toLowerCase().includes(q))
        );
      });
    }

    // Sort
    list = [...list].sort((a, b) => {
      switch (sort) {
        case 'ending_soon': {
          if (!a.end_time) return 1;
          if (!b.end_time) return -1;
          return new Date(a.end_time).getTime() - new Date(b.end_time).getTime();
        }
        case 'most_bids':
          return (b.bid_count || 0) - (a.bid_count || 0);
        case 'price_low':
          return (a.current_price_cents || 0) - (b.current_price_cents || 0);
        case 'price_high':
          return (b.current_price_cents || 0) - (a.current_price_cents || 0);
        case 'newest':
          return (b.end_time ? new Date(b.end_time).getTime() : 0) - (a.end_time ? new Date(a.end_time).getTime() : 0);
        default:
          return 0;
      }
    });

    return list;
  }, [auctions, platformFilter, searchQuery, sort]);

  const { endingNow, endingLater } = useMemo(() => splitByClose(filtered, nowTick), [filtered, nowTick]);

  const platformCount = activePlatforms.size;
  const totalCount = auctions.length;

  return (
    <div style={{ minHeight: '100vh', background: 'var(--bg)' }}>
      <div style={{ maxWidth: 1200, margin: '0 auto', padding: 'var(--space-4)' }}>

        {/* Header */}
        <div style={{ marginBottom: 'var(--space-4)' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', marginBottom: 'var(--space-3)' }}>
            <h1 style={{
              margin: 0,
              fontFamily: 'Arial, sans-serif',
              fontSize: 'var(--fs-11)',
              fontWeight: 700,
              letterSpacing: '0.5px',
              textTransform: 'uppercase' as const,
              color: 'var(--text)',
            }}>
              LIVE AUCTIONS
            </h1>
            {!loading && (
              <span style={{
                fontFamily: '"Courier New", monospace',
                fontSize: 'var(--fs-9)',
                color: 'var(--text-secondary)',
                textTransform: 'uppercase' as const,
                letterSpacing: '0.3px',
              }}>
                {totalCount.toLocaleString('en-US')} LIVE ON {platformCount} SITE{platformCount !== 1 ? 'S' : ''}
              </span>
            )}
          </div>

          {!isPublicViewer && (
            <button type="button" onClick={toggleOps} aria-pressed={showOps} data-testid="auctions-ops-toggle" className="auctions-ops-toggle">
              {showOps ? 'Hide source status (admin)' : 'Source status (admin)'}
            </button>
          )}
          {showOps && <AuctionFlow bids={receipts.data?.bids ?? []} sourceStatus={receipts.data?.status ?? []} configuredSources={receipts.data?.sources ?? []}
            houses={board.data?.houses ?? []} auctions={receiptAuctions} now={nowTick} error={receipts.isError} updatedAt={receipts.dataUpdatedAt}
            onInspect={a => navigate(`/vehicle/${a.id}`)} />}

          {(board.isError || board.data?.batFailed || board.data?.housesFailed) && <p role="status" className="auctions-status-line">
            {isPublicViewer ? 'Live prices may be a few minutes behind the auction sites.' : 'Live board refresh unavailable. Event listings may lag behind source bids.'}</p>}
          {/* Search */}
          <input
            type="text"
            value={searchQuery}
            onChange={e => setSearchQuery(e.target.value)}
            placeholder="Search by make, model, year..."
            style={{
              width: '100%',
              padding: '6px 8px',
              border: '2px solid var(--border)',
              background: 'var(--surface)',
              fontFamily: 'Arial, sans-serif',
              fontSize: 'var(--fs-10)',
              color: 'var(--text)',
              outline: 'none',
              boxSizing: 'border-box',
            }}
            onFocus={e => { e.currentTarget.style.borderColor = 'var(--text)'; }}
            onBlur={e => { e.currentTarget.style.borderColor = 'var(--border)'; }}
          />

          {/* Platform chips + sort */}
          <div style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            marginTop: 'var(--space-2)',
            flexWrap: 'wrap',
            gap: 'var(--space-2)',
          }}>
            <div style={{ display: 'flex', gap: '4px', flexWrap: 'wrap' }}>
              <ChipButton
                active={platformFilter === null}
                onClick={() => setPlatformFilter(null)}
              >
                ALL
              </ChipButton>
              {[...new Set<string>([...AUCTION_PLATFORMS, ...activePlatforms.keys()])].map(p => {
                const count = activePlatforms.get(p);
                if (!count) return null;
                return (
                  <ChipButton
                    key={p}
                    active={platformFilter === p}
                    onClick={() => setPlatformFilter(platformFilter === p ? null : p)}
                  >
                    {PLATFORM_LABELS[p] || p.toUpperCase()}
                  </ChipButton>
                );
              })}
            </div>

            <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
              <span style={{
                fontFamily: 'Arial, sans-serif',
                fontSize: 'var(--fs-8)',
                textTransform: 'uppercase' as const,
                letterSpacing: '0.3px',
                color: 'var(--text-secondary)',
              }}>
                SORT
              </span>
              <select
                value={sort}
                onChange={e => setSort(e.target.value as SortType)}
                style={{
                  padding: '4px 6px',
                  border: '2px solid var(--border)',
                  background: 'var(--surface)',
                  fontFamily: 'Arial, sans-serif',
                  fontSize: 'var(--fs-9)',
                  color: 'var(--text)',
                  textTransform: 'uppercase' as const,
                  cursor: 'pointer',
                }}
              >
                <option value="ending_soon">ENDING SOON</option>
                <option value="most_bids">MOST BIDS</option>
                <option value="price_low">PRICE: LOW</option>
                <option value="price_high">PRICE: HIGH</option>
                <option value="newest">NEWEST</option>
              </select>
            </div>
          </div>
        </div>

        {/* Loading skeleton */}
        {loading && (
          <div style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))',
            gap: 'var(--space-3)',
          }}>
            {Array.from({ length: 6 }).map((_, i) => (
              <div key={i} style={{
                border: '2px solid var(--border)',
                background: 'var(--surface)',
              }}>
                <div style={{ paddingBottom: '66.66%', background: 'var(--surface-hover)' }} />
                <div style={{ padding: 'var(--space-3)' }}>
                  <div style={{ height: 10, width: '70%', background: 'var(--surface-hover)', marginBottom: 8 }} />
                  <div style={{ height: 8, width: '40%', background: 'var(--surface-hover)' }} />
                </div>
              </div>
            ))}
          </div>
        )}

        {/* Ending Now tier */}
        {!loading && endingNow.length > 0 && (
          <div style={{ marginBottom: 'var(--space-4)' }}>
            <div style={{
              display: 'flex',
              alignItems: 'baseline',
              gap: 'var(--space-2)',
              marginBottom: 'var(--space-2)',
              borderBottom: '2px solid var(--text)',
              paddingBottom: 'var(--space-1)',
            }}>
              <span style={{
                fontFamily: 'Arial, sans-serif',
                fontSize: 'var(--fs-10)',
                fontWeight: 700,
                textTransform: 'uppercase' as const,
                letterSpacing: '0.5px',
                color: 'var(--error)',
              }}>
                ENDING NOW
              </span>
              <span style={{
                fontFamily: '"Courier New", monospace',
                fontSize: 'var(--fs-9)',
                color: 'var(--text-secondary)',
              }}>
                {endingNow.length} WITHIN 2H
              </span>
            </div>
            <div style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))',
              gap: 'var(--space-3)',
            }}>
              {endingNow.map(a => (
                <AuctionCard key={`now-${a.id}`} auction={a} now={nowTick} />
              ))}
            </div>
          </div>
        )}

        {/* The others */}
        {!loading && endingLater.length > 0 && (
          <div>
            <div style={{
              display: 'flex',
              alignItems: 'baseline',
              gap: 'var(--space-2)',
              marginBottom: 'var(--space-2)',
              borderBottom: '2px solid var(--border)',
              paddingBottom: 'var(--space-1)',
            }}>
              <span style={{
                fontFamily: 'Arial, sans-serif',
                fontSize: 'var(--fs-10)',
                fontWeight: 700,
                textTransform: 'uppercase' as const,
                letterSpacing: '0.5px',
                color: 'var(--text)',
              }}>
                {endingNow.length > 0 ? 'ENDING LATER' : 'ALL LIVE'}
              </span>
              <span style={{
                fontFamily: '"Courier New", monospace',
                fontSize: 'var(--fs-9)',
                color: 'var(--text-secondary)',
              }}>
                {endingLater.length}
              </span>
            </div>
            <div style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))',
              gap: 'var(--space-3)',
            }}>
              {endingLater.map(a => (
                <AuctionCard key={a.id} auction={a} now={nowTick} />
              ))}
            </div>
          </div>
        )}

        {/* Recently Ended — shown when no live auctions, or below live auctions */}
        {!loading && recentAuctions.length > 0 && (
          <div>
            <div style={{
              display: 'flex',
              alignItems: 'baseline',
              gap: 'var(--space-2)',
              marginBottom: 'var(--space-2)',
              borderBottom: '2px solid var(--border)',
              paddingBottom: 'var(--space-1)',
            }}>
              <span style={{
                fontFamily: 'Arial, sans-serif',
                fontSize: 'var(--fs-10)',
                fontWeight: 700,
                textTransform: 'uppercase' as const,
                letterSpacing: '0.5px',
                color: 'var(--text)',
              }}>
                RECENT AUCTIONS
              </span>
              <span style={{
                fontFamily: '"Courier New", monospace',
                fontSize: 'var(--fs-9)',
                color: 'var(--text-secondary)',
              }}>
                {recentAuctions.length} IN LAST 30 DAYS
              </span>
            </div>
            <div style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))',
              gap: 'var(--space-3)',
            }}>
              {recentAuctions.map(a => (
                <AuctionCard key={`recent-${a.id}`} auction={a} now={nowTick} />
              ))}
            </div>
          </div>
        )}

        {/* Empty state — only when zero live AND zero recent */}
        {!loading && filtered.length === 0 && recentAuctions.length === 0 && (
          <div style={{
            border: '2px solid var(--border)',
            padding: 'var(--space-6)',
            textAlign: 'center',
          }}>
            <div style={{
              fontFamily: 'Arial, sans-serif',
              fontSize: 'var(--fs-11)',
              fontWeight: 700,
              textTransform: 'uppercase' as const,
              letterSpacing: '0.5px',
              color: 'var(--text)',
              marginBottom: 'var(--space-2)',
            }}>
              NO AUCTIONS
            </div>
            <div style={{
              fontFamily: 'Arial, sans-serif',
              fontSize: 'var(--fs-9)',
              color: 'var(--text-secondary)',
              lineHeight: 1.5,
            }}>
              Check back during market hours. Auctions typically run 7 days on BaT,
              with endings clustered between 12–5pm ET.
            </div>
          </div>
        )}
      </div>
    </div>
  );
}

/* ─── Chip Button ─── */

function ChipButton({ active, onClick, children }: {
  active: boolean;
  onClick: () => void;
  children: React.ReactNode;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      style={{
        padding: '2px 8px',
        border: `2px solid ${active ? 'var(--text)' : 'var(--border)'}`,
        background: active ? 'var(--accent-dim)' : 'transparent',
        fontFamily: 'Arial, sans-serif',
        fontSize: 'var(--fs-8)',
        fontWeight: active ? 700 : 400,
        textTransform: 'uppercase' as const,
        letterSpacing: '0.3px',
        color: active ? 'var(--text)' : 'var(--text-secondary)',
        cursor: 'pointer',
        transition: 'border-color 180ms cubic-bezier(0.16, 1, 0.3, 1)',
      }}
    >
      {children}
    </button>
  );
}

/* ─── Auction Card ─── */

/**
 * One lot as a visitor reads it, through the public copy layer (src/lib/publicCopy): one identity string, one cited
 * price (current bid while live, sold price or high bid once ended), the time left, and a link to the source listing.
 */
export function AuctionCard({ auction, now }: { auction: MarketplaceAuction; now: number }) {
  const v = auction.vehicle;
  const imageUrl = v.primary_image_url;
  const platformLabel = PLATFORM_LABELS[auction.platform] || publicSourceName(auction.platform, auction.source_url);
  const sourceName = auction.platform === 'nuke' ? 'Nuke' : publicSourceName(auction.platform, auction.source_url);

  const endMs = auction.end_time ? new Date(auction.end_time).getTime() : null;
  const diffMs = endMs !== null ? endMs - now : null;
  const openUntil = openUntilMs(auction.end_time, auction.sale_day);
  const ended = openUntil !== null && openUntil <= now;
  const onDay = !ended && auction.sale_day ? auction.sale_day : null;
  const timeLeft = onDay ? (diffMs !== null && diffMs <= 0 ? 'Sells today' : saleDayText(onDay))
    : publicTimeLeft(auction.end_time, now) ?? 'No end time';
  const timeColor = getTimeColor(onDay ? null : diffMs);

  const status = String(auction.status ?? '').toLowerCase();
  const priceLabel = !ended ? 'Current bid' : status === 'sold' ? 'Sold for' : 'High bid';
  const price = publicFact({
    label: priceLabel,
    amount: auction.current_price_cents == null ? null : auction.current_price_cents / 100,
    currency: auction.currency_code,
    platform: auction.platform,
    sourceUrl: auction.source_url,
    asOf: auction.source_observed_at ?? null,
  });
  const title = publicIdentity(v);
  const favicon = publicSourceFavicon(auction.source_url);
  const bids = (auction.bid_count ?? 0) > 0 ? `${auction.bid_count} bid${auction.bid_count !== 1 ? 's' : ''}` : null;

  return (
    <article data-testid="auction-card" className="auction-card">
      <Link to={`/vehicle/${v.id}`} className="auction-card__main">
        <div className="auction-card__media">
          {imageUrl
            ? <img src={optimizeImageUrl(imageUrl, 'small') || imageUrl} alt={title} loading="lazy" />
            : <div className="auction-card__no-photo">No photo yet</div>}
          <div className="auction-card__bar">
            <span className="auction-card__platform">{platformLabel}</span>
            <span data-testid="auction-time-left" className={`auction-card__clock auction-card__clock--${timeColor}`}>{timeLeft}</span>
          </div>
        </div>
        <h3 data-testid="auction-identity" className="auction-card__identity" title={title}>{title}</h3>
      </Link>

      <div className="auction-card__facts">
        <div className="auction-card__price-row">
          <span data-testid="auction-price" className="auction-card__price" title={price?.citation ?? undefined}>
            {price ? <>{price.label} <strong>{price.text}</strong></> : ended ? 'No price published' : 'No bids yet'}
          </span>
          <span className="auction-card__meta">
            {bids && <span>{bids}</span>}
            {auction.no_reserve && <span className="auction-card__no-reserve">No reserve</span>}
          </span>
        </div>
        {auction.source_url ? (
          <a data-testid="auction-source" className="auction-card__source" href={auction.source_url} target="_blank" rel="noopener noreferrer"
            title={price?.citation ?? `View on ${sourceName}`}>
            {favicon && <img src={favicon} alt="" width={14} height={14} />}
            <span>View on {sourceName} ↗</span>
          </a>
        ) : <span className="auction-card__source">Listed on {sourceName}</span>}
      </div>
    </article>
  );
}

/* ─── Helpers ─── */

function getTimeColor(diffMs: number | null): 'red' | 'orange' | 'default' {
  if (diffMs === null || diffMs <= 0) return 'default';
  if (diffMs < 60 * 60 * 1000) return 'red';
  if (diffMs < 24 * 60 * 60 * 1000) return 'orange';
  return 'default';
}
