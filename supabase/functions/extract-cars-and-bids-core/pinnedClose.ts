// Close an already bound, still-open auction from its own saved page.
// The lot URL belongs on the observation and event. Updating the vehicle's
// discovery URL or claiming a second profile's unique listing URL is unnecessary.
export async function pinnedCabClose(db: any, input: {
  vehicleId: string; url: string; lot: string; vin: string; observedAt: string;
  closedAt: string; outcome: string; amount: number; bids: number;
}) {
  const { vehicleId, url, lot, vin, observedAt, closedAt, outcome, amount, bids } = input;
  const time = Date.parse(closedAt);
  if (!/^[A-Z0-9]{11,17}$/.test(vin) || url.split("/")[4] !== lot ||
      !["sold", "reserve_not_met"].includes(outcome) || !(amount > 0) || !(bids > 0) ||
      !(Date.parse(observedAt) > time)) throw Error("Incomplete retained close");

  const one = async (q: any, kind: string, optional = false) => {
    const { data, error } = await q.limit(2);
    if (error || !Array.isArray(data) || data.length > 1 || (!optional && data.length !== 1)) {
      throw Error("Ambiguous retained close " + kind);
    }
    return data[0];
  };
  const v = await one(db.from("vehicles")
    .select("id,vin,listing_url,discovery_url,status,listing_kind,is_public,deleted_at,merged_into_vehicle_id,sale_price,sold_price,winning_bid,sale_date,sale_status,auction_outcome,auction_status,auction_end_date,high_bid")
    .eq("vin", vin).is("deleted_at", null), "vehicle");
  // A timer can end the listing while both exact auction ledgers still
  // show it open. Require its own URL and clock, with no settled outcome.
  const elapsed = v.auction_status === "ended" && v.listing_url === url &&
    Math.abs(Date.parse(v.auction_end_date) - time) <= 3 * 3600000 &&
    (v.sale_status === "ended" || (v.sale_status === "not_sold" && outcome === "reserve_not_met"));
  if (v.id !== vehicleId || v.vin !== vin || v.status !== "active" || !v.is_public || v.listing_kind !== "vehicle" ||
      v.deleted_at || v.merged_into_vehicle_id || v.sale_price != null || v.sale_date ||
      v.sold_price != null || v.winning_bid != null || v.auction_outcome != null || v.sale_status === "sold" ||
      (!elapsed && v.auction_status && !["active", "live"].includes(v.auction_status)) || Number(v.high_bid) > amount ||
      (v.listing_url && v.listing_url !== url) || v.discovery_url?.replace(/\/$/, "").toLowerCase() !== url.toLowerCase()) {
    throw Error("Retained close conflicts with vehicle");
  }
  const a = await one(db.from("auction_events")
    .select("vehicle_id,source_listing_id,source_url,outcome,auction_end_date,total_bids,duplicate_of,merged_from_vehicle_id")
    .eq("source", "cars_and_bids").eq("source_url", url), "auction");
  const e = await one(db.from("vehicle_events")
    .select("vehicle_id,source_listing_id,source_url,source_platform,event_status,final_price,duplicate_of_event_id,merged_from_vehicle_id")
    .eq("vehicle_id", vehicleId), "event");
  if ([a, e].some(x => x.vehicle_id !== vehicleId || x.source_listing_id !== lot || x.source_url !== url || x.merged_from_vehicle_id) ||
      a.duplicate_of || a.outcome !== "live" || Number(a.total_bids) > bids ||
      !(Math.abs(Date.parse(a.auction_end_date) - time) <= 3 * 3600000) ||
      e.source_platform !== "cars_and_bids" || e.event_status !== "active" || e.final_price != null || e.duplicate_of_event_id) {
    throw Error("Retained close conflicts with auction");
  }
  // Old partial attempts may already have written the observation before
  // gap-fill failed. Reuse its original two clocks so the writer's content
  // hash and full receipt check can recognize that exact testimony.
  const prior = await one(db.from("vehicle_observations")
    .select("id,structured_data,extraction_metadata,is_superseded")
    .eq("vehicle_id", vehicleId).eq("source_url", url).eq("source_identifier", lot)
    .eq("kind", "listing").eq("extraction_method", "dom_parse").eq("observed_at", observedAt), "observation", true);
  if (prior?.is_superseded) throw Error("Retained observation superseded");
  const locationClock = prior?.structured_data?.listing_location_observed_at ?? observedAt;
  const extractedClock = prior?.extraction_metadata?.raw?.import_metadata?.extracted_at ?? observedAt;
  if (![locationClock, extractedClock].every(x => Number.isFinite(Date.parse(x)))) throw Error("Invalid observation clock");
  return { locationClock, extractedClock, existingReceipt: prior?.id as string | undefined };
}
