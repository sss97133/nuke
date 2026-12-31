/**
 * useLiveFloor — the read engine for the Live floor.
 *
 * Parametrized standing query over the existing browse RPC (search_vehicles_browse)
 * + a count of the vehicle_listings that landed since it was read, taken when the
 * person comes back to the page, so genuinely-new inventory gives a "N new" signal
 * (motion is a derivative of real data landing — never a fake ticker).
 */

import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from '../lib/supabase';
import { useComeBack } from '../hooks/useComeBack';
import { getOfferCounts } from './offers';

export interface LiveParams {
  make?: string;
  model?: string;
  yearMin?: number;
  yearMax?: number;
  priceMin?: number;
  priceMax?: number;
  sortBy?: string;
  sortDir?: string;
}

export interface LiveRow {
  id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  status: string | null;
  source: string | null;
  sold_price: number | null;
  asking_price?: number | null;
  primary_image_url: string | null;
  body_style: string | null;
  offer_count?: number;
  /** Live-auction overlay from vehicle_listings (the realtime mirror). */
  live_bid_cents?: number | null;
  live_end_time?: string | null;
}

export function useLiveFloor(initial: LiveParams = {}) {
  const [params, setParams] = useState<LiveParams>({ sortBy: 'newest', sortDir: 'desc', ...initial });
  const [rows, setRows] = useState<LiveRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [newCount, setNewCount] = useState(0);
  const paramsRef = useRef(params);
  paramsRef.current = params;
  const readAt = useRef(new Date().toISOString());

  const run = useCallback(async (p: LiveParams) => {
    setLoading(true);
    setError(null);
    const startedAt = new Date().toISOString();
    try {
      const rpcParams: Record<string, unknown> = {
        p_page: 1,
        p_page_size: 60,
        p_has_image: true,
        p_sort_by: p.sortBy || 'newest',
        p_sort_dir: p.sortDir || 'desc',
        // the floor never shows a total; counting every match was what timed the page out
        p_include_total: false,
      };
      if (p.make) rpcParams.p_make = p.make;
      if (p.model) rpcParams.p_model = p.model;
      if (p.yearMin) rpcParams.p_year_min = p.yearMin;
      if (p.yearMax) rpcParams.p_year_max = p.yearMax;
      if (p.priceMin) rpcParams.p_price_min = p.priceMin;
      if (p.priceMax) rpcParams.p_price_max = p.priceMax;

      const { data, error } = await supabase.rpc('search_vehicles_browse', rpcParams);
      if (error) throw error;
      const list = (data || []) as LiveRow[];

      // Overlay the demand-legitimacy signal + the live-auction state
      // (vehicle_listings is the realtime mirror sync-live-auctions maintains).
      const ids = list.map((r) => r.id);
      const [counts, liveRes, priceRes] = await Promise.all([
        getOfferCounts(ids),
        supabase
          .from('vehicle_listings')
          .select('vehicle_id, current_high_bid_cents, auction_end_time')
          .in('vehicle_id', ids)
          .eq('status', 'active'),
        // search_vehicles_browse only returns sold_price (the sale basis). The floor is
        // mostly unsold inventory, so asking prices have to be read from vehicles.
        supabase.from('vehicles').select('id, asking_price').in('id', ids),
      ]);
      const liveByVehicle = new Map(
        (liveRes.data || []).map((l: { vehicle_id: string; current_high_bid_cents: number | null; auction_end_time: string | null }) => [
          l.vehicle_id,
          l,
        ]),
      );
      const askingByVehicle = new Map(
        (priceRes.data || []).map((v: { id: string; asking_price: number | null }) => [v.id, v.asking_price]),
      );
      setRows(
        list.map((r) => ({
          ...r,
          offer_count: counts[r.id] || 0,
          asking_price: askingByVehicle.get(r.id) ?? r.asking_price ?? null,
          live_bid_cents: liveByVehicle.get(r.id)?.current_high_bid_cents ?? null,
          live_end_time: liveByVehicle.get(r.id)?.auction_end_time ?? null,
        })),
      );
      setNewCount(0);
      readAt.current = startedAt;
    } catch {
      setRows([]);
      setError('The captured inventory could not be read. Try again.');
    } finally {
      setLoading(false);
    }
  }, []);

  // Re-run whenever params change.
  useEffect(() => {
    run(params);
  }, [params, run]);

  // Count genuinely-new listings so the floor can invite a refresh.
  useComeBack(async () => {
    const { count } = await supabase.from('vehicle_listings').select('id', { count: 'exact', head: true }).gt('created_at', readAt.current);
    setNewCount(count ?? 0);
  }, true);

  const refresh = useCallback(() => run(paramsRef.current), [run]);

  return { params, setParams, rows, loading, error, newCount, refresh };
}
