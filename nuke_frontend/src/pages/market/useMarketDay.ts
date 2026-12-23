import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

// The day's verdict comes from market_day_read(): the database decides the state, the page only draws it.
export type DayState = 'up' | 'up_slight' | 'down_slight' | 'down' | 'normal' | 'early' | 'unknown';
export type DayLot = { ends: number; result: 'sold' | 'unsold' | 'open' };
export type PastDay = { day: string; sold: number; unsold: number; state: DayState };
export type MarketDay = {
  asOf: number;
  day: string;
  houses: string[];
  sold: number;
  unsold: number;
  upcoming: number;
  awaiting: number;
  usualShare: number | null;
  usualDays: number;
  state: DayState;
  lots: DayLot[];
  days: PastDay[];
};

const STATES: readonly DayState[] = ['up', 'up_slight', 'down_slight', 'down', 'normal', 'early', 'unknown'];
const RESULT = { s: 'sold', u: 'unsold', o: 'open' } as const;
const count = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0);
const state = (v: unknown): DayState => (STATES.includes(v as DayState) ? (v as DayState) : 'unknown');

export function decodeMarketDay(raw: unknown): MarketDay | null {
  if (!raw || typeof raw !== 'object') return null;
  const r = raw as Record<string, unknown>;
  if (typeof r.day !== 'string') return null;
  const lots: DayLot[] = [];
  for (const row of Array.isArray(r.lots) ? r.lots : []) {
    if (!Array.isArray(row)) continue;
    const ends = Date.parse(String(row[0]));
    const result = RESULT[row[1] as keyof typeof RESULT];
    if (Number.isFinite(ends) && result) lots.push({ ends, result });
  }
  const days: PastDay[] = [];
  for (const row of Array.isArray(r.days) ? r.days : []) {
    if (Array.isArray(row) && typeof row[0] === 'string') days.push({ day: row[0], sold: count(row[1]), unsold: count(row[2]), state: state(row[3]) });
  }
  const share = typeof r.usual_share === 'number' && r.usual_share > 0 && r.usual_share < 1 ? r.usual_share : null;
  return {
    asOf: Date.parse(String(r.as_of)) || Date.now(),
    day: r.day,
    houses: Array.isArray(r.houses) ? r.houses.filter((h): h is string => typeof h === 'string') : [],
    sold: count(r.sold), unsold: count(r.unsold), upcoming: count(r.upcoming), awaiting: count(r.awaiting),
    usualShare: share, usualDays: count(r.usual_days),
    state: state(r.state), lots, days,
  };
}

/** The sold share after each closed lot, in close order: the line the day draws as it goes by. */
export function runningShare(lots: readonly DayLot[]): { ends: number; share: number }[] {
  let sold = 0;
  let closed = 0;
  const out: { ends: number; share: number }[] = [];
  for (const lot of lots) {
    if (lot.result === 'open') continue;
    closed += 1;
    if (lot.result === 'sold') sold += 1;
    out.push({ ends: lot.ends, share: sold / closed });
  }
  return out;
}

export function useMarketDay(enabled = true) {
  return useQuery({
    queryKey: ['market-day'],
    queryFn: async ({ signal }) => {
      const { data, error } = await supabase.rpc('market_day_read', {}).abortSignal(signal);
      if (error) throw error;
      return decodeMarketDay(data);
    },
    enabled,
    staleTime: 30_000,
    refetchInterval: enabled ? 60_000 : false,
    retry: false,
  });
}
