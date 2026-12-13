import type { PriceFacts } from './hooks/useVehiclePriceFacts';
import { day } from '../../kit/format';

// vehicle_price_facts casts sold_on and bid_on (SQL dates) to timestamptz on
// price_as_of. Localizing those synthetic midnights can change the event day.
// An asking price, in contrast, has a measured instant in the viewer's zone.
export function priceEvidenceDay(
  fact: Pick<PriceFacts, 'price_kind' | 'price_as_of' | 'sold_on' | 'bid_on' | 'price_live'> | null,
): string | null {
  // Live bid_on can be a future close. Its absent as-of clock is deliberate.
  if (!fact?.price_as_of) return null;
  const calendar = fact.price_kind === 'sold' ? fact.sold_on : fact.price_kind === 'bid' && fact.price_live === false ? fact.bid_on : null;
  const clock = calendar ?? fact.price_as_of;
  return clock ? day(clock) : null;
}
