// The vehicle an eBay page is written to: the live holder of its VIN, else the vehicle an earlier read of the same page made.
// That second lookup is what lets a page be read twice when a deleted vehicle holds its VIN: the first read made a car
// without the number, and discovery_url is unique, so a second insert could only fail.
import { findVinHolder, liveTarget, reportDeletedTarget } from "../_shared/vinHolder.ts";

// deno-lint-ignore no-explicit-any
export async function pageVehicle(db: any, url: string, vin: string | null | undefined): Promise<{ id: string | null; heldVin: { vin: string; heldBy: string } | null }> {
  const holder = await findVinHolder(db, vin && vin.length >= 11 ? vin : null);
  if (holder.kind === "error") throw new Error(`vin lookup failed: ${holder.message}`);
  if (holder.kind === "live") return { id: holder.id, heldVin: null };
  const heldVin = holder.kind === "deleted" ? { vin: vin!, heldBy: holder.id } : null;
  const { data, error } = await db.from("vehicles").select("id").eq("discovery_url", url).maybeSingle();
  if (error) throw new Error(`listing lookup failed: ${error.message}`);
  const target = await liveTarget(db, data?.id ?? null);
  if (target.deleted) {
    await reportDeletedTarget(db, { url, raised_by: "extract-ebay-motors", vehicle_id: target.deleted });
    throw new Error(`identity refused: the vehicle of ${url} is deleted`);
  }
  return { id: target.id, heldVin };
}
