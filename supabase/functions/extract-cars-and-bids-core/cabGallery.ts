import { insertMissingVehicleImages } from "../_shared/vehicleImageWrite.ts";
import { cabPhotoKey } from "./cabPage.ts";

type Client = Parameters<typeof insertMissingVehicleImages>[0];

export type ArchivedGallery = {
  source_observation_id: string;
  snapshot_id: string;
  html_sha256: string;
  byUrl: Map<string, { category: string; photo_id: string | number | null }>;
  preview: boolean;
  domAnchors?: Set<string>;
};

function lotId(url: string | null): string | null {
  return url?.match(/^https?:\/\/(?:www\.)?carsandbids\.com\/auctions\/([A-Za-z0-9]+)(?:[/?#]|$)/i)?.[1] ?? null;
}

export type SharedPhoto = { image_id: string; url: string; sequence: number; counterpart_sequence: number };
export type PinnedGallery = {
  counterpart: { url: string; photos: string[]; citedSerial?: boolean } | null;
  expected?: SharedPhoto[];
};

// Matching two positions is meaningful only when both retained pages
// name that exact same normalized source URL and it still belongs to
// the same car. A related ad, alternate render or duplicate row cannot
// account for a missing photo. Preserve the existing photo's attribution.
function recordAppearance(
  row: any, url: string, other: PinnedGallery["counterpart"],
  current: Map<string, number>, shared: SharedPhoto[], owner: string, alternates: Set<string>,
) {
  const pos = current.get(url);
  if (!pos || row.is_superseded || row.superseded_by || row.is_duplicate ||
      row.eligible !== true || row.is_approved !== true || row.redaction_level !== "none" ||
      row.imported !== "cars_and_bids" || row.listing !== row.discovery || !row.id) throw Error("Unverified retained C&B photo");
  const index = other?.photos.indexOf(url) ?? -1;
  if (row.image_url !== url) {
    // The historical API and DOM separately retained the 80 and 70
    // quality encodings. Neither can stand in for the other. An extra
    // encoding must agree on every attribution and eligibility check.
    const path = "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=";
    if (!other?.citedSerial || index + 1 !== pos || row.listing !== other.url ||
        !url.startsWith(path + "70/") || row.image_url !== path + "80/" + url.slice(path.length + 3) ||
        alternates.has(url)) throw Error("Conflicting retained C&B rendition");
    alternates.add(url);
    return false;
  }
  if (index < 0 && row.listing === owner) return;
  if (!other || row.listing !== other.url || index < 0) throw Error("Conflicting retained C&B gallery attribution");
  shared.push({ image_id: row.id, url, sequence: pos, counterpart_sequence: index + 1 });
}

// A listing is one sighting of a vehicle. Its gallery cannot retire any earlier
// sighting, even a smaller render or a photo missing from this capture.
export async function saveCabGallery(
  db: Client,
  vehicleId: string,
  listingUrl: string,
  images: string[],
  claimed: number | null,
  archive?: ArchivedGallery,
  verifyOnly = false,
  pinned?: PinnedGallery,
) {
  let inserted = 0;
  let landed = 0;
  try {
    const lot = lotId(listingUrl);
    if (!lot) throw new Error("Missing Cars & Bids auction identity");
    const gallery = new Map<string, string>();
    for (const url of images) {
      if (!/^https:\/\/media\.carsandbids\.com\//i.test(url)) throw new Error("Unexpected Cars & Bids image origin");
      const key = cabPhotoKey(url);
      if (!gallery.has(key)) gallery.set(key, url);
    }

    // Only keys in this gallery need to be retained in memory. An existing
    // render prevents a duplicate, even if superseded. Only active rows with
    // unambiguous attribution to this exact case-sensitive lot count as landed.
    const shared: SharedPhoto[] = [];
    const alternates = new Set<string>();
    const sequence = new Map<string, number>();
    if (pinned) {
      if (archive || gallery.size !== images.length || claimed !== gallery.size || !claimed ||
          (!verifyOnly && !pinned.expected) || pinned.counterpart?.url === listingUrl) {
        throw Error("Unproven retained C&B gallery");
      }
      images.forEach((url, i) => sequence.set(url, i + 1));
    }
    const missing = new Map(gallery);
    const attributed = new Set<string>();
    let cursor: string | null = null;
    let position = 0;
    for (;;) {
      let query = db.from("vehicle_images")
        .select("id,image_url,is_superseded,superseded_by,position,display_order,imported:exif_data->>imported_from,listing:exif_data->>source_url,discovery:exif_data->>discovery_url" +
          (pinned ? ",eligible:vehicle_image_gallery_eligible,is_duplicate,is_approved,redaction_level" : ""))
        .eq("vehicle_id", vehicleId).order("id").limit(500);
      if (cursor) query = query.gt("id", cursor);
      const { data, error } = await query;
      if (error || !Array.isArray(data)) throw new Error(error?.message ?? "Missing vehicle image inventory");
      if (!data.length) break;
      for (const row of data) {
        position = Math.max(position, (row.position ?? 0) + 1, (row.display_order ?? 0) + 1, 1);
        if (!row.image_url || !/^https:\/\/media\.carsandbids\.com\//i.test(row.image_url)) continue;
        const key = cabPhotoKey(row.image_url);
        if (!gallery.has(key)) continue;
        if (pinned) {
          if (recordAppearance(row, gallery.get(key)!, pinned.counterpart, sequence, shared, listingUrl, alternates) === false) continue;
          if (!missing.has(key)) throw Error("Ambiguous retained C&B image key");
          attributed.add(key);
        }
        missing.delete(key);
        const sources = [row.listing, row.discovery].filter(Boolean);
        if (!row.is_superseded && !row.superseded_by && row.imported === "cars_and_bids" && sources.length &&
          sources.every((url) => lotId(url) === lot)) attributed.add(key);
      }
      const last = data[data.length - 1].id;
      if (!last || last === cursor) throw new Error("Image inventory cursor did not advance");
      cursor = last;
      if (data.length < 500) break;
    }
    landed = attributed.size;
    if (pinned) {
      shared.sort((a, b) => a.sequence - b.sequence);
      const overlap = pinned.counterpart?.photos.filter(url => sequence.has(url)) ?? [];
      if (overlap.length !== shared.length || new Set(overlap).size !== overlap.length ||
          (pinned.counterpart?.citedSerial && (shared.length !== gallery.size || missing.size !== 0 ||
            shared.some(r => r.sequence !== r.counterpart_sequence) || (alternates.size > 0 && alternates.size !== gallery.size))) ||
          (pinned.expected && JSON.stringify(pinned.expected) !== JSON.stringify(shared))) {
        throw Error("Unverified overlap between retained C&B galleries");
      }
      if (verifyOnly) return { inserted, landed, shared, error: null };
    }
    if (verifyOnly) return { inserted, landed, error: null };
    if (archive) {
      // The legacy API stopped at 300. A DOM preview with repeated
      // numbered slots instead requires every one of its nine anchors.
      // Never recreate a previously withdrawn or misattributed link.
      const prefix = archive.domAnchors;
      const verified = prefix
        ? prefix.size === 9 && !!claimed && claimed > gallery.size && gallery.size > 9 &&
          [...prefix].every(key => attributed.has(key))
        : gallery.size > 300 && [...gallery.keys()].slice(0, 300).every(key => attributed.has(key));
      if (!verified || landed + missing.size !== gallery.size || images.some(url => !archive.byUrl.has(url))) {
        throw new Error("Unproven archive gallery prefix or conflicting image attribution");
      }
      if (archive.preview) return { inserted, landed, error: null };
    }

    // Keep requests small, preserving order across batches. On a partial write
    // return only confirmed receipts. Replaying skips the already retained keys.
    const fresh = [...missing.values()];
    for (let start = 0; start < fresh.length; start += 100) {
      const rows = fresh.slice(start, start + 100).map((url, i) => ({
        vehicle_id: vehicleId,
        image_url: url,
        source: "external_import",
        source_url: url,
        // Match BaT source-link intake. External links are not pending
        // analysis, even on a reader that only checks processing status.
        ai_processing_status: "skipped",
        ai_scan_metadata: {
          image_intake: {
            version: 1,
            producer: archive && !archive.domAnchors ? "ingest-observation:cab_archived_gallery_v1" : "extract-cars-and-bids-core",
            mode: "source_link_only",
            analysis_requested: false,
            reason: "external_link_analysis_requires_explicit_request",
          },
        },
        is_external: true,
        approval_status: "auto_approved",
        is_approved: true,
        redaction_level: "none",
        position: position + start + i,
        display_order: position + start + i,
        is_primary: position + start + i === 0,
        exif_data: {
          source_url: listingUrl,
          discovery_url: listingUrl,
          imported_from: "cars_and_bids",
          photos_on_page: gallery.size,
          photos_claimed: claimed,
          ...(archive && {
            ...archive.byUrl.get(url),
            source_observation_id: archive.source_observation_id,
            snapshot_id: archive.snapshot_id,
            html_sha256: archive.html_sha256,
          }),
        },
      }));
      const result = await insertMissingVehicleImages(db, vehicleId, rows, { select: "id" });
      if (result.error) throw new Error(result.error.message);
      const received = result.data?.length ?? 0;
      inserted += received;
      landed += received;
      if (received !== rows.length) throw new Error("Gallery changed during insert or missing image receipts");
    }
    return { inserted, landed, error: null };
  } catch (error) {
    return { inserted, landed, error: error instanceof Error ? error.message : String(error) };
  }
}
