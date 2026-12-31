/**
 * LiveFloor — the "live area": a parametrized, realtime floor of latest vehicles.
 *
 * The spin (Skylar's #3 ask): not a feed you scroll — a standing query you shop.
 * Set the parameters, watch new inventory land live, long-press any rig to Watch /
 * Compare / Make offer (those actions come from the global peek-menu affordance
 * seam, so they work here and everywhere). Compare is side-by-side. Offers accrue
 * as a demand signal shown right on the card.
 *
 * Real data only — every card is a live browse-RPC row wired to its real vehicle.
 */

import { useEffect, useState, type CSSProperties } from 'react';
import { Link } from 'react-router-dom';
import { useIsMobile } from '../hooks/useIsMobile';
import { optimizeImageUrl } from '../lib/imageOptimizer';
import { sourceLogoInk } from '../pages/market/sourceLogoInk';
import {
  cardPriceText,
  displayVehicleTitle,
  hasUsableImage,
  humanSourceName,
  sourceLogoUrl,
} from './liveFloorDisplay';
import { useLiveFloor, type LiveParams, type LiveRow } from './useLiveFloor';
import './LiveFloor.css';

function askCentsOf(r: LiveRow): string | undefined {
  if (r.live_bid_cents && r.live_bid_cents > 0) return String(r.live_bid_cents);
  if (r.asking_price && r.asking_price > 0) return String(Math.round(r.asking_price * 100));
  if (r.sold_price && r.sold_price > 0) return String(Math.round(r.sold_price * 100));
  return undefined;
}

const inputStyle: CSSProperties = {
  padding: '5px 7px', border: '2px solid var(--border)', borderRadius: 0,
  background: 'var(--surface)', color: 'var(--text)', font: 'inherit', fontSize: 12, minWidth: 0,
};

function ParamBar({ params, onChange }: { params: LiveParams; onChange: (p: LiveParams) => void }) {
  const [local, setLocal] = useState(params);
  const set = (patch: Partial<LiveParams>) => setLocal((p) => ({ ...p, ...patch }));
  const num = (v: string) => (v ? Number(v.replace(/[^0-9]/g, '')) || undefined : undefined);
  return (
    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center', padding: '8px 12px', borderBottom: '2px solid var(--text)' }}>
      <input style={inputStyle} placeholder="Make" value={local.make || ''} onChange={(e) => set({ make: e.target.value || undefined })} />
      <input style={inputStyle} placeholder="Model" value={local.model || ''} onChange={(e) => set({ model: e.target.value || undefined })} />
      <input style={{ ...inputStyle, width: 70 }} placeholder="Yr min" value={local.yearMin || ''} onChange={(e) => set({ yearMin: num(e.target.value) })} />
      <input style={{ ...inputStyle, width: 70 }} placeholder="Yr max" value={local.yearMax || ''} onChange={(e) => set({ yearMax: num(e.target.value) })} />
      <input style={{ ...inputStyle, width: 90 }} placeholder="$ min" value={local.priceMin || ''} onChange={(e) => set({ priceMin: num(e.target.value) })} />
      <input style={{ ...inputStyle, width: 90 }} placeholder="$ max" value={local.priceMax || ''} onChange={(e) => set({ priceMax: num(e.target.value) })} />
      <button
        data-press
        onClick={() => onChange(local)}
        style={{ padding: '6px 14px', border: '2px solid var(--text)', borderRadius: 0, background: 'var(--text)', color: 'var(--surface)', fontSize: 10, letterSpacing: '0.08em', textTransform: 'uppercase', cursor: 'pointer' }}
      >
        Shop
      </button>
    </div>
  );
}

function SourceMark({ source }: { source: string | null | undefined }) {
  const name = humanSourceName(source);
  if (!name) return null;
  const logo = sourceLogoUrl(source);
  const ink = sourceLogoInk(logo);
  return (
    <span className="live-floor__source">
      {logo ? (
        <img
          className={`live-floor__source-logo${ink ? ` live-floor__source-logo--${ink}` : ''}`}
          src={logo}
          alt=""
          height={14}
        />
      ) : null}
      <span className="live-floor__source-name">{name}</span>
    </span>
  );
}

