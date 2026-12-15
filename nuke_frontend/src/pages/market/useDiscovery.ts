import { useEffect, useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { discoveryRequests, publicBoard, type Pool } from '../../lib/discoveryBoard';
import type { AskRow } from './useAskBoard';
import { readPulseAuctions } from './useMarketPulse';
import { useFindsHistory } from './useFinds';
import type { Look } from './finds';
import { arrange, descriptionFor, photoFor, readAuctions, readClassifieds, type Description, type Find } from './homeFinds';

const interval = 3 * 60_000;
const options = { refetchInterval: interval, staleTime: 60_000, retry: false } as const;

async function loadPool(pool: Pool, outer: AbortSignal) {
  const signal = AbortSignal.any([outer, AbortSignal.timeout(14_000)]);
  if (!import.meta.env.DEV) {
    const response = await fetch('/api/discovery?pool=' + pool, { signal, credentials: 'omit' });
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

export function useDiscovery(viewer: string, returning?: Look[]) {
  const { looks } = useFindsHistory();
  // Hold the opening order while the reader is here, including when a
  // detail closes. Deliberate opens influence the next visit.
  const [interests, setInterests] = useState(returning ?? looks);
  const [now, setNow] = useState(Date.now);
  const board = useQuery({ ...options, queryKey: ['discover', viewer, 'board'],
    queryFn: async ({ signal }) => readPulseAuctions(await loadPool('auctions', signal)) });
  const classifieds = useQuery({ ...options, queryKey: ['discover', viewer, 'classifieds'],
    queryFn: async ({ signal }) => {
      const { rows } = await loadPool('classifieds', signal);
      if (!Array.isArray(rows)) throw Error('Missing classified board');
      return rows as AskRow[];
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

  const selection = useMemo(() => {
    const auctions = readAuctions(board.data?.auctions || [], board.data?.syncedAt ?? null, now);
    const asks = readClassifieds(classifieds.data || [], interests, now);
    const all: Find[] = [...auctions, ...asks];
    return { ...arrange(auctions, asks, now, interests), all };
  }, [board.data, classifieds.data, interests, now]);

  return { ...selection, interests, reset: () => setInterests([]), now, board, classifieds,
    retry: () => { void board.refetch(); void classifieds.refetch(); } };
}

// Keep the projection bounded and listing-specific, even when the same
// vehicle appeared at auction more than once.
async function descriptions(ids: string[], classified: boolean, signal: AbortSignal) {
  const query = supabase.from('vehicle_observations')
    .select('id,vehicle_id,source_url,observed_at,content_text')
    .eq('kind','listing').eq('is_superseded',false).is('submitted_by_user_id',null)
    .order('observed_at', { ascending: false }).limit(32)
    .abortSignal(AbortSignal.any([signal, AbortSignal.timeout(5500)]));
  const { data, error } = await (classified
    ? query.in('id', ids).eq('extraction_method','html_parse')
    : query.in('vehicle_id', ids).eq('extraction_method','html_description_capture')
      .like('source_url','https://bringatrailer.com/listing/%'));
  if (error) throw error;
  return (data || []) as Description[];
}

function useQuotes(viewer: string, ids: string[], classified: boolean) {
  return useQuery({ queryKey: ['discover', viewer, 'text', classified, ids], enabled: !!ids.length,
    staleTime: interval, retry: false, queryFn: ({ signal }) => descriptions(ids, classified, signal) });
}

function observation(f: Find) {
  return f.kind === 'ask' && f.source === 'craigslist' ? f.row.observation_id : null;
}

export function useDescriptions(viewer: string, featured: Find[], open: Find | undefined, now: number) {
  const ids = featured.filter(f => f.kind === 'auction').map(f => f.id).sort();
  const asks = featured.flatMap(f => observation(f) || []).sort();
  const extra = open && (open.kind === 'auction' ? open.id : observation(open));
  const first = useQuotes(viewer, ids, false);
  const classified = useQuotes(viewer, asks, true);
  const detail = useQuotes(viewer, extra && !ids.includes(extra) && !asks.includes(extra) ? [extra] : [], open?.kind === 'ask');
  const rows = [...(first.data || []), ...(classified.data || []), ...(detail.data || [])];
  return (f: Find) => descriptionFor(f, rows, now);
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
        .not('is_duplicate','is',true).is('is_sensitive',false)
        .order('position',{ ascending: true, nullsFirst: false }).order('id').limit(32)
        .abortSignal(AbortSignal.any([signal, AbortSignal.timeout(5500)]));
      if (error) throw error;
      return (data || []).flatMap(row => (row.vehicle_id === item.id && row.source_url === item.url &&
        photoFor(row.image_url, item.source, item.id)) || []);
    },
  });
  return [...new Set([item.photo, ...(photos.data || [])])];
}
