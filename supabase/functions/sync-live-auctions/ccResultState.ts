/**
 * Fold Collecting Cars "not sold" results into the lot's episode.
 *
 * ccResultObservations already lands a keyed sale_result observation for every followed lot that closed
 * (`collecting-cars-result:<auctionId>:sold|not_sold`), but nothing carried it to vehicle_events: on 2026-12-09, 644 CC
 * episodes were still 'active' past their end, 630 of them with a result observation held. A sold result is settled by
 * the house's sold index writer; this fold writes only the other outcome, and only when no sold result exists for the
 * same auction. The house drops an unsold lot from its public index (a lot can still sell days after the close, e.g.
 * auction 95070 closed 12-07 and sold 12-09), so the fold waits 72 h after the close and leaves the price unverified:
 * the high bid is the board's last read, labelled high_bid_unsold, and metadata.cc_not_sold cites the observation.
 * A later sold result still settles the row (its writer only skips episodes already 'sold').
 */
import { writeVehicleEventByKey } from "../_shared/vehicleEventWrite.ts";

const PLATFORM = "collecting_cars";
const WRITER = "sync-live-auctions:cc-result-settle";
export const CC_NOT_SOLD_WAIT_MS = 72 * 3_600_000;

type Event = { id: string; vehicle_id: string; source_url: string; source_listing_id: string; event_type: string; event_status: string;
  ended_at: string | null; sold_at: string | null; identity_check: string | null; source_suspect: string[] | null; metadata: any };
type Observation = { id: string; vehicle_id: string; source_identifier: string; source_url: string; observed_at: string;
  structured_data: any; is_superseded: boolean };

/** The episode row for a not-sold result, or the reason it cannot be written. Pure. */
export function ccNotSoldRow(e: Event, results: Observation[], now: number, runId: string):
  { row: Record<string, unknown>; observedAt: string } | { skip: "sold_result" | "no_result" | "refused" | "waiting" } {
  const aid = String(e.metadata?.auction_id ?? "");
  if (!/^\d+$/.test(aid)) return { skip: "refused" };
  const mine = results.filter(o => o.vehicle_id === e.vehicle_id && o.is_superseded === false
    && o.source_identifier.startsWith(`collecting-cars-result:${aid}:`));
  if (mine.some(o => o.source_identifier === `collecting-cars-result:${aid}:sold`)) return { skip: "sold_result" };
  const notSold = mine.filter(o => o.source_identifier === `collecting-cars-result:${aid}:not_sold`);
  if (notSold.length === 0) return { skip: "no_result" };
  const o = notSold[0], f = o.structured_data ?? {};
  const end = Date.parse(e.ended_at ?? ""), closed = Date.parse(f.auction_end_date ?? o.observed_at);
  if (notSold.length > 1 || e.event_type !== "auction" || e.event_status !== "active" || e.sold_at != null
    || e.identity_check === "mismatch" || (e.source_suspect?.length ?? 0) > 0 || o.source_url !== e.source_url
    || String(f.auction_id) !== aid || f.auction_outcome !== "not_sold" || f.sale_price != null
    || !Number.isFinite(end) || !Number.isFinite(closed) || Math.abs(closed - end) > 86_400_000) return { skip: "refused" };
  if (now - Math.max(end, closed) < CC_NOT_SOLD_WAIT_MS) return { skip: "waiting" };
  const bid = typeof f.final_bid === "number" && Number.isFinite(f.final_bid) && f.final_bid > 0 ? f.final_bid : null;
  const cur = typeof f.currency === "string" && /^[A-Z]{3}$/.test(f.currency) ? f.currency : null;
  const row: Record<string, unknown> = {
    vehicle_id: e.vehicle_id, source_platform: PLATFORM, source_listing_id: e.source_listing_id, source_url: e.source_url,
    event_type: "auction", event_status: "unsold",
    price_kind: "high_bid_unsold", price_kind_source: `${WRITER}: sale_result observation ${o.id}`,
    // No sale_outcome: the sold-index writer does not clear it, so a lot that sells later would carry no_sale on a sold row.
    metadata: { cc_not_sold: { observation_id: o.id, auction_id: aid, run_id: runId, final_bid: bid, currency: cur,
      basis: `${f.basis ?? "absent from the house's sold index after the close"}; unchanged ${Math.round(CC_NOT_SOLD_WAIT_MS / 3_600_000)} h after the close`,
      final_bid_read_at: f.final_bid_read_at ?? null, settled_at: new Date(now).toISOString() } },
  };
  if (bid != null && cur) { row.high_bid = bid; row.high_bid_currency = cur; }
  return { row, observedAt: o.observed_at };
}

