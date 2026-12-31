import React from 'react';
import { ClaimView, Text } from '../../kit';
import { day, sourceEventDate } from '../../kit/format';
import type { Claim } from '../../kit';
import { currentBidEvidenceAmount, endedCurrency, isEndedBatBid } from './auctionEvidenceDisplay';
import { useVehiclePriceFacts } from './hooks/useVehiclePriceFacts';
import { useEndedBidCurrency } from './hooks/useEndedBidCurrency';
import { formatRecordedBid } from '../../utils/currency';

type Props = {
  vehicleId: string;
  claim: Claim<number>;
  label: string;
  format: (value: string | number) => string;
  extra: React.ReactNode;
};

// The vehicle may still describe a previous sale. If the reader supplies
// a separate event day, only date the sale when both days agree.
// undefined: this source does not speak about the day. null: it cannot be dated.
export function recordedSaleDay(claim: Claim<number>): { on: string; exact: boolean } | null | undefined {
  const eventDate = sourceEventDate(claim.source);
  if (claim.source.kind !== 'listing' ||
      (eventDate === undefined && !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]+\/[a-zA-Z0-9-]+\/?$/.test(claim.source.url ?? ''))) return undefined;
  const on = claim.priceEvent?.kind === 'sold' ? claim.priceEvent.on : null;
  return on && (eventDate === undefined || eventDate?.on === on) && day(on) !== 'unknown date'
    ? { on, exact: eventDate?.precision !== 'unrecorded' } : null;
}

export function HeaderPriceClaim({ vehicleId, ...props }: Props) {
  const { claim } = props;
  if (claim.priceEvent?.kind === 'bid' && claim.source.kind === 'listing'
      && /^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+\/?$/.test(claim.source.url ?? '')) {
    return <EndedPrice vehicleId={vehicleId} {...props} />;
  }
  const noCurrency = props.label === 'Last recorded sale · currency unrecorded';
  const sale = props.label === 'Last recorded sale' || noCurrency ? recordedSaleDay(claim) : undefined;
  if (sale !== undefined) {
    const { reported } = claim.source;
    const label = (sale ? (sale.exact ? 'Sold ' : 'Sale record · ') + day(sale.on) : 'Recorded sale')
      + (reported ? ` · ${formatRecordedBid(reported.amount, reported.currency)}` : noCurrency ? ' · currency unrecorded' : '');
    return <ClaimView {...props} label={label} role="measure" />;
  }
  return <ClaimView {...props} role="measure" />;
}

// Share the dossier's queries. The header's default USD and intake label are
// not proof of the lot currency or publisher. Match both reads before using
// the optional evidence, including when a different car has the same bid.
function EndedPrice({ vehicleId, claim, label, extra }: Props) {
  const { priceFacts: fact, priceFailed, priceReadAt } = useVehiclePriceFacts(vehicleId);
  const match = fact && !priceFailed && fact.vehicle_id === vehicleId && isEndedBatBid(fact)
    && fact.bid_on === claim.priceEvent?.on && fact.price_amount === claim.value
    && fact.source_url?.replace(/\/$/, '') === claim.source.url?.replace(/\/$/, '') ? fact : null;
  const proof = useEndedBidCurrency(vehicleId, match, priceReadAt);
  const currency = match && endedCurrency(match, proof);
  const amount = match && currency ? currentBidEvidenceAmount(match, null, proof) : claim.value.toLocaleString('en-US');
  const source = claim.source;
  const submitted = source.label?.toUpperCase() === 'USER SUBMISSION';
  const qualified = { ...claim, unit: currency, source: {
    ...source,
    label: currency && submitted ? 'Bring a Trailer · user submission' : source.label,
    video: source.video && { ...source.video, priceText: amount },
  } };
  return <ClaimView label={label} claim={qualified} role="measure" format={() => amount}
    extra={<><Text role="caption">{currency ? `Auction result · ${currency}` : 'Currency unrecorded'}</Text>{extra}</>} />;
}
