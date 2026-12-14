import { type ArchivedGallery, saveCabGallery } from "../extract-cars-and-bids-core/cabGallery.ts";

type Client = Parameters<typeof saveCabGallery>[0];

async function one(query: any, label: string) {
  const { data, error } = await query.limit(2);
  if (error || !Array.isArray(data) || data.length !== 1) throw new Error("Missing or ambiguous " + label);
  return data[0];
}

// The v2 archive is JSON framed as HTML, never a rendered page. Repair only
// the truncation in cab-api-sync:v2. Nothing in this path fetches a source,
// rewrites the result, merges vehicles or takes caller-supplied media URLs.
export async function replayCabGallery(db: Client, snapshotId: string, observationId: string, commit: boolean) {
  if (![snapshotId, observationId].every(v => typeof v === "string" && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(v))) {
    throw new Error("Expected retained snapshot and observation IDs");
  }
  const s = await one(db.from("listing_page_snapshots")
    .select("id,listing_url,metadata,html,html_sha256").eq("id", snapshotId).eq("success", true)
    .eq("http_status", 200).eq("platform", "carsandbids").eq("fetch_method", "cab_v2_api"), "archive");
  const url = s.listing_url;
  const id = url?.match(/^https:\/\/carsandbids\.com\/auctions\/([a-zA-Z0-9]+)\/[^/?#]+$/)?.[1];
  if (!id || s.metadata?.auction_id !== id || s.metadata?.extractor !== "cab-api-sync:v2" || !s.html) {
    throw new Error("Archive source mismatch");
  }
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s.html)));
  const sha = Array.from(digest, b => b.toString(16).padStart(2, "0")).join("");
  const prefix = `<!-- cab-v2-api-json:${id} class="bid-bar ended" -->\n<script id="cab-v2-json" type="application/json">`;
  if (s.html_sha256 !== sha || !s.html.startsWith(prefix) || !s.html.endsWith("</script>")) throw new Error("Archive integrity");
  let d;
  try { d = JSON.parse(s.html.slice(prefix.length, -9)).detail; }
  catch { throw new Error("Invalid archive JSON"); }
  const vin = String(d?.listing?.vin ?? "").trim().toUpperCase();
  const photos = d?.listing?.photos;
  if (d?.id !== id || !["sold", "reserve_not_met"].includes(d?.status) || !/^[A-HJ-NPR-Z0-9]{17}$/.test(vin) ||
    photos?.base_url !== "media.carsandbids.com") throw new Error("Unqualified archive");

  const byUrl: ArchivedGallery["byUrl"] = new Map();
  const held = new Set<string>();
  const categories: Record<string, number> = {};
  for (const cat of ["exterior", "interior", "mechanical", "other", "docs"]) {
    if (!Array.isArray(photos[cat])) throw new Error("Incomplete photo manifest");
    categories[cat] = 0;
    for (const p of photos[cat]) {
      const file = String(p?.link ?? "").split("?")[0];
      if (!file || held.has(file)) throw new Error("Ambiguous photo category");
      held.add(file);
      categories[cat]++;
      // Keep documents and uncategorized material in the original capture.
      if (cat === "docs" || cat === "other") continue;
      const checkedPath = file.replace(/-\(edit\)(?:-[A-Za-z0-9]+)?(?=\.(?:jpg|jpeg|png|webp)$)/i, "-edit");
      if (!/^[a-f0-9]{40}\/photos\/[a-zA-Z0-9_.\/-]+\.(?:jpg|jpeg|png|webp)$/i.test(checkedPath) ||
        file.includes("..") || file.includes("//") || file.includes("/./")) throw new Error("Unrecognized photo path");
      const photo_id = typeof p.id === "string" || Number.isSafeInteger(p.id) ? p.id : null;
      byUrl.set("https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=80/" + file, { category: cat, photo_id });
    }
  }
  if (held.size !== s.metadata.photos_count || byUrl.size <= 300) throw new Error("No verified truncation");

  const lot = await one(db.from("auction_events").select("vehicle_id,source_listing_id,outcome,duplicate_of,merged_from_vehicle_id")
    .eq("source", "cars_and_bids").eq("source_url", url), "lot");
  const event = await one(db.from("vehicle_events")
    .select("vehicle_id,source_url,event_status,duplicate_of_event_id,merged_from_vehicle_id")
    .in("source_platform", ["cars_and_bids", "carsandbids", "cars-and-bids"]).eq("source_listing_id", id), "event");
  if (lot.source_listing_id !== id || !lot.vehicle_id || lot.vehicle_id !== event.vehicle_id || event.source_url !== url ||
    lot.outcome !== d.status || event.event_status !== d.status || lot.duplicate_of || lot.merged_from_vehicle_id ||
    event.duplicate_of_event_id || event.merged_from_vehicle_id) throw new Error("Conflicting auction attribution");
  const parent = await one(db.from("vehicles").select("vin,status,listing_kind,is_public,deleted_at,merged_into_vehicle_id")
    .eq("id", lot.vehicle_id), "parent");
  if (!parent.is_public || parent.deleted_at || parent.merged_into_vehicle_id || parent.status === "merged" ||
    parent.listing_kind !== "vehicle" || parent.vin?.toUpperCase() !== vin) throw new Error("Conflicting vehicle identity");

  const source = await one(db.from("observation_sources").select("id").eq("slug", "cars-and-bids"), "source");
  const observation = await one(db.from("vehicle_observations")
    .select("id,vehicle_id,source_id,source_identifier,source_url,cab_id:structured_data->>cab_auction_id")
    .eq("id", observationId).eq("kind", "listing").eq("is_superseded", false).eq("extraction_method", "cab_v2_api"),
    "admitted listing observation");
  if (observation.id !== observationId || observation.source_id !== source.id ||
    observation.vehicle_id !== lot.vehicle_id || observation.source_identifier !== id ||
    observation.cab_id !== id || observation.source_url !== url) throw new Error("Unbound listing observation");

  const receipt = await saveCabGallery(db, lot.vehicle_id, url, [...byUrl.keys()], held.size, {
    snapshot_id: s.id, source_observation_id: observation.id, html_sha256: sha, byUrl, preview: !commit,
  });
  return { success: !receipt.error, preview: !commit, lot: id, vehicle_id: lot.vehicle_id, snapshot_id: s.id,
    source_observation_id: observation.id, categories, eligible: byUrl.size, archived: held.size, ...receipt };
}
