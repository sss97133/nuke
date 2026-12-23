/**
 * Listing episodes as a writer may use them: an episode on a merged vehicle answers with the live keeper, one on a deleted
 * vehicle is left out and named in `dead` (reportDeletedTarget files it). Throws on a failed read: "no episode" would land
 * the listing a second time. Rows without a vehicle pass through. Tested in heldVin.test.ts.
 */
import { vehicleState } from "../_shared/vinHolder.ts";

export interface DeadEpisode<E> { episode: E; vehicleId: string }

// deno-lint-ignore no-explicit-any
export async function onLiveVehicles<E extends { vehicle_id?: any }>(db: any, episodes: E[], signal?: () => AbortSignal): Promise<{ live: E[]; dead: DeadEpisode<E>[] }> {
  const ids = [...new Set(episodes.map((e) => e.vehicle_id).filter(Boolean))] as string[];
  const live = new Set<string>(), keeper = new Map<string, string>();
  for (let i = 0; i < ids.length; i += 100) {
    let query = db.from("vehicles").select("id,status,deleted_at,merged_into_vehicle_id").in("id", ids.slice(i, i + 100));
    if (signal) query = query.abortSignal(signal());
    const { data, error } = await query;
    if (error) throw new Error(`episode vehicles read failed: ${error.message}`);
    for (const v of data ?? []) if (!v.deleted_at && !v.merged_into_vehicle_id && v.status !== "merged" && v.status !== "deleted") live.add(v.id);
  }
  // Rare (0 of 767 sampled eBay episodes on 2026-12-23), so one read each.
  for (const id of ids.filter((v) => !live.has(v))) {
    const s = await vehicleState(db, id);
    if (s.kind === "error") throw new Error(`episode vehicle check failed: ${s.message}`);
    if (s.kind === "live") keeper.set(id, s.id);
  }
  const out: E[] = [], dead: DeadEpisode<E>[] = [];
  for (const e of episodes) {
    if (!e.vehicle_id || live.has(e.vehicle_id)) out.push(e);
    else if (!keeper.has(e.vehicle_id)) dead.push({ episode: e, vehicleId: e.vehicle_id });
  }
  // The keeper's own episode of a listing wins over the one still on the merged row.
  const key = (e: E) => { const r = e as { source_listing_id?: unknown; source_url?: unknown }; return `${e.vehicle_id}|${r.source_listing_id ?? r.source_url ?? ""}`; };
  const have = new Set(out.map(key));
  for (const e of episodes) {
    const to = e.vehicle_id && keeper.get(e.vehicle_id);
    if (!to) continue;
    const moved = { ...e, vehicle_id: to };
    if (!have.has(key(moved))) { have.add(key(moved)); out.push(moved); }
  }
  return { live: out, dead };
}
