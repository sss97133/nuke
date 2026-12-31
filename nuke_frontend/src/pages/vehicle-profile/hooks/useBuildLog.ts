import { useState, useCallback, useRef } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';

// ── Types ──

export interface WorkSession {
  date: string;
  title: string;
  work_type: string;
  image_count: number;
  duration_minutes: number;
  total_parts_cost: number;
  has_receipts: boolean;
  work_description: string;
  status: string;
}

export interface WorkDatesResponse {
  vehicle_id: string;
  date_range: { start: string; end: string };
  total_sessions: number;
  total_photos: number;
  total_parts_spend: number;
  sessions: WorkSession[];
}

export interface DayPhoto {
  id: string;
  image_url: string;
  thumbnail_url: string;
  taken_at: string;
  source: string;
  file_name: string;
  area: string | null;
  part: string | null;
  operation: string | null;
  fabrication_stage: string | null;
  image_type: string | null;
  category: string | null;
  caption: string | null;
}

export interface DayReceipt {
  id: string;
  vendor_name: string;
  receipt_date: string;
  total: number;
  total_amount: number;
  items: any[] | null;
  order_number: string | null;
  payment_method: string | null;
}

export interface DayComponentEvent {
  id: string;
  event_type: string;
  event_date: string;
  description: string;
  component_table: string | null;
  cost_cents: number | null;
  work_order_id: string | null;
}

export interface DayLineItem {
  line_number: number;
  task_type: string;
  task_description: string;
  hours_labor: number | null;
  parts_cost_cents: number | null;
  total_cost_cents: number | null;
  status: string;
  notes: string | null;
}

export interface DaySessionInfo {
  id: string;
  title: string;
  session_date: string;
  start_time: string | null;
  end_time: string | null;
  duration_minutes: number;
  work_type: string;
  work_description: string;
  status: string;
  total_parts_cost: number;
  total_labor_cost: number;
  total_job_cost: number;
  image_count: number;
}

export interface DailyReceipt {
  receipt_date: string;
  /** when the day began and ended where the car was */
  day_start?: string;
  day_end?: string;
  vehicle: any;
  work_session: DaySessionInfo | null;
  photos: DayPhoto[];
  photo_count: number;
  receipts: DayReceipt[];
  parts_count: number;
  parts_total: number;
  component_events: DayComponentEvent[];
  line_items: DayLineItem[];
  /** True when the reader masked every amount for this caller (money is the owner's). */
  money_masked?: boolean;
  summary: {
    has_photos: boolean;
    has_parts: boolean;
    has_events: boolean;
    has_session: boolean;
    activity_level: string;
  };
}

// ── Hook ──

export function useBuildLog(vehicleId: string | undefined) {
  // Use React Query for initial workDates fetch
  const { data: workDates, isLoading: loading, error: queryError } = useQuery({
    queryKey: ['build-log', vehicleId],
    queryFn: async () => {
      if (!vehicleId) return null;
      const { data, error: rpcError } = await supabase.rpc('get_vehicle_work_dates', {
        p_vehicle_id: vehicleId,
      });
      if (rpcError) throw rpcError;
      return (data as WorkDatesResponse) ?? null;
    },
    enabled: !!vehicleId && vehicleId.length >= 20,
    staleTime: 10 * 60 * 1000, // 10 min
  });

  // Cache for day details — stays as local state (loaded on demand by user click)
  const [dayDetails, setDayDetails] = useState<Record<string, DailyReceipt>>({});
  const [loadingDays, setLoadingDays] = useState<Set<string>>(new Set());
  const loadedRef = useRef<Set<string>>(new Set());

  const loadDayDetail = useCallback(async (date: string) => {
    if (!vehicleId || loadedRef.current.has(date)) return;
    loadedRef.current.add(date);
    setLoadingDays(prev => new Set(prev).add(date));

    try {
      const { data, error: rpcError } = await supabase.rpc('get_daily_work_receipt', {
        p_vehicle_id: vehicleId,
        p_date: date,
      });
      if (rpcError) throw rpcError;
      setDayDetails(prev => ({ ...prev, [date]: data as DailyReceipt }));
    } catch {
      // Allow retry
      loadedRef.current.delete(date);
    } finally {
      setLoadingDays(prev => {
        const next = new Set(prev);
        next.delete(date);
        return next;
      });
    }
  }, [vehicleId]);

  return {
    workDates: workDates ?? null,
    loading,
    error: queryError?.message ?? null,
    dayDetails,
    loadingDays,
    loadDayDetail,
  };
}
