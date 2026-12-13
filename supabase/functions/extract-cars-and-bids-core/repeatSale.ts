import { textOf, type CabDepth } from "./cabPage.ts";
import type { LotSignalRow } from "../_shared/sellerType.ts";

type DB = { from(table: string): any };
export class CabMatchConflict extends Error {}

async function unique(query: any, label: string, optional = false) {
  const { data, error } = await query.limit(2);
  if (error || !Array.isArray(data)) throw Error("Cannot check C&B " + label);
  if (data.length > 1 || (!optional && !data.length)) throw new CabMatchConflict("Ambiguous C&B " + label);
  return data[0];
}

// A vehicle id is not a listing id. A VIN hit alone must never enter the
// ordinary vehicle update, including on an unpinned scheduled revisit.
export async function resolveCabMatch(db: DB, url: string, vin: string | null, provided: string | null) {
  const path = url.replace(/^https?:\/\/[^/]+/, "");
  const [discovery, chassis] = await Promise.all([
    unique(db.from("vehicles").select("id,discovery_url").ilike("discovery_url", "%" + path + "%")
      .is("deleted_at", null), "discovery owner", true),
    vin && vin.length >= 11
      ? unique(db.from("vehicles").select("id,vin").in("vin", [vin, vin.toLowerCase()]).is("deleted_at", null), "VIN owner", true)
      : undefined,
  ]);
  if ((chassis && chassis.vin !== vin) || new Set([provided, discovery?.id, chassis?.id].filter(Boolean)).size > 1 ||
      (discovery && discovery.discovery_url?.replace(/\/$/, "").toLowerCase() !== url.toLowerCase())) {
    throw new CabMatchConflict("Conflicting C&B owner");
  }
  const vehicleId: string | null = discovery?.id ?? chassis?.id ?? provided;
  return { vehicleId, vinOnly: Boolean(vehicleId && !discovery) };
}

interface RepeatInput {
  vehicleId: string;
  url: string;
  lot: string;
  vin: string;
  year: number;
  make: string;
  model: string;
  sellerType: string | null;
  depth: CabDepth;
  snapshot: {
    id: string; listing_url: string; platform: string; http_status: number; fetch_method: string;
    fetched_at: string; html: string; html_sha256: string;
  };
  expectedSnapshot: string;
  digest: string;
}

const fold = (s?: string) => s?.trim().toLowerCase().replace(/\/$/, "");
const startsWithModel = (title: string, model: string) => title === model || title.startsWith(model + " ");

