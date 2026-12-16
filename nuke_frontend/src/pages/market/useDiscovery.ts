import { useEffect, useMemo, useRef, useState, type TouchEvent } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { discoveryRequests, publicBoard, type Pool } from '../../lib/discoveryBoard';
import type { AskRow } from './useAskBoard';
import { useMarketRowSpecs } from './useMarketRowDetails';
import { readPulseAuctions } from './useMarketPulse';
import { useFindsHistory } from './useFinds';
import type { Look } from './finds';
import { leadMethod, offerMethod, projectCoverage, type Assessment } from '../../lib/projectBoard';
import { arrange, descriptionFor, followProjects, photoFor, readProject, readAuctions, readClassifieds, readsAccount,
  type DiscoveryOffer, type Find } from './homeFinds';

const interval = 3 * 60_000;
const options = { refetchInterval: interval, staleTime: 60_000, retry: false } as const;

declare global {
  interface Window {
    __nukeOpeningBoards?: Map<Pool, {
      read: Promise<{ response: Response } | { error: unknown }>;
      controller: AbortController;
    }>;
  }
}

// The HTML starts only the anonymous boards the initial route always
// requests. Take an in-flight response once, without retrying a failed RPC.
async function publicResponse(pool: Pool, signal: AbortSignal) {
  const opening = window.__nukeOpeningBoards;
  const started = opening instanceof Map && opening.get(pool);
  if (!opening || !started) {
    // Keep filters and ad keys off subsequent board requests and manual retries too.
    return fetch('/api/discovery?pool=' + pool, { signal, credentials: 'omit', referrerPolicy: 'no-referrer' });
  }
  opening.delete(pool);
  const { read, controller } = started;
  if (signal.aborted) controller.abort();
  else signal.addEventListener('abort', () => controller.abort(), { once: true });
  const result = await read;
  signal.throwIfAborted();
  if ('error' in result) throw result.error;
  return result.response;
}

async function loadPool(pool: Pool, outer: AbortSignal) {
  const signal = AbortSignal.any([outer, AbortSignal.timeout(14_000)]);
  if (!import.meta.env.DEV) {
    const response = await publicResponse(pool, signal);
    if (response.ok && response.headers.get('content-type')?.includes('application/json')) return response.json();
    // A prior static deployment or a local preview can have no function.
    // A failed upstream read should never generate a second database read.
    if (!response.ok && response.status !== 404 && response.status !== 503) throw Error('Board unavailable');
  }
  const { rpc, body } = discoveryRequests[pool];
  const { data, error } = await supabase.rpc(rpc, body).abortSignal(signal);
  if (error) throw error;
  return publicBoard(pool, data, Date.now());
}

export function useProjects(viewer: string, now: number, enabled: boolean) {
  const query = useQuery({ queryKey: ['discover', viewer, 'projects'], enabled, staleTime: 5 * 60_000,
    refetchInterval: enabled ? 10 * 60_000 : false, retry: false,
    queryFn: async ({ signal }) => {
      const raw = await loadPool('leads', signal);
      if (raw?.method !== leadMethod || !Array.isArray(raw.rows) ||
          !Number.isFinite(Date.parse(raw.as_of))) throw Error('Missing project data');
      return { rows: raw.rows as (AskRow & { project: Assessment })[],
        asOf: Date.parse(raw.as_of), coverage: projectCoverage(raw.coverage, leadMethod) };
    } });
  const result = useMemo(() => {
    const data = query.data;
    const clock = Math.max(now, query.dataUpdatedAt);
    if (!data || clock - data.asOf >= 20 * 60_000 || data.asOf > clock) return null;
    const items = data.rows.flatMap(row => readProject(row, data.asOf, clock) ?? []);
    return { items, coverage: data.coverage, asOf: data.asOf };
  }, [now, query.data, query.dataUpdatedAt]);
  return { ...query, result };
}

