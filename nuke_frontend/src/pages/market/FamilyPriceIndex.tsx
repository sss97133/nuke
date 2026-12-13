import { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';

// The recorded family price model (family_price_index_read) is a hedonic time-dummy index fitted
// nightly per family (scripts/market/family-price-index.py), so the family's price move is read with its mix of
// variants, gearboxes, miles, model years and venues held fixed. Owner, 2026-10-16, on the rolling median: "median
// doesnt matter... a graph that actually says nothing". The headline is the like-for-like 12-month change with its
// interval and sales count, or "too few to tell"; the plain median stays only as a thin gray line.

export type IndexPoint = { t: number; usd: number; lo: number; hi: number; n: number; median: number | null };
export type Segment = { key: string; label: string; change: number | null; lo: number | null; hi: number | null;
  nPrior: number; nLast: number; verdict: string };
export type FamilyIndex = {
  verdict: 'up' | 'down' | 'flat' | 'too few to tell';
  change: number | null; lo: number | null; hi: number | null; nPrior: number; nLast: number;
  periodKind: 'month' | 'quarter' | null; series: IndexPoint[]; segments: Segment[];
  rawChange: number | null; pairs: number | null; repeatChange: number | null; fittedAt: string | null;
  /** The fit is over 72 hours old (the reader's own flag): shown with its date, never as current. */
  stale: boolean;
};

const num = (x: unknown) => (typeof x === 'number' && Number.isFinite(x) ? x
  : typeof x === 'string' && x.trim() !== '' && Number.isFinite(Number(x)) ? Number(x) : null);
const VERDICTS = new Set(['up', 'down', 'flat', 'too few to tell']);

/** The reader's value as a typed family index; anything else is null. Field names follow family_price_index_read
 *  (20261018 price-index migration): a fitted family carries `change`; one never fitted (below the floor) carries only
 *  its live `counts`, and reads as "too few to tell" with them. */
export function parseFamilyIndex(value: unknown): FamilyIndex | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const v = value as Record<string, unknown>;
  const counts = (v.counts && typeof v.counts === 'object' ? v.counts : {}) as Record<string, unknown>;
  const fitted = v.change && typeof v.change === 'object';
  // A family above the sales floor that the nightly fit has not reached yet (it fits the biggest families first) is
  // not "too few to tell": it has a fit coming. It reads as no index, and the family chart keeps drawing as before.
  if (!fitted) {
    const floor = (v.floor && typeof v.floor === 'object' ? v.floor : {}) as Record<string, unknown>;
    const yr = num(floor.sales_each_year), tot = num(floor.sales_total);
    if (yr != null && tot != null && (num(counts.n_last12) ?? 0) >= yr && (num(counts.n_prior12) ?? 0) >= yr && (num(counts.n_total) ?? 0) >= tot) return null;
  }
  const c = (fitted ? v.change : {
    verdict: 'counts' in v ? 'too few to tell' : undefined, n_last12: counts.n_last12, n_prior12: counts.n_prior12,
  }) as Record<string, unknown>;
  const verdict = String(c.verdict ?? '');
  if (!VERDICTS.has(verdict)) return null;
  const rawSeries = Array.isArray(v.series) ? v.series : [];
  const series = rawSeries.map((p) => {
    const r = (p ?? {}) as Record<string, unknown>;
    const t = Date.parse(String(r.period_start ?? ''));
    const usd = num(r.index_usd), lo = num(r.lo_usd), hi = num(r.hi_usd);
    return Number.isFinite(t) && usd && lo && hi ? { t, usd, lo, hi, n: num(r.n) ?? 0, median: num(r.raw_median_usd) } : null;
  }).filter((p): p is IndexPoint => p !== null).sort((a, b) => a.t - b.t);
  const segs = Array.isArray(c.chips) ? c.chips : Array.isArray(c.segments) ? c.segments : [];
  const segments = segs.map((s) => {
    const r = (s ?? {}) as Record<string, unknown>;
    const label = String(r.label ?? r.key ?? '');
    return label ? { key: String(r.key ?? label), label, change: num(r.change ?? r.change_12m), lo: num(r.lo), hi: num(r.hi),
      nPrior: num(r.n_prior12) ?? 0, nLast: num(r.n_last12) ?? 0, verdict: String(r.verdict ?? 'too few to tell') } : null;
  }).filter((s): s is Segment => s !== null);
  return {
    verdict: verdict as FamilyIndex['verdict'], change: num(c.change_12m), lo: num(c.lo), hi: num(c.hi),
    nPrior: num(c.n_prior12) ?? 0, nLast: num(c.n_last12) ?? 0,
    periodKind: (v.period_kind === 'month' || v.period_kind === 'quarter') ? v.period_kind : series.length ? 'quarter' : null,
    series: fitted ? series : [], segments, rawChange: num(c.raw_change), pairs: num(c.pairs), repeatChange: num(c.rs_change),
    fittedAt: typeof v.fitted_at === 'string' ? v.fitted_at : typeof c.fitted_at === 'string' ? c.fitted_at : null,
    stale: v.stale === true,
  };
}