/** Bounded fold: oldest closes first, at most `maxWrites` writes, stops at the deadline. */
export async function settleCcNotSold(db: any, deadline: number, maxWrites = 15, writer = writeVehicleEventByKey) {
  const out = { candidates: 0, settled: 0, sold_result: 0, no_result: 0, waiting: 0, refused: 0, deferred: 0, errors: [] as string[] };
  const signal = () => AbortSignal.timeout(Math.max(1, Math.min(5000, deadline - Date.now())));
  if (Date.now() >= deadline - 1000) return out;
  try {
    const now = Date.now(), runId = `${WRITER}:${new Date(now).toISOString().slice(0, 10)}:${crypto.randomUUID()}`;
    const src = await db.from("observation_sources").select("id").eq("slug", "collecting-cars").maybeSingle().abortSignal(signal());
    if (src.error || !src.data?.id) throw Error("CC result source unavailable");
    const ev = await db.from("vehicle_events")
      .select("id,vehicle_id,source_url,source_listing_id,event_type,event_status,ended_at,sold_at,identity_check,source_suspect,metadata")
      .eq("source_platform", PLATFORM).eq("event_status", "active").not("source_listing_id", "is", null)
      .lt("ended_at", new Date(now - CC_NOT_SOLD_WAIT_MS).toISOString())
      .order("ended_at", { ascending: true }).order("id", { ascending: true }).limit(1000).abortSignal(signal());
    if (ev.error) throw Error(`CC result candidates: ${ev.error.message}`);
    const events = (ev.data ?? []) as Event[];
    out.candidates = events.length;
    // Read results 100 episodes at a time and stop once the writes are spoken for: rows this fold never writes (a sold
    // result waiting for its writer, no result, refused) cannot hold the head of the queue.
    let writes = 0;
    for (let i = 0; i < events.length && writes < maxWrites && Date.now() < deadline - 1500; i += 100) {
      const chunk = events.slice(i, i + 100);
      const obs = await db.from("vehicle_observations")
        .select("id,vehicle_id,source_identifier,source_url,observed_at,structured_data,is_superseded")
        .eq("source_id", src.data.id).eq("kind", "sale_result").eq("is_superseded", false)
        .in("vehicle_id", [...new Set(chunk.map(e => e.vehicle_id))]).limit(1000).abortSignal(signal());
      if (obs.error || obs.data?.length === 1000) throw Error("CC result observations: bounded read failed");
      for (const e of chunk) {
        const plan = ccNotSoldRow(e, (obs.data ?? []) as Observation[], now, runId);
        if ("skip" in plan) { out[plan.skip]++; continue; }
        if (writes >= maxWrites || Date.now() >= deadline - 1000) { out.deferred++; continue; }
        writes++;
        const r = await writer(db, plan.row as any, { writer: WRITER, runId, sourceObservedAt: plan.observedAt, compactMetadataCas: true });
        if (r.action === "updated" || r.action === "updated_clock_locked") out.settled++;
        else if (r.action === "inserted") { out.refused++; out.errors.push(`${e.id}: unexpected insert`); }
        else { out.refused++; out.errors.push(`${e.id}: ${r.action === "skipped" ? r.reason : r.action === "error" ? r.error : r.action}`.slice(0, 200)); }
      }
    }
  } catch (err) { out.errors.push(String((err as Error).message).slice(0, 200)); }
  out.errors = out.errors.slice(0, 10);
  return out;
}
