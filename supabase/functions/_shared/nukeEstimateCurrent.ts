// The active pricing model's estimate (pricing_config.active_estimate_model; v2 since 2026-12-02), read through
// public.nuke_estimate_current / nuke_estimate_current_many: the same row vehicle_valuation_feed and hero_deals
// serve, so every surface agrees. Callers fall back to the legacy nuke_estimates (v1) row only when this is null.
// deal_gate_reason says why a row carries no deal label (e.g. mileage_unknown, low_confidence).

// deno-lint-ignore no-explicit-any
type Db = any;
export type CurrentEstimate = Record<string, unknown> & { vehicle_id: string; estimated_value: number | null };

export async function readEstimateCurrent(db: Db, vehicleId: string): Promise<CurrentEstimate | null> {
  const { data, error } = await db.rpc("nuke_estimate_current", { p_vehicle_id: vehicleId });
  if (error || !data || typeof data !== "object" || data.estimated_value == null) return null;
  return data as CurrentEstimate;
}

export async function readEstimatesCurrentMany(db: Db, vehicleIds: string[]): Promise<Map<string, CurrentEstimate>> {
  const out = new Map<string, CurrentEstimate>();
  for (let i = 0; i < vehicleIds.length; i += 500) {
    const { data, error } = await db.rpc("nuke_estimate_current_many", { p_vehicle_ids: vehicleIds.slice(i, i + 500) });
    if (error || !Array.isArray(data)) continue;
    for (const row of data) {
      const r = (row?.nuke_estimate_current_many ?? row) as CurrentEstimate;
      if (r?.vehicle_id && r.estimated_value != null) out.set(r.vehicle_id, r);
    }
  }
  return out;
}
