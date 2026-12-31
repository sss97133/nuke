import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { formatCurrencyAmount } from '../../utils/currency';
import { comparableLotKey } from './buildAuctionPulse';
import type { AuctionPulse } from './types';

/** One car's open lot as the auctions board reads it: the row of vehicle_open_lot(). A withheld bid is null with its count. */
export interface OpenLot {
  house: string; label: string; listing_url: string; ends_at: string; currency: string;
  current_bid: number | null; bid_count: number | null; opening_price: number | null; no_reserve: boolean; read_at: string | null;
}

const MINUTE = 60_000;

/** The lot of a car its own row calls at auction, read again every minute until ten minutes past its close. */
export function useOpenLot(vehicle: { id?: string; sale_status?: string | null } | null | undefined): OpenLot | null {
  const id = vehicle?.id;
  return useQuery({
    queryKey: ['vehicle-open-lot', id],
    queryFn: async ({ client, queryKey }): Promise<OpenLot | null> => {
      const { data, error } = await supabase.rpc('vehicle_open_lot', { p_vehicle_id: id });
      if (error) throw error;
      if (data) return data as OpenLot;
      // Not open any more. Past its close it stays, waiting for its result; before that, the house took it off.
      const last = client.getQueryData<OpenLot | null>(queryKey);
      return last && Date.parse(last.ends_at) <= Date.now() ? last : null;
    },
    enabled: !!id && vehicle?.sale_status === 'auction_live',
    staleTime: MINUTE / 2, retry: 1,
    refetchInterval: ({ state: { data } }) => data && Date.parse(data.ends_at) > Date.now() - 10 * MINUTE ? MINUTE : false,
  }).data ?? null;
}

/** The car's auction state with its open lot in it. The lot owns the close, the bid and the clock of that reading. What the
 *  event row knows of the same run stays: watchers, comments, a bid read later, and an end that came after the last reading. */
export function pulseWithOpenLot(pulse: AuctionPulse | null, lot: OpenLot | null): AuctionPulse | null {
  if (!lot) return pulse;
  const twin = pulse && comparableLotKey(pulse.listing_url) === comparableLotKey(lot.listing_url) ? pulse : null;
  const open = !!twin && ['active', 'live'].includes(twin.listing_status);
  if (twin && !open && Date.parse(twin.end_date ?? '') > Date.parse(lot.read_at ?? '')) return pulse;
  // Otherwise an ended event is an earlier run: Collecting Cars offers a car again under the link it had before.
  const same = open ? twin : null;
  const later = typeof same?.current_bid === 'number' && !!same.source_observed_at
    && !(Date.parse(lot.read_at ?? '') >= Date.parse(same.source_observed_at));
  return {
    platform: lot.house, listing_url: lot.listing_url, watcher_count: null, view_count: null, comment_count: null,
    last_bid_at: null, last_comment_at: null, updated_at: null,
    ...same,
    listing_status: 'active', end_date: lot.ends_at, currency_code: lot.currency, open_lot: lot,
    ...(later ? {} : { current_bid: lot.current_bid, bid_count: lot.bid_count, source_observed_at: lot.read_at }),
  } as AuctionPulse;
}

/** The words for an open lot with no bid to print, as the phone says them (LiveBoard.swift, noBidLine). The board withholds a
 *  bid once its last read is older than the house allows: then say when it was checked, not that nobody has bid. */
export function noBidLine(pulse: AuctionPulse | null, now = Date.now()): string | null {
  const lot = pulse?.open_lot;
  if (!lot || (pulse.current_bid ?? 0) > 0) return null;
  const read = lot.bid_count === 0 || !lot.read_at ? null : Math.max(0, now - Date.parse(lot.read_at)) / MINUTE;
  const words = read === null
    ? ['No bids yet', lot.opening_price != null && `opens at ${formatCurrencyAmount(lot.opening_price, { currency: lot.currency })}`]
    : [`Bid checked ${read < 60 ? `${Math.floor(read)}m` : read < 1440 ? `${Math.floor(read / 60)}h` : `${Math.floor(read / 1440)}d`} ago`];
  return [...words, lot.no_reserve && 'no reserve'].filter(Boolean).join(' · ');
}
