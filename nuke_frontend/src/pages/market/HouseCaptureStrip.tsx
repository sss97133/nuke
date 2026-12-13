import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { supabase } from '../../lib/supabase';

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

/** The SQL reader supplies both shares. Never calculate a market share from the house rows. */
const unit = (r: HouseCaptureRow) =>
  r.capture_basis === 'sold' ? 'reported sales' : r.capture_basis === 'held' ? 'listed lots' : null;

export function captureText(r: HouseCaptureRow): string {
  const current = pctHeld(r.capture_12m);
  const before = pctHeld(r.capture_prior_12m);
  if (!unit(r) || (current == null && before == null)) return 'coverage unknown';
  return `${before ?? '—'} → ${current ?? '—'} of ${unit(r)}`;
}

export function windowText(n: number | null, total: number | null, ratio: number | null) {
  if (total == null || total <= 0 || n == null) return 'Unavailable';
  return `${fmt(n)} of ${fmt(total)}${ratio == null ? '' : ' · ' + pctHeld(ratio)}`;
}

function rosterDate(iso: string | null) {
  if (!iso || !Number.isFinite(Date.parse(iso))) return null;
  return new Date(iso).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' });
}

function activity(r: HouseCaptureRow, now: number) {
  return [
    r.sold_24h == null ? '24 h sales unknown' : `${fmt(r.sold_24h)} sold in 24 h`,
    r.newest_sale_at ? 'newest ' + sinceText(r.newest_sale_at, now) : 'no sale seen in 45 d',
  ].join(' · ');
}

export function captureRule(r: HouseCaptureRow): string {
  if (!unit(r)) return 'No comparable roster available. Excluded from the map color.';
  const basis = r.capture_basis === 'sold'
    ? 'Sales recorded by Nuke out of sales reported by the house.'
    : 'Lots with a Nuke vehicle record out of lots on the monthly roster.';
  const series = r.series && r.series_passing != null
    ? ` ${fmt(r.series_passing)} of ${fmt(r.series)} series ${r.series_passing === 1 ? 'qualifies' : 'qualify'} for the map color.` : '';
  const settling = r.series_settling ? ` ${fmt(r.series_settling)} still settling.` : '';
  return basis + series + settling;
}

function HouseDetail({ row: r, now }: { row: HouseCaptureRow; now: number }) {
  const asOf = rosterDate(r.as_of);
  return (
    <section className="house-proof__row">
      <h3 className="k-measure">{r.house}</h3>
      <p className="k-caption">{captureRule(r)}</p>
      {unit(r) && (
        <dl className="k-body">
          <dt>Last 365 days</dt>
          <dd>{windowText(r.captured_12m, r.expected_12m, r.capture_12m)}</dd>
          <dt>Prior 365 days</dt>
          <dd>{windowText(r.captured_prior_12m, r.expected_prior_12m, r.capture_prior_12m)}</dd>
        </dl>
      )}
      <p className="k-caption">{activity(r, now)}{asOf && ` · Roster updated ${asOf} UTC`}</p>
      {nextSaleText(r) && <p className="k-caption">Next on roster · {r.next_sale && r.next_sale + ' · '}{r.next_sale_on}</p>}
    </section>
  );
}

export function HouseCaptureStrip({ compact = false, now = Date.now(), fallback = null }: { compact?: boolean; now?: number; fallback?: React.ReactNode }) {
  const dialog = useRef<HTMLDialogElement>(null);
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
    <>
      <button type="button" className="house-capture k-caption" aria-haspopup="dialog"
        title="Compare auction house coverage" onClick={() => dialog.current?.showModal()}>
        <span className="house-capture__action">Coverage{compact && ` · ${fmt(rows.length)} ${rows.length === 1 ? 'house' : 'houses'}`} ›</span>
        {!compact && rows.map(r => (
          <span key={r.house} className="house-capture__row">
            <span className="house-capture__house">{r.house}</span>
            <span>{captureText(r)}</span>
            <span>{activity(r, now)}</span>
            {nextSaleText(r) && <span>{nextSaleText(r)}</span>}
          </span>
        ))}
      </button>
      {createPortal(
        <dialog ref={dialog} className="house-proof" aria-label="Auction house coverage">
          <header>
            <h2 className="k-measure">Auction house coverage</h2>
            <button type="button" className="k-body" onClick={() => dialog.current?.close()}>Done</button>
          </header>
          {rows.map(r => <HouseDetail key={r.house} row={r} now={now} />)}
          <p className="k-caption">Map color requires measured results and at least 80% coverage in both periods for each series.
            The 24-hour count uses public sales recorded here. Total market size is unknown.</p>
        </dialog>, document.body,
      )}
    </>
  );
}
