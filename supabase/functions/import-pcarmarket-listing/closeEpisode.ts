import { clocksLocked } from "../_shared/vehicleEventWrite.ts";

export const SETTLE_WRITER = "import-pcarmarket-listing:settle";
export interface EpisodeClose {
  status: "sold" | "reserve_not_met" | "ended";
  amount?: number;
  endedAt?: string;
  basis: string;
  /** The page or stored reading the close was read from. */
  source: string;
}

/**
 * The row is marked as something other than a car. Sale readers (comp_eligible_vehicle_events, mv_source_episodes) leave out
 * only 'non_vehicle_item', so a sold kids' car whose row still says 'vehicle' would count as a car sale: it waits for its marking.
 */
export async function saysNotACar(db: any, vehicleId: string): Promise<boolean> {
  const { data, error } = await db.from("vehicles").select("listing_kind").eq("id", vehicleId).maybeSingle();
  if (error) throw new Error(`listing_kind read failed: ${error.message}`);
  return data?.listing_kind === "non_vehicle_item";
}

/**
 * Close one still-active episode by its id. Only its status, price and clocks change; no vehicle and no auction_events row is
 * written. A clock already on file that the page contradicts is replaced, and the old value stays in metadata.clock_corrections.
 * A clock the supersession writer locked is left alone. An episode another writer changed since it was read is not written.
 */
export async function closeEpisode(db: any, id: string, isThisLot: (sourceUrl: string) => boolean, close: EpisodeClose, now = new Date().toISOString()): Promise<"closed" | "changed_meanwhile" | "address_mismatch"> {
  const { data: live, error } = await db.from("vehicle_events").select("id, source_url, event_status, ended_at, sold_at, metadata, updated_at").eq("id", id).maybeSingle();
  if (error) throw new Error(`episode read failed: ${error.message}`);
  if (!live || live.event_status !== "active") return "changed_meanwhile";
  if (!isThisLot(live.source_url ?? "")) return "address_mismatch";

  const meta = live.metadata ?? {};
  const lockedFields = meta.clock_locked_by_supersession?.fields;
  const locked = (f: string) => Array.isArray(lockedFields) ? lockedFields.includes(f) : clocksLocked(meta);
  const clocks: Record<string, string> = {};
  if (close.endedAt && !locked("ended_at")) clocks.ended_at = close.endedAt;
  if (close.status === "sold" && close.endedAt && !locked("sold_at")) clocks.sold_at = close.endedAt;
  const corrected = Object.entries(clocks)
    .filter(([f, v]) => live[f] && Date.parse(live[f]) !== Date.parse(v))
    .map(([field, value]) => ({ field, was: live[field], now: value, at: now, source: close.source, writer: SETTLE_WRITER }));

  const patch: Record<string, unknown> = {
    event_status: close.status, ...clocks, updated_at: now,
    ...(close.amount ? { current_price: close.amount, ...(close.status === "sold" ? { final_price: close.amount } : {}) } : {}),
    metadata: { ...meta, settled: { writer: SETTLE_WRITER, at: now, basis: close.basis, source: close.source },
      ...(corrected.length ? { clock_corrections: [...(Array.isArray(meta.clock_corrections) ? meta.clock_corrections : []), ...corrected] } : {}) },
  };
  const { data: done, error: writeError } = await db.from("vehicle_events").update(patch).eq("id", id).eq("event_status", "active").eq("updated_at", live.updated_at).select("id");
  if (writeError) throw new Error(`episode write failed: ${writeError.message}`);
  return done?.length ? "closed" : "changed_meanwhile";
}