export function useDiscovery(viewer: string, returning?: { interests: Look[]; openingAds: string[]; firstAd?: string }, enabled = true) {
  const { looks, progress } = useFindsHistory();
  // Hold the opening order while the reader is here, including when a
  // detail closes. Deliberate opens influence the next visit.
  const [interests, setInterests] = useState(() => returning
    ? returning.interests.filter(l => looks.some(other => other.id === l.id)) : looks);
  const [inquiry, setInquiry] = useState(returning ? undefined : progress?.step);
  const [openingAds, setOpeningAds] = useState<string[]>(returning?.openingAds ?? []);
  const [shelf, setShelf] = useState<{ first?: string } | undefined>(returning?.firstAd ? { first: returning.firstAd } : undefined);
  const [now, setNow] = useState(Date.now);
  const board = useQuery({ ...options, enabled, queryKey: ['discover', viewer, 'board'],
    queryFn: async ({ signal }) => readPulseAuctions(await loadPool('auctions', signal)) });
  const classifieds = useQuery({ ...options, enabled, queryKey: ['discover', viewer, 'classifieds'],
    queryFn: async ({ signal }) => {
      const raw = await loadPool('offers', signal);
      if (raw?.method !== offerMethod || !Array.isArray(raw.rows) ||
          !Number.isFinite(Date.parse(raw.as_of))) throw Error('Missing classified board');
      const reviewedAt = Date.parse(raw.as_of);
      return (raw.rows as DiscoveryOffer[]).map(row => ({ ...row, reviewedAt }));
    } });

  useEffect(() => {
    const tick = () => setNow(Date.now());
    tick();
    const timer = window.setInterval(tick, 15_000);
    document.addEventListener('visibilitychange', tick);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', tick);
    };
  }, [board.dataUpdatedAt, classifieds.dataUpdatedAt]);

  // A dismissed or superseded question can't move an incoming ad.
  // After showing one, keep its position through a read and Back.
  const scope = followProjects(inquiry) && inquiry !== progress?.step ? undefined : inquiry;
  const selection = useMemo(() => {
    const auctions = readAuctions(board.data?.auctions || [], board.data?.syncedAt ?? null, now);
    const asks = readClassifieds(classifieds.data || [], interests, Math.max(now, classifieds.dataUpdatedAt));
    const all: Find[] = [...auctions, ...asks];
    return { ...arrange(auctions, asks, now, interests, openingAds, scope, shelf), all };
  }, [board.data, classifieds.data, classifieds.dataUpdatedAt, interests, now, openingAds, scope, shelf]);

  // If both responses are close, don't flash three ads as features,
  // then prepend them to a scroll-snapped shelf. On a slow auction read
  // let the ads lead after half a second and keep them there for this visit.
  const startsWithAds = !openingAds.length && selection.lead[0]?.kind === 'ask';
  const waiting = startsWithAds && board.isLoading;
  useEffect(() => {
    if (!startsWithAds) return;
    const timer = window.setTimeout(() => setOpeningAds(selection.lead.map(f => f.key)), waiting ? 500 : 0);
    return () => clearTimeout(timer);
  }, [startsWithAds, selection.lead, waiting]);

  // A concrete donor or project search gets the same short grace period.
  // Never replace a visible auction when the offer board arrives late.
  const auctionFirst = !shelf && selection.lead[0]?.kind === 'auction' && followProjects(scope);
  const waitingForOffers = auctionFirst && classifieds.isLoading;
  useEffect(() => {
    if (!auctionFirst) return;
    const timer = window.setTimeout(() => setShelf({}), waitingForOffers ? 500 : 0);
    return () => clearTimeout(timer);
  }, [auctionFirst, waitingForOffers]);
  useEffect(() => {
    if (selection.firstAd && !shelf?.first) setShelf({ first: selection.firstAd });
  }, [selection.firstAd, shelf]);

  return { ...selection, lead: waiting || waitingForOffers ? [] : selection.lead, openingAds, interests, now, board, classifieds,
    restart: () => { setInterests(looks); setOpeningAds([]); setInquiry(progress?.step); setShelf(undefined); },
    reset: () => { setInterests([]); setOpeningAds([]); setInquiry(undefined); setShelf(undefined); },
    retry: () => { void board.refetch(); void classifieds.refetch(); } };
}

// Share the exact RPC and per-vehicle query cache with Market. A card
// does not ask for a description until it approaches the viewport.
export function useListingExcerpt(item: Find | undefined, now: number, visible = true) {
  const available = !!item && readsAccount(item);
  const specs = useMarketRowSpecs(item?.id || '', visible && available);
  if (available && specs.isPending) return undefined;
  return item && available && specs.data ? descriptionFor(item, specs.data, now) : null;
}

// Vertical gestures still scroll the reader. A pinch or a cancelled
// interaction must not advance either the story or the photo gallery.
export function usePhotoSwipe(move: (direction: 1 | -1) => void) {
  const start = useRef<{ x: number; y: number } | null>(null);
  return {
    onTouchStart(e: TouchEvent) {
      start.current = e.touches.length === 1 ? { x: e.touches[0].clientX, y: e.touches[0].clientY } : null;
    },
    onTouchCancel() { start.current = null; },
    onTouchEnd(e: TouchEvent) {
      const first = start.current;
      start.current = null;
      if (!first || e.touches.length || !e.changedTouches.length) return;
      const x = e.changedTouches[0].clientX - first.x;
      const y = e.changedTouches[0].clientY - first.y;
      if (Math.abs(x) > Math.max(50, Math.abs(y) * 2)) move(x < 0 ? 1 : -1);
    },
  };
}

// The classified capture retained its listing URL on the photos. Some
// auction imports retained only image URLs, so never join them by car alone.
export function useAdPhotos(item: Find) {
  const photos = useQuery({
    queryKey: ['discover', 'photos', item.key, item.url],
    enabled: item.source === 'craigslist', staleTime: interval, retry: false,
    queryFn: async ({ signal }) => {
      const { data, error } = await supabase.from('vehicle_images_public')
        .select('vehicle_id,source_url,image_url').eq('vehicle_id',item.id).eq('source_url',item.url)
        .eq('vehicle_image_gallery_eligible', true)
        .not('is_document','is',true).not('is_superseded','is',true)
        .not('is_duplicate','is',true).is('is_sensitive',false)
        .order('position',{ ascending: true, nullsFirst: false }).order('id').limit(32)
        .abortSignal(AbortSignal.any([signal, AbortSignal.timeout(5500)]));
      if (error) throw error;
      return (data || []).flatMap(row => (row.vehicle_id === item.id && row.source_url === item.url &&
        photoFor(row.image_url, item.source, item.id)) || []);
    },
  });
  if (item.source !== 'craigslist') return { photos: [item.photo], loading: false };
  // Never splice the board thumbnail back into a filtered gallery.
  const urls = [...new Set(photos.data || [])];
  const cover = urls.indexOf(item.photo);
  if (cover > 0) urls.unshift(...urls.splice(cover, 1));
  return { photos: urls, loading: photos.isLoading };
}
