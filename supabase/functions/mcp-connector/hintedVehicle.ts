/**
 * The car a photo hint names, or none. A VIN decides alone: only its live holder is the car. Without a VIN, year, make
 * and model must name exactly one live car. Anything less leaves the photos unassigned, which the caller can fix with
 * vehicle_id; photos filed on a guessed car cannot be told apart from right ones later.
 */
import { findVinHolder } from "../_shared/vinHolder.ts";

export interface VehicleHint { year?: number; make?: string; model?: string; vin?: string; color?: string }
export interface HintedVehicle { id: string | null; reason: string | null }

const none = (reason: string): HintedVehicle => ({ id: null, reason });
const literal = (s: string) => s.replace(/[\\%_]/g, (c) => `\\${c}`);

// deno-lint-ignore no-explicit-any
export async function hintedVehicle(db: any, hint: VehicleHint): Promise<HintedVehicle> {
  const vin = String(hint.vin ?? "").trim();
  if (vin) {
    const holder = await findVinHolder(db, vin);
    if (holder.kind === "live") return { id: holder.id, reason: null };
    return none(holder.kind === "error" ? "the VIN could not be looked up" : holder.kind === "ambiguous" ? "several cars hold that VIN" : "no live car holds that VIN");
  }
  const make = String(hint.make ?? "").trim(), model = String(hint.model ?? "").trim();
  if (!hint.year || !make || !model) return none("a match needs a VIN, or year, make and model");
  const { data, error } = await db.from("vehicles").select("id").eq("year", hint.year).ilike("make", literal(make))
    .ilike("model", `%${literal(model)}%`).is("deleted_at", null).is("merged_into_vehicle_id", null).limit(2);
  if (error) return none("the car could not be looked up");
  if (data?.length === 1) return { id: data[0].id, reason: null };
  return none(data?.length ? "several cars match that year, make and model" : "no car matches that year, make and model");
}
