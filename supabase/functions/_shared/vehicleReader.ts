/**
 * vehicleReader — which client an API endpoint reads one car with.
 *
 * The endpoints authenticate the caller and then read with the service key, which sees every row. That is right for
 * the service role and for a person tied to the car. Anyone else gets the publishable-key client, so the row policies,
 * private observation shapes and column grants that apply to a signed-out visitor apply to them too. A car they may not
 * see is null, and the endpoint answers exactly as it does for a car that does not exist.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { projectPublishableKey } from "./supabaseKeys.ts";

// deno-lint-ignore no-explicit-any
type Db = any;
export interface Caller { userId: string | null; isServiceRole?: boolean }
export interface VehicleReader { db: Db; tied: boolean }

function publicClient(): Db {
  const key = projectPublishableKey();
  if (!key) throw new Error("publishable key is not configured");
  return createClient(Deno.env.get("SUPABASE_URL")!, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

/** The car a VIN names, through the indexed lookup. A plain `vin` filter scans the table, and `ilike` takes wildcards. */
export async function vehicleIdForVin(service: Db, vin: string): Promise<string | null> {
  const { data, error } = await service.rpc("find_vehicle_by_vin", { p_vin: vin });
  if (error) throw new Error(`VIN lookup failed: ${error.message}`);
  return data ?? null;
}

/** Null when the caller may not see the car. A failed check throws: it never reads as permission. */
export async function vehicleReader(service: Db, caller: Caller, vehicleId: string): Promise<VehicleReader | null> {
  if (caller.isServiceRole) return { db: service, tied: true };
  if (!caller.userId) return null;

  const { data: car, error } = await service
    .from("vehicles")
    .select("is_public, deleted_at, merged_into_vehicle_id, owner_id, user_id, uploaded_by, created_by_user_id")
    .eq("id", vehicleId)
    .maybeSingle();
  if (error) throw new Error(`vehicle access check failed: ${error.message}`);
  if (!car) return null;
  if (car.deleted_at && !car.merged_into_vehicle_id) return null;

  if ([car.owner_id, car.user_id, car.uploaded_by, car.created_by_user_id].includes(caller.userId)) {
    return { db: service, tied: true };
  }
  const access = await service.rpc("vehicle_user_has_access", { p_vehicle_id: vehicleId, p_user_id: caller.userId });
  if (access.error) throw new Error(`vehicle access check failed: ${access.error.message}`);
  if (access.data === true) return { db: service, tied: true };

  return car.is_public === true ? { db: publicClient(), tied: false } : null;
}

/** Seller phone numbers and e-mails are for people tied to the car. Text that cannot be masked is withheld. */
export async function textForReader(service: Db, reader: VehicleReader, text: string | null): Promise<string | null> {
  if (!text || reader.tied) return text;
  const { data, error } = await service.rpc("text_redact_contact", { p_text: text });
  return error ? null : data;
}

/**
 * The same for captured JSON, a list in one call. An item that cannot be masked is withheld as null, never passed raw.
 */
export async function jsonForReader(service: Db, reader: VehicleReader, items: unknown[]): Promise<unknown[]> {
  if (reader.tied || !items.some((i) => i !== null && i !== undefined)) return items;
  const { data, error } = await service.rpc("jsonb_redact_contact", { p_j: items.map((i) => i ?? null) });
  return !error && Array.isArray(data) && data.length === items.length ? data : items.map(() => null);
}

/** Observation rows with their structured_data masked for a reader not tied to the car. */
export async function rowsForReader<T extends { structured_data?: unknown }>(service: Db, reader: VehicleReader, rows: T[] | null): Promise<T[]> {
  const list = rows ?? [];
  const masked = await jsonForReader(service, reader, list.map((r) => r.structured_data));
  return list.map((r, i) => ({ ...r, structured_data: masked[i] }));
}
