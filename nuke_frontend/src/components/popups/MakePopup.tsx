/**
 * MakePopup — When you click a make badge.
 *
 * Principle: "Show specific things, not summaries."
 *
 * Replaces garbage stats (median price over dirty data, year range, fill rates)
 * with real intelligence:
 * - Live activity: what's for sale RIGHT NOW, what just sold
 * - Model taxonomy with for-sale counts (not alphabetical, by volume)
 * - Source distribution
 * - Dated sales coverage on the public market and a separate sampled price plot
 *
 * Single RPC call via popup_make_intel() — one round trip.
 */

import React, { useEffect, useMemo, useRef, useState } from 'react';
import './make-prices.css';
import { buildMarketScopeUrl } from '../../lib/search/marketScopeResolver';
import { supabase } from '../../lib/supabase';
import { VEHICLE_POPUP_COLUMNS } from './vehiclePopupColumns';
import { usePopup } from './usePopup';
import { ModelPopup } from './ModelPopup';
import { SourcePopup } from './SourcePopup';
import { VehiclePopup } from './VehiclePopup';
import type { FeedVehicle } from '../../feed/types/feed';

interface Props {
  make: string;
  searchQuery?: string;
}

interface MakeIntel {
  total: number;
  counted_at?: string | null;
  market_outcomes?: MarketOutcomes | null;
  price_sampled_at?: string | null;
  for_sale: number;
  recent_sales: RecentVehicle[] | null;
  live_now: LiveVehicle[] | null;
  top_models: ModelRow[] | null;
  sources: SourceRow[] | null;
  price_scatter: { y: number; p: number }[] | null;
}

interface RecentVehicle {
  id: string;
  year: number | null;
  model: string | null;
  sale_price: number;
  sale_date: string | null;
  thumbnail: string | null;
  mileage: number | null;
  nuke_estimate: number | null;
  heat_score: number | null;
}

interface LiveVehicle {
  id: string;
  year: number | null;
  model: string | null;
  price: number | null;
  thumbnail: string | null;
  source: string | null;
}

interface ModelRow {
  label: string;
  cnt: number;
  avg_price: number | null;
  for_sale: number;
}

interface SourceRow {
  label: string;
  cnt: number;
}

