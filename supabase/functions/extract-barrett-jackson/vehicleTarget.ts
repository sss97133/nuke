// Which vehicle a Barrett-Jackson lot is written to.
//
// A caller that already knows the vehicle (a re-land of an auction result that has no vehicle_events episode) passes its
// id. That id wins over the URL, queue and VIN lookups, and it must exist: a forced id never falls through to inserting
// a new vehicle (2026-10-16: a re-land resolved by discovery_url alone would mint a duplicate car whenever the
// vehicle's discovery_url is another URL). The identity guard in saveVehicle still refuses a lot that is a different
// car from the forced vehicle.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The request's vehicle_id when it is a uuid; anything else is no forced vehicle. */
export function forcedVehicleId(body: unknown): string | undefined {
  const v = (body as { vehicle_id?: unknown } | null)?.vehicle_id;
  return typeof v === "string" && UUID.test(v) ? v.toLowerCase() : undefined;
}

export type VehicleTarget =
  | { kind: "forced"; id: string }
  | { kind: "found"; id: string }
  | { kind: "new" };

/**
 * The vehicle to write: the forced id, else the queue row's vehicle, else the vehicle whose discovery_url is the lot,
 * else the VIN match, else a new vehicle. A forced id is never "new".
 */
export function pickVehicleTarget(c: {
  forced?: string;
  queue?: string | null;
  url?: string | null;
  vin?: string | null;
}): VehicleTarget {
  if (c.forced) return { kind: "forced", id: c.forced };
  const found = c.queue || c.url || c.vin;
  return found ? { kind: "found", id: found } : { kind: "new" };
}

/** A forced vehicle that does not exist is refused, never replaced by a new one. */
export class ForcedVehicleMissing extends Error {
  constructor(public vehicleId: string) {
    super(`forced vehicle ${vehicleId} does not exist`);
  }
}

type Read<T> = PromiseLike<{ data: T | null; error: unknown }>;

/** Respect the existing priority. Only a successful empty read may fall
 * through to another key or to creation. */
export async function resolveVehicleTarget(
  forced: string | undefined,
  queue: () => Read<{ vehicle_id: string }>,
  url: () => Read<{ id: string }>,
  vin?: () => Read<{ id: string }>,
): Promise<VehicleTarget> {
  if (forced) return pickVehicleTarget({ forced });
  const queued = await queue();
  if (queued.error || (queued.data !== null && !queued.data?.vehicle_id)) throw new Error("Vehicle queue lookup unavailable");
  if (queued.data?.vehicle_id) return pickVehicleTarget({ queue: queued.data.vehicle_id });
  const discovered = await url();
  if (discovered.error || (discovered.data !== null && !discovered.data?.id)) throw new Error("Listing URL lookup unavailable");
  if (discovered.data?.id) return pickVehicleTarget({ url: discovered.data.id });
  if (!vin) return { kind: "new" };
  const matched = await vin();
  if (matched.error || (matched.data !== null && !matched.data?.id)) throw new Error("VIN lookup unavailable");
  return pickVehicleTarget({ vin: matched.data?.id });
}

export function checkedIdentity<T>(target: VehicleTarget, result: { data: T | null; error: unknown }): T {
  if (result.error) throw new Error("Vehicle identity lookup unavailable");
  if (result.data == null) {
    if (target.kind === "forced") throw new ForcedVehicleMissing(target.id);
    throw new Error("Matched vehicle no longer available");
  }
  return result.data;
}
