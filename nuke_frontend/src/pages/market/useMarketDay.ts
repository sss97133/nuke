import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

// The day's verdict comes from market_day_read(): the database decides the state, the page only draws it.
// The measure is reserves met across every auction house, each against its own usual rate. A no-reserve lot always
// sells, so it is counted and shown but not in that share. No house is named here: houses come from the reader.
export type DayState = 'up' | 'up_slight' | 'down_slight' | 'down' | 'normal' | 'early' | 'unknown';
export type LotResult = 'met' | 'unmet' | 'no_reserve' | 'open' | 'open_no_reserve';
export type DayLot = { ends: number; result: LotResult };
export type DayHouse = { source: string; label: string; lots: number };
export type PastDay = { day: string; met: number; unmet: number; state: DayState };
export type MarketDay = {
  asOf: number;
  day: string;
  weekday: string;
  houses: DayHouse[];
  met: number;
  unmet: number;
  noReserveSold: number;
  upcoming: number;
  upcomingNoReserve: number;
  awaiting: number;
  usualShare: number | null;
  state: DayState;
  lots: DayLot[];
  days: PastDay[];
};

const STATES: readonly DayState[] = ['up', 'up_slight', 'down_slight', 'down', 'normal', 'early', 'unknown'];
const RESULT: Record<string, LotResult> = { s: 'met', u: 'unmet', n: 'no_reserve', o: 'open', q: 'open_no_reserve' };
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
    const result = RESULT[String(row[1])];
    if (Number.isFinite(ends) && result) lots.push({ ends, result });
  }
  const days: PastDay[] = [];
  for (const row of Array.isArray(r.days) ? r.days : []) {
    if (Array.isArray(row) && typeof row[0] === 'string') days.push({ day: row[0], met: count(row[1]), unmet: count(row[2]), state: state(row[3]) });
  }
  const houses: DayHouse[] = [];
  for (const h of Array.isArray(r.houses) ? r.houses : []) {
    if (!h || typeof h !== 'object') continue;
    const o = h as Record<string, unknown>;
    if (typeof o.source !== 'string') continue;
    houses.push({ source: o.source, label: typeof o.label === 'string' && o.label ? o.label : o.source,
      lots: count(o.met) + count(o.unmet) + count(o.no_reserve_sold) + count(o.open) + count(o.awaiting) });
  }
  const share = typeof r.usual_share === 'number' && r.usual_share > 0 && r.usual_share < 1 ? r.usual_share : null;
  return {
    asOf: Date.parse(String(r.as_of)) || Date.now(),
    day: r.day,
    weekday: typeof r.weekday === 'string' ? r.weekday : '',
    houses,
    met: count(r.met), unmet: count(r.unmet), noReserveSold: count(r.no_reserve_sold),
    upcoming: count(r.upcoming), upcomingNoReserve: count(r.upcoming_no_reserve), awaiting: count(r.awaiting),
    usualShare: share,
    state: state(r.state), lots, days,
  };
}

/** The share of reserves met after each closed reserve lot, in close order: the line the day draws as it goes by. */
export function runningShare(lots: readonly DayLot[]): { ends: number; share: number }[] {
  let met = 0;
  let closed = 0;
  const out: { ends: number; share: number }[] = [];
  for (const lot of lots) {
    if (lot.result !== 'met' && lot.result !== 'unmet') continue;
    closed += 1;
    if (lot.result === 'met') met += 1;
    out.push({ ends: lot.ends, share: met / closed });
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