// Counts outside change are live and untrimmed. Only a counts-only response
// can use those numbers, and it has a read clock rather than a fit clock.
function chartIndex(value: unknown, brand: string, key: string) {
  if (!value || typeof value !== 'object') return null;
  const v = value as Record<string, unknown>;
  if (v.brand !== brand || v.family_key !== key) return null;
  const fitted = v.change !== null;
  const sample = (fitted ? v.change : v.counts) as Record<string, unknown> | null;
  const floor = v.floor as Record<string, unknown> | null;
  const each = num(floor?.sales_each_year), total = num(floor?.sales_total);
  const validCount = (n: unknown) => typeof n === 'number' && Number.isSafeInteger(n) && n >= 0;
  if (!each || !total || !validCount(sample?.n_prior12) || !validCount(sample?.n_last12)) return null;
  if (!fitted && !validCount(sample?.n_total)) return null;
  // Keep the eligible-but-unfitted state visible here. The garage reader
  // intentionally omits an index in that case.
  const ix = parseFamilyIndex(fitted ? v : { counts: v.counts });
  if (!ix) return null;
  const clock = fitted ? v.fitted_at : v.as_of;
  const date = typeof clock === 'string' && Number.isFinite(Date.parse(clock))
    ? new Date(clock).toLocaleDateString('en-US', { dateStyle: 'medium', timeZone: 'UTC' }) : null;
  const thin = ix.nPrior < each || ix.nLast < each || (!fitted && Number(sample?.n_total) < total);
  const hold = fitted && ix.stale ? 'Update overdue'
    : thin ? 'Too few sales' : !fitted ? 'No fitted estimate yet'
    : !date || v.stale !== false ? 'Fit freshness unknown' : null;
  const flatWithin = num(floor?.flat_within);
  const chipMin = num(floor?.chip_sales_each_year);
  return { ...ix, fitted, date, hold, flatWithin, chipMin,
    series: hold ? [] : ix.series, segments: hold ? [] : ix.segments };
}

type ChartIndex = NonNullable<ReturnType<typeof chartIndex>>;

export function useFamilyIndex(brand: string | null, familyKey: string | null) {
  const [data, setData] = useState<{ brand: string; familyKey: string; ix: ChartIndex | null } | null>(null);
  useEffect(() => {
    setData(null);
    if (!brand || !familyKey) return undefined;
    let live = true;
    Promise.resolve().then(() => supabase.rpc('family_price_index_read', { p_brand: brand, p_family_key: familyKey }))
      .then(({ data: value, error }) => {
        if (live && !error) setData({ brand, familyKey, ix: chartIndex(value, brand, familyKey) });
      })
      .catch(() => {});
    return () => { live = false; };
  }, [brand, familyKey]);
  return data && data.brand === brand && data.familyKey === familyKey ? data.ix : null;
}

const pct = (v: number) => `${v > 0 ? '▲' : v < 0 ? '▼' : ''}${Math.abs(Math.round(v * 100))}%`;
const pts = (lo: number, hi: number) => Math.round(((hi - lo) / 2) * 100);

