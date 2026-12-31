/**
 * FeedStatsStrip — Sticky stats bar above the feed.
 *
 * Loaded rows, public population and their respective metrics.
 * A loaded page has no count of all matches for the current filters.
 */

import { useState, type CSSProperties } from 'react';
import { useIsMobile } from '../../hooks/useIsMobile';
import type { FeedStats } from '../types/feed';

export interface FilteredStats {
  /** Number of vehicles currently loaded (filtered set) */
  count: number;
  /** Sum of display_price for loaded vehicles */
  totalValue: number;
  /** Number of for-sale vehicles in loaded set */
  forSaleCount: number;
  /** Number with active auction (live bid) in loaded set */
  liveCount: number;
}

export interface FeedStatsStripProps {
  /** Global stats from the server cache (for total vehicle count) */
  stats: FeedStats | null | undefined;
  /** Stats computed from the filtered/loaded vehicle set */
  filteredStats?: FilteredStats | null;
  isLoading?: boolean;
  searchText?: string;
  onSearchChange?: (text: string) => void;
  hasActiveFilters?: boolean;
  onResetFilters?: () => void;
  /** Called when a metric is clicked to apply a filter preset */
  onMetricClick?: (metric: 'vehicles' | 'value' | 'today' | 'for_sale' | 'live') => void;
  /** Currently active metric filter (for highlight state) */
  activeMetric?: string | null;
}

const labelStyle: CSSProperties = {
  fontFamily: 'Arial, sans-serif',
  fontSize: '8px',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.08em',
  color: 'var(--text-disabled)',
  lineHeight: 1,
};

const valueStyle: CSSProperties = {
  fontFamily: "'Courier New', monospace",
  fontSize: '10px',
  fontWeight: 700,
  color: 'var(--text)',
  lineHeight: 1,
};

function Stat({
  label,
  value,
  color,
  onClick,
  active,
  hoverHint,
}: {
  label: string;
  value: string;
  color?: string;
  onClick?: () => void;
  active?: boolean;
  hoverHint?: string;
}) {
  const [hovered, setHovered] = useState(false);
  const isClickable = !!onClick;

  return (
    <button
      type="button"
      onClick={onClick}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      title={hoverHint}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: '2px',
        background: active ? 'var(--surface-hover)' : 'transparent',
        border: active ? '2px solid var(--text)' : '2px solid transparent',
        padding: '2px 6px',
        margin: '-2px 0',
        cursor: isClickable ? 'pointer' : 'default',
        whiteSpace: 'nowrap',
        flexShrink: 0,
        transition: 'border-color 180ms cubic-bezier(0.16, 1, 0.3, 1)',
        borderBottom: hovered && isClickable && !active ? '2px solid var(--text-disabled)' : undefined,
      }}
    >
      <span style={labelStyle}>{label}</span>
      <span style={{ ...valueStyle, color: color ?? 'var(--text)' }}>{value}</span>
    </button>
  );
}

