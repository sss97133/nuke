import { useMemo } from 'react';
import { useProfileRead, type ProfileRead } from '../profileDocument';
import { classifiedAsk } from '../relistedResult';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';

// The vehicle's typed price (vehicle_price_facts): one price with its kind and date, plus the sold / bid / ask
// facts behind it. Every price on the vehicle page reads this, never a raw sale_price — a high bid, an unproven
// sale or an old ask is not a sale. One request per vehicle, shared by every component that asks.
export type PriceKind = 'sold' | 'bid' | 'ask' | 'estimate';

export interface PriceFacts {
  vehicle_id?: string;
  bid_from?: string | null;
  price_kind: PriceKind | null;
  price_amount: number | null;
  price_as_of: string | null;
  price_live: boolean | null;
  sold_amount: number | null;
  sold_on: string | null;
  ask_amount: number | null;
  ask_as_of: string | null;
  bid_amount: number | null;
  bid_on: string | null;
  outcome: string | null;
  platform: string | null;
  source_url: string | null;
  /** The header says "Last ask" for this amount: it was asked, it is not the price now. */
  ask_past?: boolean;
}

const money = (x: unknown): number | null => {
  const n = Number(x);
  return x != null && Number.isFinite(n) && n > 0 ? n : null;
};

// The per-car profile can see a later removal than the batch price
// projection. An old scalar cannot establish a second, current offer.
export function priceForProfile(fact: PriceFacts | null, read: ProfileRead | null | undefined): PriceFacts | null {
  if (!fact || fact.price_kind !== 'ask' || !fact.vehicle_id) return fact;
  const ad = fact.platform === 'craigslist' ? classifiedAsk(read, { id: fact.vehicle_id, listing_url: fact.source_url }) : null;
  if (ad) {
    if (ad.removed || ad.reports[0].amount !== fact.price_amount) return null;
    const at = ad.reports[0].at;
    return { ...fact, price_as_of: at, ask_as_of: at };
  }
  // One word for one amount: what the header calls the last ask is not "Asking" further down the page.
  const head = read?.vehicle_id === fact.vehicle_id ? read.sections.find(section => section.kind === 'masthead') : null;
  return head?.kind === 'masthead' && head.priceLabel?.startsWith('Last ask') && head.price?.value === fact.price_amount
    ? { ...fact, ask_past: true } : fact;
}

export function useVehiclePriceFacts(vehicleId: string | undefined) {
  const { data, dataUpdatedAt, isLoading, isError } = useQuery({
    queryKey: ['vehicle-price-facts', vehicleId],
    queryFn: async (): Promise<PriceFacts | null> => {
      if (!vehicleId) return null;
      const { data, error } = await supabase.rpc('vehicle_price_facts', { p_vehicle_ids: [vehicleId] });
      if (error) throw error;
      const r: any = Array.isArray(data) ? data[0] : null;
      if (!r) return null;
      return {
        ...r,
        price_amount: money(r.price_amount),
        sold_amount: money(r.sold_amount),
        ask_amount: money(r.ask_amount),
        bid_amount: money(r.bid_amount),
      };
    },
    enabled: !!vehicleId,
    staleTime: 60 * 1000,
  });

  // Share the document already requested by the header: it knows what became of the ad behind an ask.
  // Sales, bids and auction readers stay independent of it.
  const key = data?.vehicle_id === vehicleId && data?.price_kind === 'ask' ? vehicleId : undefined;
  const profile = useProfileRead(key);
  const priceFacts = useMemo(() => priceForProfile(data ?? null, key ? profile.data : null), [data, key, profile.data]);
  const pending = !!key && profile.isLoading;
  const failed = isError || (!!key && profile.isError);
  return {
    priceFacts: pending || failed ? null : priceFacts,
    priceReadAt: dataUpdatedAt,
    // settled = answered or failed; until then a reader shows no price rather than a raw one
    priceSettled: !!vehicleId && !pending && (!isLoading || isError),
    priceFailed: failed,
  };
}

// The price as what it is: 'Sold' / 'Current bid' / 'High bid' / 'Asking' / 'Last ask'. An estimate or no price is null —
// a model estimate is never presented as the car's price.
export function priceKindLabel(p: PriceFacts | null): string | null {
  if (!p || !p.price_amount) return null;
  if (p.price_kind === 'sold') return 'Sold';
  if (p.price_kind === 'bid') return p.price_live ? 'Current bid' : 'High bid';
  if (p.price_kind === 'ask') return p.ask_past ? 'Last ask' : 'Asking';
  return null;
}