function formatPrice(n: number | null): string {
  if (n == null || n <= 0) return '--';
  if (n >= 1_000_000) return `$${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `$${Math.round(n / 1_000)}K`;
  return `$${n.toLocaleString()}`;
}

const MONO = "'Courier New', Courier, monospace";
const SANS = 'Arial, Helvetica, sans-serif';

export function MakePopup(props: Props) {
  // A new make must never display the previous make's prices or market link.
  return <MakeDetails key={props.make} {...props} />;
}

function MakeDetails({ make, searchQuery }: Props) {
  const { openPopup } = usePopup();
  const [data, setData] = useState<MakeIntel | null>(null);
  const [loading, setLoading] = useState(true);
  const [unavailable, setUnavailable] = useState(false);
  const continuationEpoch = useRef(0);

  useEffect(() => {
    let cancelled = false;

    async function load() {
      setUnavailable(false);
      try {
        const { data: result, error } = await supabase.rpc('popup_make_intel', { p_make: make });
        if (error) throw error;
        if (!cancelled && !error && result) {
          setData(result as MakeIntel);
        }
      } catch {
        if (!cancelled) setUnavailable(true);
      }
      if (!cancelled) setLoading(false);
    }

    load();
    return () => { cancelled = true; continuationEpoch.current += 1; };
  }, [make]);

  if (loading || !data) {
    return (
      <div style={{ padding: 20, textAlign: 'center' }}>
        <span style={{ fontFamily: SANS, fontSize: 8, fontWeight: 700, textTransform: 'uppercase', color: '#999', letterSpacing: '0.5px' }}>
          {unavailable ? 'Make details unavailable.' : 'LOADING...'}
        </span>
      </div>
    );
  }

  const sq = (searchQuery || '').toLowerCase().trim();

  const filteredModels = sq
    ? (data.top_models || []).filter(m => m.label.toLowerCase().includes(sq))
    : (data.top_models || []);

  const filteredSources = sq
    ? (data.sources || []).filter(s => s.label.toLowerCase().includes(sq))
    : (data.sources || []);

  const handleModelClick = (model: string) => {
    openPopup(<ModelPopup make={make} model={model} />, model, 420);
  };

  const handleSourceClick = (source: string) => {
    openPopup(<SourcePopup source={source} />, source.toUpperCase(), 420);
  };

  const handleVehicleClick = (id: string, title: string) => {
    const epoch = continuationEpoch.current;
    supabase.from('vehicles').select(VEHICLE_POPUP_COLUMNS).eq('id', id).single().then(({ data: v }) => {
      if (v && continuationEpoch.current === epoch) openPopup(<VehiclePopup vehicle={v as unknown as FeedVehicle} />, title, 480);
    });
  };

  const handleOpenTab = () => {
    window.open(`/?tab=feed&make=${encodeURIComponent(make)}`, '_blank');
  };

  const counted = data.counted_at && Number.isFinite(Date.parse(data.counted_at))
    ? new Date(data.counted_at).toISOString().slice(0, 16).replace('T', ' ') : null;
  const maxModelCount = Math.max(...(data.top_models || []).map(m => m.cnt), 1);

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      {/* Header stats — just count + for sale, no garbage medians */}
      <div style={{
        padding: '10px 12px', borderBottom: '1px solid var(--border)',
        display: 'flex', gap: 16, alignItems: 'center',
      }}>
        <StatCell label="TOTAL VEHICLES" value={data.total.toLocaleString()} />
        {data.for_sale > 0 && <StatCell label="FOR SALE" value={data.for_sale.toLocaleString()} highlight />}
      </div>

      {counted && (
        <div style={{ fontFamily: 'var(--font-family)', fontSize: 'var(--text-caption)', padding: '6px 12px' }}>
          Counts as of {counted} UTC
        </div>
      )}

      {/* Live now — what's actually for sale */}
      {data.live_now && data.live_now.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid var(--border)' }}>
          <SectionLabel>LIVE NOW</SectionLabel>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 1fr)', gap: 6, marginTop: 6 }}>
            {data.live_now.slice(0, 4).map((v) => (
              <VehicleMiniCard
                key={v.id}
                thumbnail={v.thumbnail}
                title={[v.year, v.model].filter(Boolean).join(' ')}
                price={formatPrice(v.price)}
                badge={v.source?.toUpperCase() || undefined}
                badgeColor="#0078d4"
                onClick={() => handleVehicleClick(v.id, [v.year, make, v.model].filter(Boolean).join(' '))}
              />
            ))}
          </div>
        </div>
      )}

      {/* Recent sales — actual vehicles that sold, not median over noise */}
      {data.recent_sales && data.recent_sales.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid var(--border)' }}>
          <SectionLabel>SOLD LAST 90 DAYS</SectionLabel>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 1fr)', gap: 6, marginTop: 6 }}>
            {data.recent_sales.slice(0, 4).map((s) => (
              <VehicleMiniCard
                key={s.id}
                thumbnail={s.thumbnail}
                title={[s.year, s.model].filter(Boolean).join(' ')}
                price={formatPrice(s.sale_price)}
                subtitle={s.sale_date ? new Date(s.sale_date).toLocaleDateString('en-US', { month: 'short', day: 'numeric' }) : undefined}
                onClick={() => handleVehicleClick(s.id, [s.year, make, s.model].filter(Boolean).join(' '))}
              />
            ))}
          </div>
        </div>
      )}

      {/* Top models — bar chart with for-sale counts */}
      {filteredModels.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid var(--border)' }}>
          <SectionLabel>MODELS</SectionLabel>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 3, marginTop: 4 }}>
            {filteredModels.slice(0, 10).map((m) => (
              <div
                key={m.label}
                onClick={() => handleModelClick(m.label)}
                style={{ display: 'flex', alignItems: 'center', gap: 6, cursor: 'pointer', padding: '2px 0' }}
                onMouseEnter={(e) => { e.currentTarget.style.background = 'var(--bg)'; }}
                onMouseLeave={(e) => { e.currentTarget.style.background = 'transparent'; }}
              >
                <span style={{ fontFamily: 'var(--font-family)', fontSize: 'var(--text-caption)', fontWeight: 700, color: 'var(--text)', width: '36%', flexShrink: 0, textTransform: 'uppercase', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {m.label}
                </span>
                <div style={{ flex: 1, height: 8, background: 'var(--border)', position: 'relative' }}>
                  <div style={{
                    position: 'absolute', left: 0, top: 0, height: '100%',
                    width: `${(m.cnt / maxModelCount) * 100}%`,
                    background: 'var(--text-secondary)', transition: 'width 150ms ease',
                  }} />
                </div>
                <span style={{ fontFamily: 'var(--font-mono)', fontSize: 'var(--text-caption)', fontWeight: 700, color: 'var(--text-secondary)', minWidth: '6ch', textAlign: 'right', flexShrink: 0 }}>
                  {m.cnt}
                </span>
                {m.for_sale > 0 && (
                  <span style={{ fontFamily: 'var(--font-mono)', fontSize: 'var(--text-caption)', fontWeight: 700, color: 'var(--link)', minWidth: '5ch', textAlign: 'right', flexShrink: 0 }}>
                    {m.for_sale}
                  </span>
                )}
              </div>
            ))}
          </div>
        </div>
      )}

      <MakePrices make={make} data={data} />

      {/* Source distribution */}
      {filteredSources.length > 0 && (
        <div style={{ padding: '8px 12px', borderBottom: '1px solid var(--border)' }}>
          <SectionLabel>SOURCES</SectionLabel>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 4, marginTop: 4 }}>
            {filteredSources.map((s) => (
              <FacetChip key={s.label} label={s.label} count={s.cnt} onClick={() => handleSourceClick(s.label)} />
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
      <span style={{ fontFamily: 'var(--font-family)', fontSize: 'var(--text-caption)', fontWeight: 800, textTransform: 'uppercase', letterSpacing: '0.5px', color: 'var(--text-secondary)', lineHeight: 1 }}>
        {label}
      </span>
      <span style={{ fontFamily: 'var(--font-mono)', fontSize: 'var(--text-callout)', fontWeight: 700, color: highlight ? 'var(--link)' : 'var(--text)', lineHeight: 1.2 }}>
        {value}
      </span>
    </div>
  );
}

function SectionLabel({ children }: { children: React.ReactNode }) {
  return (
    <span style={{ fontFamily: 'var(--font-family)', fontSize: 'var(--text-caption)', fontWeight: 800, textTransform: 'uppercase', letterSpacing: '0.5px', color: 'var(--text-secondary)', lineHeight: 1 }}>
      {children}
    </span>
  );
}

function FacetChip({ label, count, onClick }: { label: string; count: number; onClick: () => void }) {
  return (
    <span
      role="button" tabIndex={0}
      onClick={(e) => { e.stopPropagation(); onClick(); }}
      onKeyDown={(e) => { if (e.key === 'Enter') onClick(); }}
      style={{
        display: 'inline-flex', maxWidth: '100%', overflowWrap: 'anywhere', alignItems: 'center', gap: 3,
        fontFamily: 'var(--font-family)', fontSize: 'var(--text-caption)', fontWeight: 700,
        textTransform: 'uppercase', letterSpacing: '0.10em',
        padding: '2px 6px', border: '1px solid var(--border)',
        color: 'var(--text)', cursor: 'pointer',
        transition: 'border-color 150ms ease, background 150ms ease',
      }}
      onMouseEnter={(e) => { e.currentTarget.style.borderColor = 'var(--text)'; e.currentTarget.style.background = 'var(--bg)'; }}
      onMouseLeave={(e) => { e.currentTarget.style.borderColor = 'var(--border)'; e.currentTarget.style.background = 'transparent'; }}
    >
      {label}
      <span style={{ fontFamily: 'var(--font-mono)', fontSize: 'var(--text-caption)', fontWeight: 400, color: 'var(--text-secondary)' }}>{count}</span>
    </span>
  );
}

interface MarketOutcomes {
  name: string;
  priced: number;
  sold: number;
  outcomes: number;
  as_of: string;
}

// A market group can include standardized spellings across many model years.
// Its counts cannot supply the denominator or timestamp of the make sample.
function measurementTime(value: unknown): string | null {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(value)) return null;
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? new Date(ms).toISOString().slice(0, 16).replace('T', ' ') : null;
}

function measuredMarket(make: string, value: MarketOutcomes | null | undefined) {
  if (!value || value.name !== make || !make.trim() || make.trim() !== make || make.toLowerCase() === 'all') return null;
  const { priced, sold, outcomes } = value;
  if (![priced, sold, outcomes].every(Number.isSafeInteger) || priced < 5 || priced > sold || sold > outcomes) return null;
  const date = measurementTime(value.as_of);
  return date ? { priced, sold, outcomes, date } : null;
}

function MakePrices({ make, data }: { make: string; data: MakeIntel }) {
  const market = measuredMarket(make, data.market_outcomes);
  const points = data.price_scatter;
  const hasChart = points && points.length >= 5;
  if (!market && !hasChart) return null;
  const sampled = measurementTime(data.price_sampled_at);
  const locations = hasChart ? new Set(points.map(({ y, p }) => `${y}/${p}`)).size : 0;
  const count = (n: number) => n.toLocaleString('en-US');

  return (
    <div className="make-prices">
      {market && (
        <section aria-label="Market sales" className="make-market">
          <a href={buildMarketScopeUrl({ make })} target="_blank" rel="noopener noreferrer"
            aria-label={`Explore ${make} market by model family in a new tab`}>
            <span>Explore market by model family</span><span aria-hidden="true">↗</span>
          </a>
          <div className="make-market-counts">
            <strong>{count(market.priced)} priced sales</strong>
            <span>{count(market.sold - market.priced)} without a price</span>
          </div>
          <div aria-hidden="true" className="make-market-bar">
            <div style={{ width: `${100 * market.priced / market.sold}%` }} />
          </div>
          <div>{count(market.sold)} marked sold · {count(market.outcomes)} recorded outcomes</div>
          <div className="make-prices-note">Market as of {market.date} UTC</div>
        </section>
      )}
      {hasChart && (
        <section aria-label="Sale price sample" className="make-plot">
          <strong>Sale price sample · {count(points.length)} points</strong>
          <PriceScatter points={points} />
          {data.market_outcomes !== undefined && (
            <div className="make-prices-note">
              {locations < points.length && <div>{count(locations)} distinct year and price {locations === 1 ? 'pair' : 'pairs'}</div>}
              {sampled && <div>Sampled {sampled} UTC</div>}
              <div>
                {market ? 'The market can group different spellings.' : 'No matching market total available.'}{' '}
                The sample uses the exact make name. Currency can vary. The eligible count is unknown.
              </div>
            </div>
          )}
        </section>
      )}
    </div>
  );
}

/**
 * PriceScatter — Canvas-rendered year vs price dot plot.
 */
function PriceScatter({ points }: { points: { y: number; p: number }[] }) {
  const canvasRef = React.useRef<HTMLCanvasElement>(null);

  const { minY, maxY, maxP } = useMemo(() => {
    const years = points.map(d => d.y);
    const prices = points.map(d => d.p);
    return { minY: Math.min(...years), maxY: Math.max(...years), maxP: Math.max(...prices) };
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

    const style = getComputedStyle(canvas);
    const color = (name: string) => style.getPropertyValue(name).trim();
    ctx.fillStyle = color('--surface');
    ctx.fillRect(0, 0, w, h);

    const pad = { l: 54, r: 18, t: 10, b: 19 };
    const pw = w - pad.l - pad.r;
    const ph = h - pad.t - pad.b;
    const x = (year: number) => pad.l + pw * (minY === maxY ? 0.5 : (year - minY) / (maxY - minY));
    const priceSpan = maxP || 1;

    // The sample contains amounts, not currency codes.
    const amounts = new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 1 });
    ctx.fillStyle = color('--text-secondary');
    ctx.font = style.fontSize + ' ' + style.fontFamily;
    ctx.textAlign = 'right';
    for (const tick of [0, maxP / 2, maxP]) {
      const py = pad.t + ph - (tick / priceSpan) * ph;
      ctx.fillText(amounts.format(tick), pad.l - 5, py + 4, pad.l - 6);
      ctx.strokeStyle = color('--border');
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(pad.l, py);
      ctx.lineTo(pad.l + pw, py);
      ctx.stroke();
    }

    ctx.textAlign = 'center';
    for (const tick of new Set([minY, Math.round((minY + maxY) / 2), maxY])) {
      ctx.fillText(String(tick), x(tick), h - 2, pad.r * 2);
    }

    ctx.globalAlpha = 0.4;
    ctx.fillStyle = color('--text');
    for (const pt of points) {
      const py = pad.t + ph - (pt.p / priceSpan) * ph;
      ctx.beginPath();
      ctx.arc(x(pt.y), py, 2, 0, Math.PI * 2);
      ctx.fill();
    }
  }, [points, minY, maxY, maxP]);

  return (
    <canvas
      ref={canvasRef}
      role="img"
      aria-label={`Sale price sample by model year, ${points.length} points`}
      style={{ width: '100%', height: 90, marginTop: 4, display: 'block' }}
    />
  );
}

function VehicleMiniCard({
  thumbnail, title, price, subtitle, badge, badgeColor, onClick,
}: {
  thumbnail: string | null;
  title: string;
  price: string;
  subtitle?: string;
  badge?: string;
  badgeColor?: string;
  onClick: () => void;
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
        {thumbnail && (
          <img src={thumbnail} alt={title} loading="lazy" style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', objectFit: 'cover' }} />
        )}
        {badge && (
          <span style={{
            position: 'absolute', top: 3, right: 3,
            fontFamily: SANS, fontSize: 6, fontWeight: 800,
            textTransform: 'uppercase', letterSpacing: '0.3px',
            padding: '1px 3px', background: badgeColor || '#2a2a2a', color: '#fff',
          }}>
            {badge}
          </span>
        )}
      </div>
      <div style={{ padding: '3px 5px' }}>
        <div style={{ fontFamily: SANS, fontSize: 8, fontWeight: 700, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', color: '#1a1a1a' }}>
          {title}
        </div>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <span style={{ fontFamily: MONO, fontSize: 9, fontWeight: 700, color: '#16825d' }}>{price}</span>
          {subtitle && <span style={{ fontFamily: MONO, fontSize: 7, color: '#999' }}>{subtitle}</span>}
        </div>
      </div>
    </div>
  );
}