function CompareTray({ rows, onClear, onRemove }: { rows: LiveRow[]; onClear: () => void; onRemove: (id: string) => void }) {
  if (!rows.length) return null;
  return (
    <div style={{ position: 'fixed', left: 0, right: 0, bottom: 0, zIndex: 8000, background: 'var(--surface)', borderTop: '2px solid var(--text)', padding: 10 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
        <span style={{ fontSize: 10, letterSpacing: '0.08em', textTransform: 'uppercase' }}>Compare · {rows.length}</span>
        <button data-press onClick={onClear} style={{ background: 'none', border: '2px solid var(--text)', borderRadius: 0, padding: '3px 8px', fontSize: 10, textTransform: 'uppercase', cursor: 'pointer' }}>Clear</button>
      </div>
      <div style={{ display: 'grid', gridTemplateColumns: `repeat(${rows.length}, 1fr)`, gap: 8 }}>
        {rows.map((r) => (
          <div key={r.id} style={{ border: '2px solid var(--border)', padding: 8, fontSize: 11 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <strong>{displayVehicleTitle(r)}</strong>
              <button onClick={() => onRemove(r.id)} style={{ background: 'none', border: 'none', cursor: 'pointer' }}>×</button>
            </div>
            <div>Price {cardPriceText(r)}</div>
            <div>Body {r.body_style || '—'}</div>
            <div>Source {humanSourceName(r.source) || '—'}</div>
            <div>Offers {r.offer_count || 0}</div>
          </div>
        ))}
      </div>
    </div>
  );
}

/** "2d 4h" / "3h 12m" / "48m" until the auction ends; null if passed/absent. */
function endsIn(iso: string | null | undefined, nowMs: number): string | null {
  if (!iso) return null;
  const ms = new Date(iso).getTime() - nowMs;
  if (!Number.isFinite(ms) || ms <= 0) return null;
  const m = Math.floor(ms / 60000);
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h}h ${m % 60}m`;
  return `${Math.floor(h / 24)}d ${h % 24}h`;
}

export default function LiveFloor() {
  const { params, setParams, rows, loading, error, newCount, refresh } = useLiveFloor();
  const isMobile = useIsMobile();
  const [compare, setCompare] = useState<LiveRow[]>([]);
  const [failedThumbs, setFailedThumbs] = useState<Set<string>>(() => new Set());
  // Countdown tick — re-render every 30s so "ends in" stays honest without refetching.
  const [nowMs, setNowMs] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => setNowMs(Date.now()), 30_000);
    return () => clearInterval(t);
  }, []);

  // Bridge: the peek-menu "Compare" affordance dispatches nuke:compare.
  useEffect(() => {
    const onCompare = (e: Event) => {
      const id = (e as CustomEvent).detail?.id as string;
      const row = rows.find((r) => r.id === id);
      if (!row) return;
      setCompare((c) => (c.find((x) => x.id === id) ? c : [...c, row].slice(-3)));
    };
    window.addEventListener('nuke:compare', onCompare as EventListener);
    return () => window.removeEventListener('nuke:compare', onCompare as EventListener);
  }, [rows]);

  const visible = rows.filter((r) => hasUsableImage(r.primary_image_url) && !failedThumbs.has(r.id));

  return (
    <div style={{ paddingBottom: compare.length ? 180 : 0 }}>
      <div style={{ padding: '10px 12px 0' }}>
        <h1 style={{ fontSize: 14, letterSpacing: '0.06em', textTransform: 'uppercase', margin: 0 }}>Live Floor</h1>
        <div style={{ fontSize: 11, opacity: 0.6, marginTop: 2 }}>
          Set your parameters. Shop off-market inventory.
          {isMobile ? ' Long-press a rig to watch, compare, or make an offer.' : ''}
        </div>
        <Link to="/auctions" className="live-floor__auctions">Live auctions by closing time</Link>
      </div>

      <ParamBar params={params} onChange={setParams} />

      {newCount > 0 && (
        <button
          data-press
          onClick={refresh}
          style={{ margin: '8px 12px', padding: '6px 12px', border: '2px solid var(--text)', borderRadius: 0, background: 'var(--surface)', color: 'var(--text)', fontSize: 11, cursor: 'pointer' }}
        >
          ● {newCount} listing{newCount === 1 ? '' : 's'} added across all scopes — refresh
        </button>
      )}

      {loading ? (
        <div style={{ padding: 24, fontSize: 12, opacity: 0.6 }}>Loading floor…</div>
      ) : error ? (
        <div role="alert" style={{ padding: 24, fontSize: 12 }}>{error} <button type="button" onClick={refresh}>Read again</button></div>
      ) : visible.length === 0 ? (
        <div style={{ padding: 24, fontSize: 12, opacity: 0.6 }}>No inventory matches those parameters.</div>
      ) : (
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(220px, 1fr))', gap: 10, padding: 12 }}>
          {visible.map((r) => {
            const ymm = displayVehicleTitle(r);
            const href = `/vehicle/${r.id}`;
            const thumb = optimizeImageUrl(r.primary_image_url, 'small') || r.primary_image_url!;
            const price = cardPriceText(r);
            const remaining = endsIn(r.live_end_time, nowMs);
            return (
              <Link
                key={r.id}
                to={href}
                data-press
                data-entity-type="vehicle"
                data-entity-id={r.id}
                data-href={href}
                data-ymm={ymm}
                data-ask={askCentsOf(r)}
                style={{ display: 'block', border: '2px solid var(--border)', textDecoration: 'none', color: 'inherit', background: 'var(--surface)' }}
              >
                <div className="live-floor__photo">
                  <img
                    src={thumb}
                    alt={ymm}
                    loading="lazy"
                    referrerPolicy="no-referrer"
                    onError={() => setFailedThumbs((prev) => {
                      if (prev.has(r.id)) return prev;
                      const next = new Set(prev);
                      next.add(r.id);
                      return next;
                    })}
                  />
                </div>
                <div style={{ padding: '6px 8px' }}>
                  <div style={{ fontSize: 12, fontWeight: 700, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{ymm}</div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, fontSize: 11, marginTop: 2 }}>
                    <span style={price !== 'no price yet' ? { fontWeight: 700 } : { opacity: 0.7 }}>{price}</span>
                    <SourceMark source={r.source} />
                  </div>
                  {(r.offer_count || remaining) ? (
                    <div style={{ display: 'flex', justifyContent: 'space-between', gap: 8, fontSize: 9, letterSpacing: '0.08em', textTransform: 'uppercase', marginTop: 2, opacity: 0.7 }}>
                      {r.offer_count ? <span>{r.offer_count} offer{r.offer_count === 1 ? '' : 's'}</span> : <span />}
                      {remaining ? <span>● Live · ends in {remaining}</span> : null}
                    </div>
                  ) : null}
                </div>
              </Link>
            );
          })}
        </div>
      )}

      <CompareTray rows={compare} onClear={() => setCompare([])} onRemove={(id) => setCompare((c) => c.filter((x) => x.id !== id))} />
    </div>
  );
}