/** Format a number compactly: 1.2B, 345.6M, 12.3K, 1,234 */
function formatCompact(n: number): string {
  if (n >= 1_000_000_000) return `${(n / 1_000_000_000).toFixed(1)}B`;
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(n >= 10_000 ? 0 : 1)}K`;
  return n.toLocaleString();
}

/** Format a dollar amount compactly: $1.2B, $345.6M, $12K, $1,234 */
function formatDollarCompact(n: number): string {
  return `$${formatCompact(n)}`;
}

export function FeedStatsStrip({
  stats,
  filteredStats,
  isLoading,
  searchText,
  onSearchChange,
  hasActiveFilters,
  onResetFilters,
  onMetricClick,
  activeMetric,
}: FeedStatsStripProps) {
  const isMobile = useIsMobile();
  const [fullTotal, setFullTotal] = useState(false);
  if (isLoading || !stats) {
    return (
      <div style={{
        height: '36px',
        borderBottom: '2px solid var(--border)',
        background: 'var(--surface)',
      }} />
    );
  }

  const filtered = filteredStats ?? {
    count: 0,
    totalValue: 0,
    forSaleCount: 0,
    liveCount: 0,
  };

  const isFiltered = hasActiveFilters && !!filteredStats;
  // Value and for-sale are recomputed by an old job. When they are more than three days old they are not shown as current.
  const valueAge = stats.value_updated_at ? Date.now() - Date.parse(stats.value_updated_at) : Infinity;
  const valueIsCurrent = Number.isFinite(valueAge) && valueAge < 3 * 86_400_000;
  const forSaleAge = stats.for_sale_updated_at ? Date.now() - Date.parse(stats.for_sale_updated_at) : Infinity;
  const forSaleIsCurrent = Number.isFinite(forSaleAge) && forSaleAge < 3 * 3_600_000;
  const asOf = stats.total_as_of ? new Date(stats.total_as_of) : null;
  const asOfLabel = asOf && Number.isFinite(asOf.getTime()) ? asOf.toISOString().slice(0, 16).replace('T', ' ') + 'Z' : null;
  const totalLabel = stats.total_is_estimate
    ? `about ${formatCompact(stats.total_vehicles)} (estimate)`
    : `${stats.total_vehicles.toLocaleString('en-US')} public records${asOfLabel ? `, as of ${asOfLabel}` : ''}`;
  // On a phone the total is a short number like its neighbours; the full one, with its day, is behind a tap.
  const shortTotal = `${stats.total_is_estimate ? '~' : ''}${stats.total_vehicles >= 1_000_000 ? `${(stats.total_vehicles / 1_000_000).toFixed(2)}M` : formatCompact(stats.total_vehicles)}`;
  const dayTotal = stats.total_is_estimate || !asOfLabel || !asOf
    ? totalLabel
    : `${stats.total_vehicles.toLocaleString()} on ${asOf.toLocaleDateString(undefined, { dateStyle: 'medium' })}`;

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        // When the numbers need more than the width, one moves to a second line whole instead of breaking inside a fixed height.
        flexWrap: 'wrap',
        gap: isMobile ? '4px' : '4px 8px',
        padding: '4px min(12px, 2vw)',
        minHeight: '36px',
        boxSizing: 'border-box',
        borderBottom: '2px solid var(--border)',
        background: 'var(--surface)',
        overflowX: 'auto',
      }}
    >
      {/* A public total is not the denominator of a filtered page. */}
      <Stat
        label={filteredStats ? 'LOADED' : isMobile ? 'PUBLIC' : 'ALL RECORDS'}
        value={filteredStats ? filtered.count.toLocaleString('en-US') : isMobile ? shortTotal : totalLabel}
        onClick={() => onMetricClick?.('vehicles')}
        active={activeMetric === 'vehicles'}
        hoverHint={filteredStats ? 'Rows loaded in this feed. Click to reset filters.' : 'Reset to all vehicles'}
      />

      {filteredStats && (
        <Stat
          label={isMobile ? 'PUBLIC' : 'ALL RECORDS'}
          value={!isMobile ? totalLabel : fullTotal ? dayTotal : shortTotal}
          onClick={isMobile ? () => setFullTotal((v) => !v) : undefined}
          hoverHint={isMobile ? dayTotal : stats.total_is_estimate
            ? `Estimate of all public records, updated ${stats.counts_updated_at ?? 'at an unknown time'}.`
            : 'Public vehicle records across all filters. Deleted records and non-vehicle items are excluded.'}
        />
      )}

      {/* VALUE: filtered set total */}
      {(isFiltered || valueIsCurrent) && <Stat
        label={isFiltered ? 'LOADED VALUE' : 'ALL RECORD VALUE'}
        value={formatDollarCompact(isFiltered ? filtered.totalValue : stats.total_value)}
        onClick={() => onMetricClick?.('value')}
        active={activeMetric === 'value'}
        hoverHint="Sort by price"
      />}

      {/* TODAY */}
      {stats.vehicles_added_today > 0 && (
        <Stat
          label={isFiltered ? 'TODAY · ALL' : 'TODAY'}
          value={`+${stats.vehicles_added_today}`}
          color="var(--success)"
          onClick={() => onMetricClick?.('today')}
          active={activeMetric === 'today'}
          hoverHint="Show only vehicles added today"
        />
      )}

      {/* FOR SALE */}
      {(isFiltered || forSaleIsCurrent) && <Stat
        label={isFiltered ? 'LOADED FOR SALE' : 'FOR SALE'}
        value={formatCompact(isFiltered ? filtered.forSaleCount : stats.for_sale_count)}
        onClick={() => onMetricClick?.('for_sale')}
        active={activeMetric === 'for_sale'}
        hoverHint={isFiltered ? 'For sale among the rows loaded. Click to filter.' : stats.for_sale_definition ? `${stats.for_sale_definition} Updated ${stats.for_sale_updated_at}. Click to show only for-sale vehicles` : 'Show only for-sale vehicles'}
      />}

      {/* LIVE auctions */}
      {(isFiltered ? filtered.liveCount : stats.active_auctions) > 0 && (
        <Stat
          label={isFiltered ? 'LOADED LIVE' : 'LIVE'}
          value={String(isFiltered ? filtered.liveCount : stats.active_auctions)}
          color="var(--error)"
          onClick={() => onMetricClick?.('live')}
          active={activeMetric === 'live'}
          hoverHint="Show live auctions only"
        />
      )}

      {/* Active filter clear button */}
      {hasActiveFilters && (
        <>
          <div style={{ width: '1px', height: '16px', background: 'var(--border)' }} />
          <button
            type="button"
            onClick={onResetFilters}
            style={{
              fontFamily: 'Arial, sans-serif', fontSize: '7px', fontWeight: 700,
              textTransform: 'uppercase', padding: '1px 4px',
              border: '1px solid var(--error)', background: 'transparent',
              color: 'var(--error)', cursor: 'pointer',
            }}
          >
            CLEAR
          </button>
        </>
      )}

      {/* Inline search -- right-aligned */}
      {onSearchChange && (
        <div style={{ marginLeft: 'auto', display: 'flex', alignItems: 'center', ...(isMobile ? { flex: '1 1 72px', maxWidth: '120px' } : { flexShrink: 0 }) }}>
          <input
            type="text"
            value={searchText ?? ''}
            onChange={(e) => onSearchChange(e.target.value)}
            placeholder="SEARCH"
            aria-label="Search vehicles"
            style={{
              fontFamily: "'Courier New', monospace",
              fontSize: '10px',
              fontWeight: 700,
              textTransform: 'uppercase',
              padding: '2px 6px',
              height: '20px',
              width: isMobile ? '100%' : '120px',
              minWidth: 0,
              boxSizing: 'border-box',
              border: '1px solid var(--border)',
              background: 'var(--bg)',
              color: 'var(--text)',
              outline: 'none',
            }}
          />
        </div>
      )}
    </div>
  );
}
