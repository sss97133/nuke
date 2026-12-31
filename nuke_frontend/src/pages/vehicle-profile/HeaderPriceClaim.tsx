import React from 'react';
import { ClaimView, Text } from '../../kit';
import { day, sourceEventDate } from '../../kit/format';
import type { Claim } from '../../kit';
import { currentBidEvidenceAmount, endedCurrency, isEndedBatBid } from './auctionEvidenceDisplay';
import { useVehiclePriceFacts } from './hooks/useVehiclePriceFacts';
import { useEndedBidCurrency } from './hooks/useEndedBidCurrency';

type Props = {
  vehicleId: string;
  claim: Claim<number>;
  label: string;
  format: (value: string | number) => string;
  extra: React.ReactNode;
};

export function HeaderPriceClaim({ vehicleId, ...props }: Props) {
  const { claim } = props;
  if (claim.priceEvent?.kind === 'bid' && claim.source.kind === 'listing'
      && /^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+\/?$/.test(claim.source.url ?? '')) {
    return <EndedPrice vehicleId={vehicleId} {...props} />;
  }
  // The vehicle may still describe a previous sale. If the reader supplies
  // a separate event day, only date the headline when both days agree.
  const eventDate = sourceEventDate(claim.source);
  const noCurrency = props.label === 'Last recorded sale · currency unrecorded';
  if ((props.label === 'Last recorded sale' || noCurrency) && claim.source.kind === 'listing' &&
      (eventDate !== undefined || /^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]+\/[a-zA-Z0-9-]+\/?$/.test(claim.source.url ?? ''))) {
    const on = claim.priceEvent?.kind === 'sold' ? claim.priceEvent.on : null;
    const dated = on && (eventDate === undefined || eventDate?.on === on) && day(on) !== 'unknown date';
    const prefix = eventDate?.precision === 'unrecorded' ? 'Sale record · ' : 'Sold ';
    const label = (dated ? prefix + day(on) : 'Recorded sale') + (noCurrency ? ' · currency unrecorded' : '');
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
