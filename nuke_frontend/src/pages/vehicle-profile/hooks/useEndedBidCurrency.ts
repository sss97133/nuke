import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { isEndedBatBid } from '../auctionEvidenceDisplay';
import type { PriceFacts } from './useVehiclePriceFacts';

// Shared by the dossier and headline for one price read. A missing reader or failed refresh leaves
// the typed price visible without reusing a previous currency.
export function useEndedBidCurrency(vehicleId: string | undefined, fact: PriceFacts | null, priceReadAt: number) {
  const enabled = !!vehicleId && vehicleId === fact?.vehicle_id && isEndedBatBid(fact);
  const query = useQuery({
    queryKey: ['ended-bid-currency', vehicleId, fact?.source_url, fact?.bid_on, fact?.price_amount, priceReadAt],
    enabled,
    queryFn: async (): Promise<unknown> => {
      const { data, error } = await supabase.rpc('ended_bid_currency', { p_vehicle_id: vehicleId });
      if (error) throw error;
      return data;
    },
    retry: false,
    gcTime: 0,
    // Match useVehiclePriceFacts. A refreshed priceReadAt always starts a new read.
    staleTime: 60_000,
  });
  return enabled && query.isSuccess && !query.isFetching && !query.isPlaceholderData ? query.data : null;
}