function checkPage(input: RepeatInput) {
  const { url, lot, vin, year, make, model, sellerType, depth, snapshot: s } = input;
  if (!s || !s.id || s.id !== input.expectedSnapshot || s.platform !== "carsandbids" ||
      s.http_status !== 200 || s.fetch_method !== "firecrawl" ||
      !/^[a-f0-9]{64}$/.test(input.digest) || s.html_sha256 !== input.digest ||
      s.listing_url.replace(/\/$/, "") !== url ||
      !/^https:\/\/carsandbids\.com\/auctions\/[A-Za-z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      url.split("/")[4] !== lot || !s.html.includes('href="' + url + '#" class="auctions-toggle ')) {
    throw new CabMatchConflict("Unverified C&B repeat capture");
  }
  // The actual specifications and headline must agree. A matching slug,
  // related-listing link or VIN mentioned in a comment cannot identify a car.
  const fields = new Map<string, string>();
  for (const [, label, value] of s.html.matchAll(/<dt>(VIN|Make|Model|Seller Type)<\/dt>\s*<dd[^>]*>([\s\S]*?)<\/dd>/gi)) {
    const key = label.toLowerCase();
    if (fields.has(key)) throw new CabMatchConflict("Duplicate C&B specification");
    fields.set(key, textOf(value.replace(/<button\b[\s\S]*?<\/button>/gi, "")));
  }
  const headline = fold(s.html.match(/<h1[^>]*>([^<]+)<\/h1>/i)?.[1]);
  const baseModel = fold(fields.get("model"));
  const declared = fields.get("seller type");
  if (!/^[A-HJ-NPR-Z0-9]{17}$/.test(vin) || fields.get("vin") !== vin ||
      !make || fold(make) !== fold(fields.get("make")) || !baseModel || !headline ||
      !startsWithModel(headline, year + " " + fold(make) + " " + baseModel) ||
      !startsWithModel(fold(model) ?? "", baseModel) ||
      !(declared === "Private Party" && sellerType === "private" || declared === "Dealer" && sellerType === "dealer") ||
      !depth.seller?.name || depth.seller.profileUrl !== "https://carsandbids.com/user/" + encodeURIComponent(depth.seller.name)) {
    throw new CabMatchConflict("Unproven C&B repeat identity or seller");
  }
  const bids = depth.comments.filter(c => c.bidAmount != null);
  // The existing auction-close trigger suppresses party notifications
  // for historical results arriving more than one hour after the close.
  if (depth.outcome !== "sold" || depth.postAuctionSale || !depth.endedAt ||
      !(Math.min(Date.parse(s.fetched_at), Date.now()) > Date.parse(depth.endedAt) + 3600000) || !depth.amount || depth.amount <= 0 ||
      !bids.length || bids.length !== depth.bidCount || Math.max(...bids.map(c => c.bidAmount!)) !== depth.amount ||
      depth.comments.length - bids.length !== depth.commentCount ||
      new Set(depth.comments.map(c => c.id)).size !== depth.comments.length ||
      depth.comments.some(c => !c.id || !c.postedAt) ||
      !depth.photos.length || depth.photos.length !== depth.photoCountClaimed) {
    throw new CabMatchConflict("Incomplete C&B repeat close");
  }
  return { baseModel, declared, day: depth.endedAt.slice(0, 10) };
}

async function absent(query: any, label: string) {
  if (await unique(query, label, true)) throw new CabMatchConflict("Held C&B " + label);
}

// Narrow admission for one older settled native lot on one unclaimed chassis.
// More complex histories remain held. All lookups are read-only and bounded.
export async function proveCabRepeat(db: DB, input: RepeatInput) {
  const { vehicleId, url, lot, vin, year, make, snapshot } = input;
  const { baseModel, declared, day } = checkPage(input);
  const [v, e, a] = await Promise.all([
    unique(db.from("vehicles")
      .select("id,vin,year,make,model,listing_url,discovery_url,status,listing_kind,is_public,deleted_at,merged_into_vehicle_id,owner_id,user_id,uploaded_by,ownership_verified,sale_price,sold_price,winning_bid,sale_date,sale_status,auction_outcome,auction_status")
      .in("vin", [vin, vin.toLowerCase()]).is("deleted_at", null), "repeat vehicle"),
    unique(db.from("vehicle_events")
      .select("id,vehicle_id,source_listing_id,source_url,source_platform,event_type,event_status,final_price,ended_at,sold_at,duplicate_of_event_id,merged_from_vehicle_id,identity_check,sale_truth_role,source_suspect")
      .eq("vehicle_id", vehicleId), "previous event"),
    unique(db.from("auction_events")
      .select("id,vehicle_id,source_listing_id,source_url,source,outcome,winning_bid,auction_end_date,duplicate_of,merged_from_vehicle_id")
      .eq("vehicle_id", vehicleId), "previous auction"),
  ]);
  if (v.id !== vehicleId || v.vin !== vin || v.year !== year || fold(v.make) !== fold(make) || fold(v.model) !== baseModel ||
      v.status !== "active" || !v.is_public || v.listing_kind !== "vehicle" || v.deleted_at || v.merged_into_vehicle_id ||
      v.owner_id || v.user_id || v.uploaded_by || v.ownership_verified) {
    throw new CabMatchConflict("Protected or mismatched C&B repeat vehicle");
  }
  const prior = fold(e.source_url);
  if (!prior || !e.source_listing_id || !["cars_and_bids", "bat"].includes(e.source_platform) ||
      (e.source_platform === "cars_and_bids"
        ? !prior.startsWith("https://carsandbids.com/auctions/" + fold(e.source_listing_id) + "/") ||
          fold(e.source_listing_id) === fold(lot)
        : !prior.startsWith("https://bringatrailer.com/listing/")) ||
      a.source !== e.source_platform || a.source_listing_id !== e.source_listing_id ||
      [v.listing_url, v.discovery_url, a.source_url].some(u => fold(u) !== prior) ||
      e.vehicle_id !== v.id || a.vehicle_id !== v.id || a.duplicate_of || e.duplicate_of_event_id ||
      e.merged_from_vehicle_id || a.merged_from_vehicle_id || e.identity_check === "mismatch" ||
      e.sale_truth_role === "duplicate" || e.source_suspect?.length ||
      (v.auction_outcome && v.auction_outcome !== "sold") || (v.auction_status && v.auction_status !== "sold") ||
      v.sale_status !== "sold" || e.event_type !== "auction" || e.event_status !== "sold" || a.outcome !== "sold" ||
      !(v.sale_price > 0) || a.winning_bid !== v.sale_price || e.final_price !== v.sale_price ||
      [v.sold_price, v.winning_bid].some(p => p != null && p !== v.sale_price) ||
      !v.sale_date || !(Date.parse(v.sale_date) < Date.parse(day)) ||
      [e.ended_at, e.sold_at ?? e.ended_at, a.auction_end_date].some(t => t?.slice(0, 10) !== v.sale_date)) {
    throw new CabMatchConflict("Unproven prior C&B sale");
  }

  const keys = [lot, lot.toLowerCase()];
  const variants = [url, url.toLowerCase()].flatMap(u => [u, u.replace("://", "://www.")])
    .flatMap(u => [u, u + "/"]);
  await Promise.all([
    absent(db.from("vehicles").select("id").in("listing_url", variants).is("deleted_at", null), "listing URL"),
    absent(db.from("vehicle_events").select("id").in("source_url", variants), "event URL"),
    absent(db.from("vehicle_events").select("id").in("source_platform", ["cars_and_bids", "carsandbids", "cars-and-bids"])
      .in("source_listing_id", keys), "event ID"),
    absent(db.from("auction_events").select("id").in("source_url", variants), "auction URL"),
    absent(db.from("record_quarantine").select("row_id").in("tbl", ["vehicles", "vehicle_events", "auction_events"])
      .in("row_id", [v.id, e.id, a.id]).is("released_at", null), "quarantine"),
    absent(db.from("vehicle_user_permissions").select("vehicle_id").eq("vehicle_id", v.id).eq("is_active", true), "permission"),
    absent(db.from("ownership_verifications").select("vehicle_id").eq("vehicle_id", v.id), "verification"),
    absent(db.from("organization_vehicles").select("vehicle_id").eq("vehicle_id", v.id)
      .or("linked_by_user_id.not.is.null,user_confirmed.eq.true"), "organization claim"),
    absent(db.from("deal_jackets").select("vehicle_id").eq("vehicle_id", v.id), "deal"),
    absent(db.from("vehicle_contributors").select("vehicle_id").eq("vehicle_id", v.id), "contributor"),
  ]);
  const receipt = await unique(db.from("vehicle_observations")
    .select("id,vehicle_id,source_identifier,source_url,is_superseded,extraction_method,observed_at")
    .eq("kind", "listing").in("source_identifier", keys), "listing observation", true);
  if (receipt && (receipt.vehicle_id !== v.id || receipt.source_identifier !== lot || receipt.source_url !== url ||
      receipt.is_superseded || receipt.extraction_method !== "dom_parse" ||
      Date.parse(receipt.observed_at) !== Date.parse(snapshot.fetched_at))) {
    throw new CabMatchConflict("Conflicting C&B repeat observation");
  }
  return { declared, existingReceipt: receipt?.id as string | undefined };
}

export async function verifyRepeatSeller(db: DB, row: LotSignalRow, accepted: number) {
  if (accepted !== 1) throw Error("Missing C&B repeat seller receipt");
  await absent(db.from("record_quarantine").select("row_id").eq("tbl", "vehicle_events")
    .eq("row_id", row.event_id).is("released_at", null), "new event quarantine");
  const saved = await unique(db.from("lot_quality_signal").select("value,evidence")
    .eq("event_id", row.event_id).eq("signal", row.signal).eq("method", row.method), "seller signal");
  if (saved.value !== row.value || saved.evidence?.basis !== "declared" ||
      saved.evidence?.field !== row.evidence.field || saved.evidence?.text !== row.evidence.text) {
    throw Error("Mismatched C&B repeat seller receipt");
  }
}
