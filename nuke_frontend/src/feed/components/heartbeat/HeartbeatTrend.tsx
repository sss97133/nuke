import type { ModelMarketStats } from '../../../hooks/useMarketStats';
import { HeartbeatStatCell } from './HeartbeatStatCell';

function formatPrice(n: number | null | undefined): string {
  if (n == null) return '—';
  if (n >= 1_000_000) return `$${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `$${Math.round(n / 1_000)}K`;
  return `$${n.toLocaleString()}`;
}

const TREND_ICONS: Record<string, string> = {
  up: '\u2191',
  down: '\u2193',
  stable: '\u2192',
};

export function HeartbeatTrend({ stats }: { stats: ModelMarketStats }) {
  const trend = stats.trend_direction;

  return (
    <div style={{
      display: 'flex',
      gap: '16px',
      flexWrap: 'wrap',
      padding: '8px 0',
      borderTop: '1px solid var(--border)',
    }}>
      <HeartbeatStatCell label="Priced records" value={stats.total_listings.toLocaleString()} />
      <HeartbeatStatCell label="Median" value={formatPrice(stats.median_price)} />
      <HeartbeatStatCell label="25th percentile" value={formatPrice(stats.p25)} />
      <HeartbeatStatCell label="75th percentile" value={formatPrice(stats.p75)} />
      {trend && (
        <HeartbeatStatCell
          label="Trend"
          value={`${TREND_ICONS[trend] ?? ''} ${trend.toUpperCase()}`}
          color={trend === 'up' ? 'var(--success)' : trend === 'down' ? 'var(--error)' : undefined}
        />
      )}
      {stats.avg_days_on_market != null && (
        <HeartbeatStatCell label="Avg. age of sold records" value={`${Math.round(stats.avg_days_on_market)} days`} />
      )}
      {stats.rarity_level && (
        <HeartbeatStatCell label="RARITY" value={stats.rarity_level.toUpperCase()} />
      )}
      {stats.total_produced != null && (
        <HeartbeatStatCell label="PRODUCED" value={stats.total_produced.toLocaleString()} />
      )}
      {stats.collector_demand_score != null && (
        <HeartbeatStatCell label="DEMAND" value={String(stats.collector_demand_score)} />
      )}
    </div>
  );
}
