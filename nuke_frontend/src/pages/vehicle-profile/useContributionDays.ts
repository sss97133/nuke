import { useEffect, useState } from 'react';
import { createViewerScopedInflight } from '../../lib/viewerScopedInflight';
import { supabase } from '../../lib/supabase';

/** One row of get_vehicle_days: a day, where the car was, with its photos, work, events or paper counted. A photo row also has its first and last photo. */
export type ContributionDay = { day: string; kind: string; n: number; first_at?: string | null; last_at?: string | null };
type VehicleDays = { days: ContributionDay[]; state: 'reading' | 'ready' | 'unavailable' };
const NO_DAYS: ContributionDay[] = [];

// The header and calendar mount separately. Share only overlapping work for
// the same viewer. Once the last reader leaves, a return visit starts fresh
// even if the old response has not arrived.
const newVisit = () => ({ users: 0, read: createViewerScopedInflight<ContributionDay[]>() });
const visits = new Map<string, ReturnType<typeof newVisit>>();

export function useVehicleDays(vehicleId: string | undefined): VehicleDays {
  const [read, setRead] = useState<VehicleDays & { vehicleId: string | undefined }>(() => ({ vehicleId, days: NO_DAYS, state: 'reading' }));
  if (read.vehicleId !== vehicleId) setRead({ vehicleId, days: NO_DAYS, state: 'reading' });
  useEffect(() => {
    if (!vehicleId) return;
    let cancelled = false;
    const visit = visits.get(vehicleId) ?? newVisit();
    visits.set(vehicleId, visit);
    visit.users++;
    visit.read(supabase, vehicleId, async () => {
      const { data, error } = await supabase.rpc('get_vehicle_days', { p_vehicle_id: vehicleId });
      if (error) throw error;
      return Array.isArray(data) ? data as ContributionDay[] : [];
    }).then(days => {
      if (!cancelled) setRead({ vehicleId, days, state: 'ready' });
    }).catch(error => {
      if (cancelled) return;
      console.warn('[vehicle days]', error.message);
      setRead({ vehicleId, days: NO_DAYS, state: 'unavailable' });
    });
    return () => {
      cancelled = true;
      if (--visit.users === 0) visits.delete(vehicleId);
    };
  }, [vehicleId]);
  return read.vehicleId === vehicleId ? read : { days: NO_DAYS, state: 'reading' };
}

export const useContributionDays = (vehicleId: string | undefined): ContributionDay[] => useVehicleDays(vehicleId).days;
