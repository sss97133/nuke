/**
 * ModelPopup — When you click a model badge.
 *
 * Single RPC call via popup_model_intel() — one round trip.
 * Shows actual vehicles, price scatter, sources. No garbage aggregates.
 */

import React, { useEffect, useMemo, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { Text } from '../../kit/Text';
import { Button } from '../common/Button';
import { VEHICLE_POPUP_COLUMNS } from './vehiclePopupColumns';
import { usePopup } from './usePopup';
import { VehiclePopup } from './VehiclePopup';
import type { FeedVehicle } from '../../feed/types/feed';

interface Props {
  make: string;
  model: string;
  searchQuery?: string;
}

interface PricePoint {
  y: number;
  p: number;
  /** Records at exactly this year and price. Older responses sampled up to 100. */
  n?: number;
}

interface ModelIntel {
  total: number;
  for_sale: number;
  recent_sales: SaleVehicle[];
  live_now: SaleVehicle[];
  price_scatter: PricePoint[];
  year_range: { min: number; max: number } | null;
  sources: { label: string; cnt: number }[];
}

interface SaleVehicle {
  id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  sale_price: number | null;
  primary_image_url: string | null;
  sale_date: string | null;
  mileage: number | null;
  nuke_estimate: number | null;
}

function formatPrice(n: number | null): string {
  if (n == null || n <= 0) return '--';
  if (n >= 1_000_000) return `$${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `$${Math.round(n / 1_000)}K`;
  return `$${n.toLocaleString()}`;
}

const MONO = "'Courier New', Courier, monospace";
const SANS = 'Arial, Helvetica, sans-serif';

export function ModelPopup(props: Props) {
  // A local search keeps the current read. A new group gets its own request and result.
  return <ModelDetails key={JSON.stringify([props.make, props.model])} {...props} />;
}

function ModelDetails({ make, model, searchQuery }: Props) {
  const { openPopup } = usePopup();
  const [data, setData] = useState<ModelIntel | null>(null);
  const [phase, setPhase] = useState<'loading' | 'timeout' | 'unavailable'>('loading');
  const [attempt, setAttempt] = useState(0);
  const continuationEpoch = useRef(0);
  const feedUrl = `/?tab=feed&make=${encodeURIComponent(make)}&model=${encodeURIComponent(model)}`;

  useEffect(() => {
    let cancelled = false;

    async function load() {
      try {
        const { data: result, error } = await supabase.rpc('popup_model_intel', {
          p_make: make,
          p_model: model,
        });
        if (cancelled) return;
        if (error || !result) {
          setPhase(error?.code === '57014' ? 'timeout' : 'unavailable');
        } else {
          setData(result as ModelIntel);
        }
      } catch {
        if (!cancelled) setPhase('unavailable');
      }
    }

    load();
    return () => { cancelled = true; continuationEpoch.current += 1; };
  }, [make, model, attempt]);

  if (!data) {
    const message = phase === 'loading' ? 'Loading model details…'
      : phase === 'timeout' ? 'Model details timed out.' : 'Model details unavailable.';
    return (
      <div style={{ padding: 16, display: 'grid', gap: 12, color: 'var(--text)' }}>
        <div role="status"><Text role="body">{message}</Text></div>
        {phase !== 'unavailable' && (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
            <Button as="a" variant="primary" href={feedUrl} target="_blank" rel="noopener noreferrer">
              View matching vehicles
            </Button>
            {phase === 'timeout' && (
              <Button type="button" onClick={() => {
                setPhase('loading');
                setAttempt(n => n + 1);
              }}>
                Try again
              </Button>
            )}
          </div>
        )}
      </div>
    );
  }

  const sq = (searchQuery || '').toLowerCase().trim();
  const filteredSales = sq
    ? data.recent_sales.filter(s =>
        String(s.year || '').includes(sq) ||
        formatPrice(s.sale_price).toLowerCase().includes(sq))
    : data.recent_sales;
  const filteredLive = sq
    ? data.live_now.filter(s =>
        String(s.year || '').includes(sq))
    : data.live_now;

  const handleVehicleClick = (sale: SaleVehicle) => {
    const epoch = continuationEpoch.current;
    supabase.from('vehicles').select(VEHICLE_POPUP_COLUMNS).eq('id', sale.id).single().then(({ data: fullVehicle }) => {
      if (fullVehicle && continuationEpoch.current === epoch) {
        openPopup(
          <VehiclePopup vehicle={fullVehicle as unknown as FeedVehicle} />,
          [sale.year, sale.make, sale.model].filter(Boolean).join(' '),
          480,
        );
      }
    });
  };

  const points = data.price_scatter;
  const grouped = points.length > 0 && points.every(pt => pt.n != null && Number.isSafeInteger(pt.n) && pt.n > 0);
  const records = grouped ? points.reduce((count, pt) => count + (pt.n ?? 0), 0) : 0;
  const counted = grouped && Number.isSafeInteger(records) && records <= data.total;
  const caption = counted
    ? `Recorded sale prices · ${records.toLocaleString()} of ${data.total.toLocaleString()} vehicles`
    : `Sale price sample · ${points.length.toLocaleString()} points`;

  const handleOpenTab = () => {
    window.open(feedUrl, '_blank');
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      {/* Header stats */}
      <div style={{ padding: '10px 12px', borderBottom: '1px solid #ccc', display: 'flex', flexWrap: 'wrap', gap: '8px 16px', alignItems: 'center' }}>
        <StatCell label="Same make &amp; model on file" value={data.total.toLocaleString()} />
        {data.for_sale > 0 && <StatCell label="FOR SALE NOW" value={data.for_sale.toLocaleString()} highlight />}
        {data.year_range?.min != null && data.year_range?.max != null && (
          <StatCell label="YEARS" value={`${data.year_range.min}–${data.year_range.max}`} />
        )}
      </div>

      {/* Use the reader's record counts only when every point carries one. */}
      {(counted ? records : points.length) >= 5 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid #ccc' }}>
          <SectionLabel>{caption}</SectionLabel>
          <PriceScatter points={points} caption={caption} counted={counted} />
        </div>
      )}

      {/* Live now */}
      {filteredLive.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid #ccc' }}>
          <SectionLabel>FOR SALE NOW</SectionLabel>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 1fr)', gap: 6, marginTop: 6 }}>
            {filteredLive.map((s) => (
              <VehicleMiniCard key={s.id} sale={s} onClick={() => handleVehicleClick(s)} showEstimate />
            ))}
          </div>
        </div>
      )}

      {/* Recent sales */}
      {filteredSales.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid #ccc' }}>
          <SectionLabel>RECENT SALES</SectionLabel>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 1fr)', gap: 6, marginTop: 6 }}>
            {filteredSales.map((s) => (
              <VehicleMiniCard key={s.id} sale={s} onClick={() => handleVehicleClick(s)} />
            ))}
          </div>
        </div>
      )}

      {/* Sources */}
      {data.sources.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid #ccc' }}>
          <SectionLabel>SOURCES</SectionLabel>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 4, marginTop: 4 }}>
            {data.sources.map((s) => (
              <span
                key={s.label}
                style={{
                  display: 'inline-flex', alignItems: 'center', gap: 3,
                  fontFamily: SANS, fontSize: 8, fontWeight: 700,
                  textTransform: 'uppercase', letterSpacing: '0.10em',
                  padding: '2px 6px', border: '1px solid #ccc', color: '#333',
                }}
              >
                {s.label}
                <span style={{ fontFamily: MONO, fontSize: 7, fontWeight: 400, color: '#999' }}>{s.cnt}</span>
              </span>
            ))}
          </div>
        </div>
      )}

      {/* TAB */}
      <div style={{ padding: '10px 12px', textAlign: 'right' }}>
        <button
          onClick={handleOpenTab}
          style={{
            fontFamily: SANS, fontSize: 9, fontWeight: 800,
            textTransform: 'uppercase', letterSpacing: '0.3px',
            padding: '4px 12px', border: '2px solid #2a2a2a',
            background: '#2a2a2a', color: '#fff',
            cursor: 'pointer', transition: 'opacity 150ms ease',
          }}
          onMouseEnter={(e) => { e.currentTarget.style.opacity = '0.8'; }}
          onMouseLeave={(e) => { e.currentTarget.style.opacity = '1'; }}
        >
          TAB
        </button>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Sub-components
// ---------------------------------------------------------------------------

function StatCell({ label, value, highlight }: { label: string; value: string; highlight?: boolean }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 1 }}>
      <span style={{ fontFamily: SANS, fontSize: 10, fontWeight: 800, textTransform: 'uppercase', letterSpacing: '0.4px', color: 'var(--text-secondary)', lineHeight: 1.3 }}>
        {label}
      </span>
      <span style={{ fontFamily: MONO, fontSize: 11, fontWeight: 700, color: highlight ? '#0078d4' : '#1a1a1a', lineHeight: 1.2 }}>
        {value}
      </span>
    </div>
  );
}

function SectionLabel({ children }: { children: React.ReactNode }) {
  return (
    <span style={{ fontFamily: SANS, fontSize: 10, fontWeight: 800, textTransform: 'uppercase', letterSpacing: '0.4px', color: 'var(--text-secondary)', lineHeight: 1.3 }}>
      {children}
    </span>
  );
}

function VehicleMiniCard({ sale, onClick, showEstimate }: {
  sale: SaleVehicle;
  onClick: () => void;
  showEstimate?: boolean;
}) {
  return (
    <div
      onClick={onClick}
      style={{
        cursor: 'pointer', border: '1px solid #ccc',
        background: '#fff', overflow: 'hidden',
        transition: 'border-color 150ms ease',
      }}
      onMouseEnter={(e) => { e.currentTarget.style.borderColor = '#2a2a2a'; }}
      onMouseLeave={(e) => { e.currentTarget.style.borderColor = '#ccc'; }}
    >
      <div style={{ width: '100%', paddingTop: '60%', position: 'relative', background: '#e0e0e0' }}>
        {sale.primary_image_url && (
          <img
            src={sale.primary_image_url}
            alt={[sale.year, sale.model].filter(Boolean).join(' ')}
            loading="lazy"
            style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', objectFit: 'cover' }}
          />
        )}
      </div>
      <div style={{ padding: '3px 5px' }}>
        <div style={{ fontFamily: SANS, fontSize: 8, fontWeight: 700, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', color: '#1a1a1a' }}>
          {[sale.year, sale.model].filter(Boolean).join(' ')}
        </div>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <span style={{ fontFamily: MONO, fontSize: 9, fontWeight: 700, color: '#16825d' }}>
            {formatPrice(sale.sale_price)}
          </span>
          {sale.sale_date && (
            <span style={{ fontFamily: MONO, fontSize: 7, color: '#999' }}>
              {new Date(sale.sale_date).toLocaleDateString('en-US', { month: 'short', year: '2-digit' })}
            </span>
          )}
        </div>
        {sale.mileage != null && sale.mileage > 0 && (
          <div style={{ fontFamily: MONO, fontSize: 7, color: '#999' }}>
            {Math.floor(sale.mileage).toLocaleString()} mi
          </div>
        )}
        {showEstimate && sale.nuke_estimate != null && sale.nuke_estimate > 0 && (
          <div style={{ fontFamily: MONO, fontSize: 7, color: '#666' }}>
            est. {formatPrice(sale.nuke_estimate)}
          </div>
        )}
      </div>
    </div>
  );
}

/**
 * PriceScatter — Canvas-rendered year vs price dot plot.
 * Shows the "shape" of a model's market — where the heat is.
 */
function PriceScatter({ points, caption, counted }: { points: PricePoint[]; caption: string; counted: boolean }) {
  const canvasRef = React.useRef<HTMLCanvasElement>(null);

  const { minY, maxY, minP, maxP } = useMemo(() => {
    return points.reduce((bounds, point) => {
      bounds.minY = Math.min(bounds.minY, point.y);
      bounds.maxY = Math.max(bounds.maxY, point.y);
      bounds.maxP = Math.max(bounds.maxP, point.p);
      return bounds;
    }, { minY: Infinity, maxY: -Infinity, minP: 0, maxP: 0 });
  }, [points]);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    canvas.width = w * dpr;
    canvas.height = h * dpr;
    ctx.scale(dpr, dpr);

    // Clear
    ctx.fillStyle = '#f8f8f8';
    ctx.fillRect(0, 0, w, h);

    const pad = { l: 36, r: 8, t: 6, b: 16 };
    const pw = w - pad.l - pad.r;
    const ph = h - pad.t - pad.b;
    const yearX = (year: number) => pad.l + (minY === maxY ? 0.5 : (year - minY) / (maxY - minY)) * pw;
    const priceSpan = maxP - minP || 1;

    // Y-axis labels
    ctx.fillStyle = '#999';
    ctx.font = '7px Arial';
    ctx.textAlign = 'right';
    const priceTicks = [0, Math.round(maxP / 2), maxP];
    for (const tick of priceTicks) {
      const py = pad.t + ph - (tick / priceSpan) * ph;
      ctx.fillText(tick >= 1000 ? `$${Math.round(tick / 1000)}K` : `$${tick}`, pad.l - 4, py + 3);
      ctx.strokeStyle = '#e8e8e8';
      ctx.lineWidth = 0.5;
      ctx.beginPath();
      ctx.moveTo(pad.l, py);
      ctx.lineTo(pad.l + pw, py);
      ctx.stroke();
    }

    // X-axis labels
    ctx.textAlign = 'center';
    const yearTicks = new Set([minY, Math.round((minY + maxY) / 2), maxY]);
    for (const tick of yearTicks) {
      const px = yearX(tick);
      ctx.fillText(String(tick), px, h - 2);
    }

    // Dots
    for (const pt of points) {
      const px = yearX(pt.y);
      const py = pad.t + ph - ((pt.p - minP) / priceSpan) * ph;
      ctx.beginPath();
      ctx.arc(px, py, 2.5, 0, Math.PI * 2);
      // Repeated identical dots darken as they would if drawn one at a time.
      const count = counted ? (pt.n ?? 1) : 1;
      ctx.fillStyle = `rgba(42, 42, 42, ${1 - Math.pow(0.5, count)})`;
      ctx.fill();
    }
  }, [points, minY, maxY, minP, maxP, counted]);

  return (
    <canvas
      ref={canvasRef}
      role="img"
      aria-label={caption}
      style={{ width: '100%', height: 90, marginTop: 4, display: 'block' }}
    />
  );
}
