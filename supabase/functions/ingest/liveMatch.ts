/**
 * The vehicles ingest's match tiers find, checked before anything is written: a merged one answers with its live keeper, a
 * deleted one is never used. A tier that finds only a deleted vehicle does not end the search, because a later tier may hold
 * the live car; when none does, refuse() files the listing and throws, so a listing whose own vehicle was deleted is neither
 * written there nor minted again. A VIN held only by a deleted vehicle is no match at all (see _shared/vinHolder.ts).
 */
import { deletedTargetMessage, findVinHolder, heldVinObservation, reportDeletedTarget, reportHeldVin, vehicleState } from "../_shared/vinHolder.ts";
import { listingIdInQuery } from "../_shared/urlNormalization.ts";
import type { ObservationInput, WriteResult } from "../_shared/observationWriter.ts";

// deno-lint-ignore no-explicit-any
type Db = any;

/** The listing's own vehicle is deleted. The message starts with "identity refused", which the poller's ledger reads. */
export class DeletedMatch extends Error {}

/**
 * The vehicle whose listing_url has this listing's key (normalize_listing_url_key), or null. The key drops the query, so a house that
 * names its lot there has one key for its whole catalog and would answer every lot with the same car: those are not asked.
 * 2027-01-01: seven McCormick's lots landed on a 2015 Corvette that holds an earlier lot's address.
 */
export async function vehicleByListingKey(db: Db, url: string): Promise<string | null> {
  if (listingIdInQuery(url)) return null;
  const read = await db.rpc("vehicle_for_listing_key", { p_url: url });
  if (read.error) console.error("vehicle_for_listing_key error (falling back to the raw url):", read.error.message);
  return typeof read.data === "string" ? read.data : null;
}

export function liveMatcher(db: Db) {
  let deleted: string | null = null;
  return {
    /** The first live vehicle of these. Throws on a failed read: "no vehicle" would mint a duplicate. */
    async live(ids: (string | null | undefined)[]): Promise<string | null> {
      for (const id of new Set(ids.filter((v): v is string => !!v))) {
        const s = await vehicleState(db, id);
        if (s.kind === "error") throw new Error(`vehicle check failed: ${s.message}`);
        if (s.kind === "live") return s.id;
        if (s.kind === "deleted") deleted ??= s.id;
      }
      return null;
    },
    /** The live car with this VIN. Several live rows with one 17-character VIN are one car entered twice: take the same one every time. */
    async byVin(vin: string): Promise<string | null> {
      const h = await findVinHolder(db, vin);
      if (h.kind === "error") throw new Error(`vin lookup failed: ${h.message}`);
      if (h.kind === "ambiguous") return vin.trim().length === 17 ? [...h.ids].sort()[0] : null;
      return h.kind === "live" ? h.id : null;
    },
    /** Called when no tier found a live vehicle, before one is created. */
    async refuse(url: string | null | undefined): Promise<void> {
      if (!deleted) return;
      if (url) await reportDeletedTarget(db, { url, raised_by: "ingest", vehicle_id: deleted });
      throw new DeletedMatch(deletedTargetMessage(url ?? "without a url"));
    },
  };
}

/** For a landing that keeps its source observation when no vehicle can take it (McCormick's, Vicari). */
export async function vehicleOrNone(match: Promise<{ vehicleId: string; isNew: boolean }>): Promise<{ vehicleId: string | null; isNew: boolean }> {
  try {
    return await match;
  } catch (e) {
    if (e instanceof DeletedMatch) return { vehicleId: null, isNew: false };
    throw e;
  }
}

/** The VIN this car landed without: filed as a pair, and kept on the car as a cited claim. Never throws. */
export async function keepHeldVin(
  db: Db, write: (db: Db, input: ObservationInput) => Promise<WriteResult>,
  o: { vehicleId: string; vin: string; heldBy: string; url: string | null | undefined; platform: string | null | undefined },
): Promise<void> {
  if (!o.url) { console.error(`[ingest] ${o.vehicleId} landed without VIN ${o.vin}: deleted vehicle ${o.heldBy} holds it`); return; }
  await reportHeldVin(db, { url: o.url, raised_by: "ingest", vin: o.vin, heldBy: o.heldBy, vehicle_id: o.vehicleId });
  // McCormick's lands every stated field, the VIN included, as its own observation.
  if (!o.platform || o.platform === "mccormicks") return;
  try {
    const r = await write(db, {
      writer: "ingest", vehicleId: o.vehicleId, source: { platform: o.platform, url: o.url }, fields: { vin: o.vin },
      ...heldVinObservation(o.vin), observationKind: "listing", extractionMethod: "ingest_held_vin", rawData: { vin: o.vin, vin_held_by: o.heldBy },
    } as ObservationInput);
    if (r.errors.length) console.error(`[ingest] held VIN evidence ${o.vehicleId}: ${r.errors[0]}`);
  } catch (e) {
    console.error(`[ingest] held VIN evidence ${o.vehicleId}: ${e instanceof Error ? e.message : String(e)}`);
  }
}