/** The big answer in plain words: the move, "flat within ±N", or "too few sales to tell". */
export function answerOf(ix: Pick<FamilyIndex, 'verdict' | 'change' | 'lo' | 'hi'>): string {
  if (ix.verdict === 'too few to tell' || ix.change == null) return 'Too few sales to tell';
  if (ix.verdict === 'flat') {
    const w = ix.lo != null && ix.hi != null ? Math.max(Math.abs(ix.lo), Math.abs(ix.hi)) : Math.abs(ix.change);
    return `Flat: within ±${Math.max(1, Math.round(w * 100))}% in 12 months`;
  }
  return `${pct(ix.change)} in 12 months`;
}
/** Its evidence, small: the interval, the sales behind it, and what the plain median said. */
export function evidenceOf(ix: FamilyIndex): string {
  const parts: string[] = [];
  if (ix.lo != null && ix.hi != null && ix.verdict !== 'too few to tell') parts.push(`±${pts(ix.lo, ix.hi)} points (95%)`);
  parts.push(`${(ix.nPrior + ix.nLast).toLocaleString('en-US')} sales in the two years`);
  if (ix.verdict === 'too few to tell' && ix.change == null) parts.push('needs 30 a year');
  if (ix.rawChange != null) parts.push(`plain median said ${pct(ix.rawChange)}`);
  if (ix.stale && ix.fittedAt) parts.push(`measured ${new Date(ix.fittedAt).toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })}`);
  return parts.join(' · ');
}

const signed = new Intl.NumberFormat('en-US', {
  style: 'percent', signDisplay: 'exceptZero', minimumFractionDigits: 1, maximumFractionDigits: 1,
});

// Report the reader's verdict only when its bounds support it. An unresolved
// estimate still has a useful interval, even though it has no direction.
function estimate({ change, lo, hi, verdict }: Pick<Segment, 'change' | 'lo' | 'hi' | 'verdict'>, flatWithin: number | null) {
  if (change == null || lo == null || hi == null || lo > change || hi < change) return null;
  const spansZero = lo <= 0 && hi >= 0;
  const direction = (verdict === 'up' && lo > 0) || (verdict === 'down' && hi < 0);
  const flat = verdict === 'flat' && spansZero && flatWithin != null && hi - lo <= 2 * flatWithin + Number.EPSILON;
  if (!direction && !flat && !(verdict === 'too few to tell' && spansZero)) return null;
  return {
    label: direction ? signed.format(change) : flat ? 'Roughly flat' : 'Direction unclear',
    interval: `95% interval ${signed.format(lo)} to ${signed.format(hi)}`,
  };
}

export function LikeForLike({ ix, narrow }: { ix: ChartIndex; narrow: boolean }) {
  const result = ix.hold ? null : estimate(ix, ix.flatWithin);
  const tone = result ? ix.verdict.replace(/ /g, '-') : 'too-few-to-tell';
  const chips = ix.segments.map(s => ({
    ...s, result: ix.chipMin && s.nPrior >= ix.chipMin && s.nLast >= ix.chipMin ? estimate(s, ix.flatWithin) : null,
  }));
  const readable = chips.filter(s => s.result && s.verdict !== 'too few to tell').length;
  return (
    <div className="family-index">
      <span className="family-index__kicker">Adjusted family prices · 12 months</span>
      <span className={`family-index__answer family-index__answer--${tone}`}>{ix.hold ?? result?.label ?? 'No reliable price range'}</span>
      {result && <span className="family-index__evidence">{result.interval}</span>}
      <span className="family-index__evidence">
        {ix.fitted ? 'Model sample' : 'Recorded prices ($500+)'} · {ix.nPrior.toLocaleString('en-US')} sales in the prior 365 days
        {' → '}{ix.nLast.toLocaleString('en-US')} in the latest 365
      </span>
      <span className="family-index__evidence">
        All model years and tracked venues{ix.date && ` · ${ix.fitted ? 'Fitted' : 'Checked'} ${ix.date} UTC`}
      </span>
      <span className="family-index__evidence">
        Coverage can change. Individual cars can differ.
      </span>
      {readable >= 2 && !narrow && (
        <div className="family-index__chips" aria-label="By variant or generation">
          {chips.map(s => (
            <span key={s.key} className={`family-index__chip${!s.result || s.verdict === 'too few to tell' ? ' family-index__chip--few' : ''}`}
              title={`${s.label} · prior ${s.nPrior} → latest ${s.nLast} sales${s.result ? ' · ' + s.result.interval : ''}`}>
              {s.label} <b>{s.result?.label ?? 'unclear'}</b>
            </span>
          ))}
        </div>
      )}
    </div>
  );
}
