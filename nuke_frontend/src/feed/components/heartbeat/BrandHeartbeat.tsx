import { useState } from 'react';
import { Button } from '../../../components/common/Button';
import { MakeIdentity } from '../../../components/common/MakeIdentity';
import { Text } from '../../../kit/Text';
import { MODEL_GROUP_NOTE, soldShare } from '../../../hooks/marketSummary';
import { useMakeMarketStats, useModelMarketStats } from '../../../hooks/useMarketStats';
import { HeartbeatStatCell } from './HeartbeatStatCell';
import { HeartbeatModelBar } from './HeartbeatModelBar';
import { HeartbeatTrend } from './HeartbeatTrend';

function formatPrice(n: number): string {
  if (n >= 1_000_000) return `$${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `$${Math.round(n / 1_000)}K`;
  return `$${n.toLocaleString()}`;
}

export interface BrandHeartbeatProps {
  make: string;
  model?: string;
}

export function BrandHeartbeat(props: BrandHeartbeatProps) {
  // A prior make or model must never render under a new filter while the next read is pending.
  return <MarketGroups key={JSON.stringify([props.make, props.model])} {...props} />;
}

function MarketGroups({ make, model }: BrandHeartbeatProps) {
  const [collapsed, setCollapsed] = useState(false);
  const makeStats = useMakeMarketStats(make, true);
  const modelStats = useModelMarketStats(make, model, !!model);
  const brand = makeStats.state !== 'empty' && !makeStats.error ? makeStats.data : null;
  const selected = model && modelStats.state !== 'empty' && !modelStats.error ? modelStats.data : null;

  const groupName = model && `${model} · Model group`;

  if (!brand && !selected) {
    return makeStats.isLoading || modelStats.isLoading
      ? <div style={{ height: 48, background: 'var(--surface)' }} />
      : null;
  }

  return (
    <section aria-label="Market comparisons" style={{
      background: 'var(--surface)', borderBottom: '1px solid var(--border)', padding: '10px 12px',
    }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
        <div style={{ minWidth: 0 }}>
          <div style={{ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
            <MakeIdentity make={make} compact />
            <Text role="body">{brand ? 'All models' : groupName}</Text>
          </div>
          {brand?.measured && <Text as="div" role="caption">{brand.measured}</Text>}
          {collapsed && (
            <Text as="div" role="caption">
              {(brand ?? selected)?.total_listings.toLocaleString()} priced records
            </Text>
          )}
        </div>
        <Button type="button" size="sm" variant="ghost" aria-expanded={!collapsed} onClick={() => setCollapsed(!collapsed)}>
          {collapsed ? 'Expand' : 'Collapse'}
        </Button>
      </div>
      {!collapsed && brand && (
        <>
          <div style={{ display: 'flex', gap: 16, flexWrap: 'wrap', margin: '10px 0' }}>
            <HeartbeatStatCell label="Priced records" value={brand.total_listings.toLocaleString()} />
            <HeartbeatStatCell label="Median" value={brand.median_price > 0 ? formatPrice(brand.median_price) : '—'} />
            <HeartbeatStatCell label="Marked sold" value={soldShare(brand.sell_through_pct)} />
            {brand.sentiment_score != null && (
              <HeartbeatStatCell label="Sentiment" value={String(brand.sentiment_score)} />
            )}
            {brand.demand_high_pct != null && (
              <HeartbeatStatCell
                label="Demand"
                value={brand.demand_high_pct > 60 ? 'High' : brand.demand_high_pct > 30 ? 'Medium' : 'Low'}
                color={brand.demand_high_pct > 60 ? 'var(--success)' : undefined}
              />
            )}
          </div>
          {!!brand.top_models?.length && <HeartbeatModelBar models={brand.top_models} total={brand.total_listings} />}
        </>
      )}
      {!collapsed && selected && (
        <div style={{ marginTop: 10 }}>
          {brand && <Text as="div" role="body">{groupName}</Text>}
          <Text as="div" role="caption">{MODEL_GROUP_NOTE}</Text>
          <HeartbeatTrend stats={selected} />
        </div>
      )}
    </section>
  );
}
