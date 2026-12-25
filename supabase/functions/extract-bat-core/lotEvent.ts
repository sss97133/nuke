export interface LotEvent { id: string; vehicle_id: string; source_url: string; duplicate_of: string | null; created_at: string }

const slugOf = (url: unknown) => String(url ?? "").match(/bringatrailer\.com\/listing\/([^/?#]+)/i)?.[1].toLowerCase() ?? null;
const fullVin = (vin: unknown) => { const v = String(vin ?? "").trim().toUpperCase(); return v.length === 17 ? v : null; };

/** The lot's one auction event, on the page's car or on the car its monitor or stub holds; null when there is none yet.
 * The live writer (ingest_bat_live_events) makes the event on the monitor's car before the page's VIN is known. An event
 * already on the page's car is kept first, so re-reading a lot that was split earlier moves nothing. A car that is deleted
 * or has another full VIN is not this lot's. A failed read throws: a guess here would make the lot's second event. */
// deno-lint-ignore no-explicit-any
export async function findBatLotEvent(db: any, args: {
  url: string; vehicleId: string; vin: string | null; otherVehicleIds: (string | null | undefined)[];
}): Promise<LotEvent | null> {
  const slug = slugOf(args.url);
  if (!slug) throw new Error("BaT lot event lookup needs a listing URL");
  let ids = [args.vehicleId];
  const others = [...new Set(args.otherVehicleIds)].filter((id): id is string => !!id && id !== args.vehicleId);
  if (others.length) {
    const { data, error } = await db.from("vehicles").select("id,vin,deleted_at").in("id", [args.vehicleId, ...others]);
    if (error) throw new Error(`BaT lot event cars lookup failed: ${error.message}`);
    // deno-lint-ignore no-explicit-any
    const cars: any[] = data ?? [];
    const vin = fullVin(args.vin) ?? fullVin(cars.find((c) => c.id === args.vehicleId)?.vin);
    ids = ids.concat(cars.filter((c) => c.id !== args.vehicleId && !c.deleted_at
      && (!vin || !fullVin(c.vin) || fullVin(c.vin) === vin)).map((c) => c.id));
  }
  const { data, error } = await db.from("auction_events").select("id,vehicle_id,source_url,duplicate_of,created_at").in("vehicle_id", ids);
  if (error) throw new Error(`BaT lot event lookup failed: ${error.message}`);
  const events = ((data ?? []) as LotEvent[]).filter((e) => slugOf(e.source_url) === slug);
  const rank = (e: LotEvent) => e.vehicle_id !== args.vehicleId ? 2 : e.source_url !== args.url ? 1 : 0;
  events.sort((a, b) => rank(a) - rank(b) || Number(!!a.duplicate_of) - Number(!!b.duplicate_of)
    || Date.parse(a.created_at) - Date.parse(b.created_at) || (a.id < b.id ? -1 : 1));
  return events[0] ?? null;
}
