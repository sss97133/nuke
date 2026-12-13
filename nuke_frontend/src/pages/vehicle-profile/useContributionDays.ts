import { useEffect, useState } from 'react';
import { createViewerScopedInflight } from '../../lib/viewerScopedInflight';
import { supabase } from '../../lib/supabase';

/** One row of get_vehicle_contribution_days: a day the vehicle has photos, work or paper on, with the count. */
export type ContributionDay = { day: string; kind: string; n: number };

// The header and calendar mount separately. Share only overlapping work for
// the same viewer. Once the last reader leaves, a return visit starts fresh
// even if the old response has not arrived.
const newVisit = () => ({ users: 0, read: createViewerScopedInflight<ContributionDay[]>() });
const visits = new Map<string, ReturnType<typeof newVisit>>();

export function useContributionDays(vehicleId: string | undefined): ContributionDay[] {
  const [read, setRead] = useState<{ vehicleId: string | undefined; values: ContributionDay[] }>(() => ({ vehicleId, values: [] }));
  if (read.vehicleId !== vehicleId) setRead({ vehicleId, values: [] });
  useEffect(() => {
    if (!vehicleId) return;
    let cancelled = false;
    const visit = visits.get(vehicleId) ?? newVisit();
    visits.set(vehicleId, visit);
    visit.users++;
    visit.read(supabase, vehicleId, async () => {
      const { data, error } = await supabase.rpc('get_vehicle_contribution_days', { p_vehicle_id: vehicleId });
      if (error) throw error;
      return Array.isArray(data) ? data as ContributionDay[] : [];
    }).then(values => {
      if (!cancelled) setRead({ vehicleId, values });
    }).catch(error => {
      if (!cancelled) console.warn('[contribution days]', error.message);
    });
    return () => {
      cancelled = true;
      if (--visit.users === 0) visits.delete(vehicleId);
    };
  }, [vehicleId]);
  return read.vehicleId === vehicleId ? read.values : [];
}
