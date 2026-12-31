import { useInfiniteQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

export type MarketRecord = {
  vehicleId: string; make: string | null; model: string | null; year: number | null;
  day: string; house: string; usd: number; imageUrl: string | null;
};
export type MarketBucket = {
  through: string; days: 1 | 7 | 30;
  // A point off the dense daily spine can have only the server's rounded averages.
  // Never recover dollars by multiplying one of those averages.
  expected: { n: number; usd: number } | { paceN: number; paceUsd: number };
};
export type MemberRequest = MarketBucket & {
  brand: string | null; familyKey: string | null;
  asOf: string; lastSettled: string; houses: string[]; house: string | null; exclude: boolean;
};
type Cursor = { revision: string; usd: number; vehicle_id: string };
type Page = {
  n: number; usd: number; revision: string; rows: MarketRecord[]; next: Cursor | null;
};
type PageParam = { after: Cursor | null; seen: number; subtotal: number };
const size = 12;
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const amount = (n: unknown): n is number => Number.isSafeInteger(n) && Number(n) >= 0;
const nullableText = (s: unknown): s is string | null => s === null || typeof s === 'string';
export const isDay = (s: unknown): s is string => typeof s === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(s)
  && Number.isFinite(Date.parse(s)) && new Date(s).toISOString().slice(0, 10) === s;
export const offsetDay = (day: string, offset: number) => new Date(Date.parse(day) + offset * 86400000).toISOString().slice(0, 10);

function photo(raw: unknown) {
  if (typeof raw !== 'string') return null;
  try {
    const u = new URL(raw);
    return u.protocol === 'https:' && !u.username && !u.password ? u.href : null;
  } catch { return null; }
}

export class ChangedMarket extends Error {}
function verify(ok: unknown): asserts ok {
  if (!ok) throw new ChangedMarket('The records no longer match the chart.');
}

// The point, amount, venue and every page must refer to the same selection.
// Never append a partial or changed answer to an older list.
export function readMemberPage(raw: unknown, q: MemberRequest, param: PageParam): Page {
  const x = raw as Record<string, unknown> | null;
  if (!x || x.state === 'unavailable') throw new Error('Market records unavailable');
  const scope = x.scope as { brand: unknown; family_key: unknown } | null;
  const from = offsetDay(q.through, 1 - q.days);
  verify(x.state === 'ok' && x.grain === 'vehicle_record' && (x.check === 'exact' || x.check === 'rounded') &&
    (x.check !== 'rounded' || 'paceN' in q.expected) && scope && scope.brand === q.brand && scope.family_key === q.familyKey &&
    x.through === q.through && x.from === from && x.days === q.days && x.house === q.house &&
    x.exclude === q.exclude && x.last_settled === q.lastSettled && typeof x.as_of === 'string' &&
    Date.parse(x.as_of) === Date.parse(q.asOf) && typeof x.revision === 'string' && /^[a-f0-9]{64}$/.test(x.revision) &&
    (!param.after || x.revision === param.after.revision) && amount(x.n) && amount(x.usd) && Array.isArray(x.rows));
  const { n, usd, revision } = x;
  verify(n <= 12000 && (n === 0) === (usd === 0));
  const e = q.expected;
  verify('n' in e ? n === e.n && usd === e.usd :
    Math.round(100 * n / q.days) === Math.round(100 * e.paceN) && Math.round(usd / q.days) === e.paceUsd);
  verify(x.rows.length === Math.min(size, n - param.seen));
  let prev = param.after;
  let subtotal = param.subtotal;
  const ids = new Set<string>();
  const rows = x.rows.map((v): MarketRecord => {
    verify(v && typeof v.vehicle_id === 'string' && uuid.test(v.vehicle_id) && !ids.has(v.vehicle_id) &&
      nullableText(v.brand) && nullableText(v.model) && (v.year === null || Number.isInteger(v.year)) &&
      (!q.brand || v.brand === q.brand) && (!q.familyKey || v.family_key === q.familyKey) &&
      isDay(v.sale_date) && v.sale_date >= from && v.sale_date <= q.through &&
      q.houses.includes(v.source) && (!q.house || (v.source === q.house) !== q.exclude) &&
      amount(v.usd) && v.usd > 0 && (!prev || v.usd < prev.usd || (v.usd === prev.usd && v.vehicle_id > prev.vehicle_id)));
    ids.add(v.vehicle_id);
    prev = { revision, usd: v.usd, vehicle_id: v.vehicle_id };
    subtotal += v.usd;
    return { vehicleId: v.vehicle_id, make: v.brand, model: v.model, year: v.year,
      day: v.sale_date, house: v.source, usd: v.usd, imageUrl: photo(v.image_url) };
  });
  const next = x.next as Cursor | null;
  if (param.seen + rows.length < n) {
    verify(subtotal < usd && prev && next && next.revision === revision && next.usd === prev.usd && next.vehicle_id === prev.vehicle_id);
  } else verify(subtotal === usd && next === null);
  return { n, usd, revision, rows, next: next && prev };
}

export function useMarketRecords(request: MemberRequest | null) {
  return useInfiniteQuery({
    queryKey: ['market-pace-members', request],
    enabled: request != null,
    initialPageParam: { after: null, seen: 0, subtotal: 0 } as PageParam,
    queryFn: async ({ pageParam, signal }) => {
      if (!request) throw new Error('Missing market scope');
      const q = request;
      const { data, error } = await supabase.rpc('market_pace_members', {
        p_brand: q.brand, p_family_key: q.familyKey, p_through: q.through, p_days: q.days,
        p_as_of: q.asOf, p_last_settled: q.lastSettled, p_house: q.house, p_exclude: q.exclude,
        p_cursor: pageParam.after, p_limit: size,
      }).abortSignal(signal);
      if (error) throw error;
      return readMemberPage(data, q, pageParam);
    },
    getNextPageParam: (last, _pages, param) => last.next ? {
      after: last.next, seen: param.seen + last.rows.length,
      subtotal: param.subtotal + last.rows.reduce((sum, v) => sum + v.usd, 0),
    } : undefined,
    retry: false, staleTime: 60_000, gcTime: 5 * 60_000, refetchOnWindowFocus: false,
  });
}
