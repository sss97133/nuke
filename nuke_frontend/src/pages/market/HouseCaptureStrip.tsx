import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';

/**
 * One row per measured auction house above the market map (market_house_capture(), 20261210071100): the share of the
 * house's sales the ledger holds in each 12-month window, how many sales landed in the last 24 hours and when the newest
 * one closed. It replaces the all-time "priced sales mapped of confirmed sales" sentence: the map's color reads the two
 * windows, so the header says how much of each house those windows hold.
 */
export interface HouseCaptureRow {
  house: string;
  capture_basis: string | null;
  series: number | null;
  series_passing: number | null;
  expected_12m: number | null;
  captured_12m: number | null;
  capture_12m: number | null;
  expected_prior_12m: number | null;
  captured_prior_12m: number | null;
  capture_prior_12m: number | null;
  sold_24h: number | null;
  newest_sale_at: string | null;
  as_of: string | null;
  /** 20261210203300: series reading not_settled (a sale closed within 30 days still landing), and the house's next sale
   *  with a vehicle lot on its roster (sale_events), so a quiet house reads as its calendar, not as a stopped feed. */
  series_settling?: number | null;
  next_sale_on?: string | null;
  next_sale?: string | null;
}

const fmt = (n: number) => n.toLocaleString('en-US');
const pctHeld = (c: number | null | undefined) => (c == null ? null : `${Math.round(c * 100)}%`);

/** "2 h ago", "3 d ago": how long since the newest close, the way the map's clock says it. */
export function sinceText(iso: string | null | undefined, now = Date.now()): string {
  const t = iso ? Date.parse(iso) : NaN;
  if (!Number.isFinite(t)) return 'none in 45 d';
  const m = Math.max(0, Math.floor((now - t) / 60_000));
  return m < 60 ? `${m} min ago` : m < 2880 ? `${Math.floor(m / 60)} h ago` : `${Math.floor(m / 1440)} d ago`;
}

/** "next Feb 5": the house's next sale day, from its own roster. */
export function nextSaleText(r: Pick<HouseCaptureRow, 'next_sale_on'>): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(r.next_sale_on ?? '');
  if (!m) return null;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  return `next ${d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })}`;
}

/** The capture words for one house: both windows when measured, or why not. */
export function captureText(r: HouseCaptureRow): string {
  const now = pctHeld(r.capture_12m);
  const before = pctHeld(r.capture_prior_12m);
  if (!r.capture_basis || (now == null && before == null)) return 'capture not measured';
  return `${before ?? '?'} → ${now ?? '?'} held`;
}

/** What the capture figure counts, for its title: the rule and the rows behind it. */
export function captureRule(r: HouseCaptureRow): string {
  if (!r.capture_basis) return `${r.house}: no dated roster to measure against, so its sales are left out of the color.${r.next_sale_on ? ` Next sale on its roster: ${r.next_sale ?? 'unnamed'}, ${r.next_sale_on}.` : ''}`;
  const basis = r.capture_basis === 'sold'
    ? 'sold lots we hold as sales / sold lots the house states, per auction'
    : 'lots we hold / lots on the house roster, per calendar month';
  const counts = [
    r.expected_prior_12m != null ? `12 months before: ${fmt(r.captured_prior_12m ?? 0)} of ${fmt(r.expected_prior_12m)}` : null,
    r.expected_12m != null ? `last 12 months: ${fmt(r.captured_12m ?? 0)} of ${fmt(r.expected_12m)}` : null,
  ].filter(Boolean).join('; ');
  const series = r.series != null ? ` ${fmt(r.series_passing ?? 0)} of ${fmt(r.series)} sale series held at 80%+ in both windows count in the color.` : '';
  const settling = r.series_settling ? ` ${fmt(r.series_settling)} sale series not settled yet (closed in the last 30 days, lots still landing).` : '';
  const next = r.next_sale_on ? ` Next sale on its roster: ${r.next_sale ?? 'unnamed'}, ${r.next_sale_on}.` : '';
  return `${r.house}: ${basis}. ${counts}.${series}${settling}${next}`;
}

export function HouseCaptureStrip({ compact = false, now = Date.now(), fallback = null }: { compact?: boolean; now?: number; fallback?: React.ReactNode }) {
  const [rows, setRows] = useState<HouseCaptureRow[] | null>(null);
  useEffect(() => {
    let live = true;
    Promise.resolve(supabase.rpc('market_house_capture'))
      .then(({ data, error }) => { if (live) setRows(error || !Array.isArray(data) ? [] : (data as HouseCaptureRow[])); }, () => { if (live) setRows([]); });
    return () => { live = false; };
  }, []);
  // Until the reader answers (or where it cannot), the caption it replaces stands.
  if (!rows?.length) return <>{fallback}</>;
  return (
    <span className="house-capture" aria-label="Capture by auction house">
      {rows.map((r) => (
        <span key={r.house} className="house-capture__row" title={captureRule(r)}>
          <span className="house-capture__house">{r.house}</span>
          <span className="house-capture__n">{captureText(r)}</span>
          {!compact && <span className="house-capture__n">{fmt(Number(r.sold_24h ?? 0))} sold 24 h</span>}
          {!compact && <span className="house-capture__n">newest {sinceText(r.newest_sale_at, now)}</span>}
          {!compact && nextSaleText(r) && <span className="house-capture__n">{nextSaleText(r)}</span>}
        </span>
      ))}
    </span>
  );
}
