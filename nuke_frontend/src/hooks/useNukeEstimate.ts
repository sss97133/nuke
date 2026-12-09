import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

interface NukeEstimate {
  estimated_value: number;
  value_low: number;
  value_high: number;
  confidence_score: number;
  price_tier: string;
  confidence_interval_pct: number;
  signal_weights: Record<string, { weight: number; multiplier: number; sourceCount: number }>;
  deal_score: number | null;
  deal_score_label: string | null;
  deal_gate_reason?: string | null;
  estimate_model?: string | null;
  heat_score: number | null;
  heat_score_label: string | null;
  model_version: string;
  input_count: number;
  calculated_at: string;
}

interface RecordPrice {
  record_price: number;
  record_sale_date: string | null;
  previous_record_price: number | null;
  times_record_broken: number;
}

interface SurvivalRate {
  total_produced: number | null;
  estimated_surviving: number | null;
  survival_rate: number | null;
  estimation_method: string;
  confidence_score: number | null;
}

export function useNukeEstimate(vehicleId: string, vehicle: { year?: number; make?: string; model?: string }) {
  return useQuery({
    queryKey: ['nuke-estimate', vehicleId],
    queryFn: async () => {
      const result: { estimate: NukeEstimate | null; record: RecordPrice | null; survival: SurvivalRate | null } = {
        estimate: null, record: null, survival: null
      };

      // Active pricing model first (same row the feed serves); legacy v1 table only when it has none.
      const { data: current } = await supabase.rpc('nuke_estimate_current', { p_vehicle_id: vehicleId });
      if (current && typeof current === 'object' && (current as any).estimated_value != null) {
        const c = current as any;
        result.estimate = {
          ...c,
          estimated_value: Number(c.estimated_value),
          value_low: Number(c.value_low),
          value_high: Number(c.value_high),
          confidence_score: c.confidence_score != null ? Number(c.confidence_score) : 0,
          confidence_interval_pct: c.confidence_interval_pct != null ? Number(c.confidence_interval_pct) : 0,
          deal_score: c.deal_score != null ? Number(c.deal_score) : null,
          heat_score: c.heat_score != null ? Number(c.heat_score) : null,
          signal_weights: c.signal_weights ?? {},
          input_count: c.input_count ?? 0,
        } as NukeEstimate;
      } else {
        const { data: est } = await supabase
          .from('nuke_estimates')
          .select('*')
          .eq('vehicle_id', vehicleId)
          .maybeSingle();
        if (est) result.estimate = est as NukeEstimate;
      }

      if (vehicle.make && vehicle.model && vehicle.year) {
        const [{ data: rec }, { data: surv }] = await Promise.all([
          supabase
            .from('record_prices')
            .select('record_price, record_sale_date, previous_record_price, times_record_broken')
            .ilike('make', vehicle.make!)
            .ilike('model', `%${vehicle.model!}%`)
            .lte('year_start', vehicle.year!)
            .gte('year_end', vehicle.year!)
            .maybeSingle(),
          supabase
            .from('survival_rate_estimates')
            .select('total_produced, estimated_surviving, survival_rate, estimation_method, confidence_score')
            .ilike('make', vehicle.make!)
            .ilike('model', `%${vehicle.model!}%`)
            .lte('year_start', vehicle.year!)
            .gte('year_end', vehicle.year!)
            .maybeSingle(),
        ]);
        if (rec) result.record = rec as RecordPrice;
        if (surv) result.survival = surv as SurvivalRate;
      }

      return result;
    },
    enabled: !!vehicleId,
    staleTime: 5 * 60 * 1000,
  });
}

export type { NukeEstimate, RecordPrice, SurvivalRate };
