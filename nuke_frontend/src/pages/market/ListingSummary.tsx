import { VehicleIdentity } from '../../components/common/MakeIdentity';
import { Text } from '../../kit';
import { fullAskCount, listingFacts, listingPrice, tidyName } from './listingLabels';
import type { AskRow } from './useAskBoard';

export function askComparison(row: AskRow, now: number) {
  const asks = row.position?.asked;
  const age = now - Date.parse(asks?.as_of ?? "");
  if (!(age >= 0 && age <= 48 * 3600000) || !row.asking_price || row.asking_price <= 0 || !asks || asks.thin || asks.n < 10 ||
      !asks.p50 || asks.p50 <= 0 || !Number.isFinite(asks.p50) || !row.position?.family ||
      !row.year || asks.year_from !== row.year || asks.year_to !== row.year) return null;
  const count = fullAskCount(asks.n, asks.by_source) ?? asks.n;
  return '$' + Math.round(asks.p50).toLocaleString('en-US') + ' median · ' + count.toLocaleString('en-US') + ' asks';
}

// Both arrivals and finds use the same recorded identity and comparison.
// Links and disclosure buttons belong to the enclosing surface.
export function ListingSummary({ row, now }: { row: AskRow; now: number }) {
  const comparison = askComparison(row, now);
  return <>
    <Text role="entity">{row.make
      ? <VehicleIdentity year={row.year} make={tidyName(row.make)} model={tidyName(row.model)}
          vehicleId={row.vehicle_id} compact scale="text" />
      : [row.year, tidyName(row.model)].filter(Boolean).join(' ') || 'Vehicle identity unrecorded'}</Text>
    <Text role="measure">{listingPrice(row, true)}</Text>
    {comparison && <Text role="body">{comparison}</Text>}
  </>;
}

export function listingTerms(row: AskRow) {
  const said = listingFacts(row);
  const condition = row.condition && (/^for /i.test(row.condition) ? 'Listed ' : 'Listed as ') + row.condition;
  return [said.miles, said.title, row.drivetrain, condition]
    .filter(Boolean).join(' · ');
}
