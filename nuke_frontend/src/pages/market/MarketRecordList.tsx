import { memo, useLayoutEffect, useRef, useState } from 'react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { MakeIdentity, VehicleIdentity } from '../../components/common/MakeIdentity';
import { OrgLogo } from '../../components/common/OrgLogo';
import { resolveSourceLogo } from '../../kit/sourceLogo';
import { day, formatMeasure } from '../../kit/format';
import { Text } from '../../kit/Text';
import { getGridImageUrl } from '../../lib/imageOptimizer';
import type { MarketRecord } from './marketRecords';
import { sourceLogoInk } from './sourceLogoInk';
import './MarketRecordList.css';

// Only the reader's eligible profile photo. Neither the photo nor the latest
// vehicle price identifies a particular auction episode.
function ProfilePhoto({ url, preview = false }: { url: string | null; preview?: boolean }) {
  const src = getGridImageUrl(url);
  const [failed, setFailed] = useState<string | null>(null);
  if (!src || failed === src) return preview ? null :
    <Text role="caption" className="market-record__photo">Photo unavailable</Text>;
  return <img className="market-record__photo" src={src} alt="" title="Vehicle profile photo"
    width={300} height={225} loading="lazy" decoding="async" referrerPolicy="no-referrer" onError={() => setFailed(src)} />;
}

export function MarketRecordPreview({ rows }: { rows: readonly MarketRecord[] }) {
  const photos = rows.filter(row => row.imageUrl).slice(0, 7);
  return photos.length ? <span className="market-record-preview" aria-hidden="true">
    {photos.map(row => <ProfilePhoto key={row.vehicleId} url={row.imageUrl} preview />)}
  </span> : null;
}

const RecordItem = memo(function RecordItem({ row }: { row: MarketRecord }) {
  const { vehicleId, year, make, model, house } = row;
  const logo = resolveSourceLogo(house);
  return <li>
    <PrefetchLink className="market-record" to={`/vehicle/${vehicleId}`}>
      <ProfilePhoto url={row.imageUrl} />
      <Text role="entity" dense className="market-record__title">
        {make && model ? <VehicleIdentity year={year} make={make} model={model} vehicleId={vehicleId} compact scale="text" />
          : make ? <>{year} <MakeIdentity make={make} compact /></>
            : [year, model].filter(Boolean).join(' ') || 'Vehicle record'}
      </Text>
      <Text role="caption" className="market-record__price">
        Recorded <Text role="measure" dense>{formatMeasure(row.usd, 'USD')}</Text>
      </Text>
      <div className="market-record__source">
        {logo && <div aria-hidden="true" data-ink={sourceLogoInk(logo)}>
          <OrgLogo logoUrl={logo} businessName={house} businessType="auction_house" variant="logo" size={24} maxWidth={40} />
        </div>}
        <Text role="caption">{house}<br /><time dateTime={row.day}>{day(row.day)}</time></Text>
      </div>
    </PrefetchLink>
  </li>;
});

type Props = {
  rows: readonly MarketRecord[];
  hasMore: boolean;
  loadingMore: boolean;
  onMore: () => void;
};

export function MarketRecordList({ rows, hasMore, loadingMore, onMore }: Props) {
  const list = useRef<HTMLOListElement>(null);
  const requested = useRef<number | null>(null);
  useLayoutEffect(() => {
    if (loadingMore || requested.current === null) return;
    // Continue keyboard navigation at the first new record, including the final page.
    list.current?.children[requested.current]?.querySelector('a')?.focus();
    requested.current = null;
  }, [rows, loadingMore]);
  if (!rows.length) return null;
  return <div className="market-record-list">
    <ol ref={list} aria-label="Priced vehicle records">
      {rows.map(row => <RecordItem key={row.vehicleId} row={row} />)}
    </ol>
    {hasMore && <button type="button" className="market-record-list__more" aria-disabled={loadingMore}
      onBlur={() => { requested.current = null; }}
      onClick={event => {
        if (loadingMore) return;
        if (event.detail === 0) requested.current = rows.length;
        onMore();
      }}><Text role="label">{loadingMore ? 'Loading records…' : 'Show more records'}</Text></button>}
  </div>;
}
