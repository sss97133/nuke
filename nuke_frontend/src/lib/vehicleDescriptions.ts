import { supabase } from './supabase';

export interface VehicleDescription {
  description: string | null;
  description_source: string | null;
  description_generated_at: string | null;
}

const BATCH = 100;

/**
 * Descriptions keyed by vehicle id, through vehicle_descriptions_read: as captured for someone tied to the car, without
 * the seller's phone number or e-mail address for anyone else. Never select vehicles.description from the browser.
 * A car the caller may not read has no entry.
 */
export async function readVehicleDescriptions(ids: string[]): Promise<Map<string, VehicleDescription>> {
  const out = new Map<string, VehicleDescription>();
  for (let i = 0; i < ids.length; i += BATCH) {
    const { data, error } = await supabase.rpc('vehicle_descriptions_read', { p_vehicle_ids: ids.slice(i, i + BATCH) });
    if (error) throw error;
    for (const { vehicle_id, ...rest } of (data ?? []) as Array<VehicleDescription & { vehicle_id: string }>) out.set(vehicle_id, rest);
  }
  return out;
}

/** One car's description, or null when it has none or cannot be read. A failed read is null too: the text is optional there. */
export async function readVehicleDescription(id: string): Promise<string | null> {
  try {
    return (await readVehicleDescriptions([id])).get(id)?.description ?? null;
  } catch (err) {
    console.warn('Vehicle description could not be read:', err);
    return null;
  }
}
