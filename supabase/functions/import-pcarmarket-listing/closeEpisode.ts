import { clocksLocked } from "../_shared/vehicleEventWrite.ts";

export const SETTLE_WRITER = "import-pcarmarket-listing:settle";
export interface EpisodeClose {
  status: "sold" | "reserve_not_met" | "ended";
  amount?: number;
  endedAt?: string;
  basis: string;
  /** The page or stored reading the close was read from. */
  source: string;
  /** What else metadata.settled keeps: why there is no result, and the evidence. */
  detail?: Record<string, unknown>;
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
    metadata: { ...meta, settled: { writer: SETTLE_WRITER, at: now, basis: close.basis, source: close.source, ...close.detail },
      ...(corrected.length ? { clock_corrections: [...(Array.isArray(meta.clock_corrections) ? meta.clock_corrections : []), ...corrected] } : {}) },
  };
  const { data: done, error: writeError } = await db.from("vehicle_events").update(patch).eq("id", id).eq("event_status", "active").eq("updated_at", live.updated_at).select("id");
  if (writeError) throw new Error(`episode write failed: ${writeError.message}`);
  return done?.length ? "closed" : "changed_meanwhile";
}

export const GONE_DAYS = 3;
export interface GonePage { since: string; until: string; days: Record<string, number> }
/**
 * Both of the lot's addresses answered 404 or 410 on at least three separate UTC days since either last loaded, by the archived
 * reads (archiveFetch keeps each one). One bad day at the house, or one address of the two, is not a page that is gone.
 */
export async function pageGone(db: any, addresses: string[]): Promise<GonePage | null> {
  const days: Record<string, number> = {};
  const seen: string[] = [];
  for (const address of addresses) {
    const { data, error } = await db.from("listing_page_snapshots").select("http_status, fetched_at").eq("listing_url", address)
      .in("http_status", [200, 404, 410]).order("fetched_at", { ascending: false }).limit(200);
    if (error) throw new Error(`archived reads failed: ${error.message}`);
    const loaded = (data ?? []).findIndex((r: any) => r.http_status === 200);
    const gone: string[] = (data ?? []).slice(0, loaded < 0 ? undefined : loaded).map((r: any) => String(r.fetched_at));
    days[address] = new Set(gone.map((t) => t.slice(0, 10))).size;
    if (days[address] < GONE_DAYS) return null;
    seen.push(...gone);
  }
  seen.sort();
  return seen.length ? { since: seen[0], until: seen[seen.length - 1], days } : null;
}

/** The newest stored reading of this lot's own page that states a sale. A stored result beats "unknown". */
export async function storedSale(db: any, vehicleId: string, sourceUrl: string): Promise<{ id: string; amount: number; observedAt: string } | null> {
  const { data, error } = await db.from("vehicle_observations").select("id, observed_at, structured_data").eq("vehicle_id", vehicleId)
    .eq("source_url", sourceUrl).eq("kind", "listing").eq("is_superseded", false).order("observed_at", { ascending: false }).limit(20);
  if (error) throw new Error(`stored readings failed: ${error.message}`);
  const o = (data ?? []).find((r: any) => r.structured_data?.sale_status === "sold" && Number(r.structured_data?.sale_price) > 0);
  return o ? { id: o.id, amount: Number(o.structured_data.sale_price), observedAt: o.observed_at } : null;
}
