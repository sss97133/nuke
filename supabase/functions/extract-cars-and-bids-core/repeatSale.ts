import { adPins, corroborateAd, type AdPin } from "./classifiedAnchor.ts";
import { readCabApiFrame } from "./cabApiFrame.ts";
import { readBatChassis } from "../_shared/batChassis.ts";
import { legacyCabCommentId, readOwnAuctionEnd, sha256Hex, summarizeAuction, vinCheckDigitOk } from "../_shared/batAuctionRecord.ts";
import { cabThreadReceipt } from "./cabThread.ts";
import { balanced, parseCabDepth, textOf, type CabDepth } from "./cabPage.ts";
import { cabPrototype } from "./cabPrototype.ts";
import { findUrlHolder, findVinHolder, vehicleState } from "../_shared/vinHolder.ts";
import type { LotSignalRow } from "../_shared/sellerType.ts";

type DB = { from(table: string): any };
export class CabMatchConflict extends Error {}

async function unique(query: any, label: string, optional = false) {
  const { data, error } = await query.limit(2);
  if (error || !Array.isArray(data)) throw Error("Cannot check C&B " + label);
  if (data.length > 1 || (!optional && !data.length)) throw new CabMatchConflict("Ambiguous C&B " + label);
  return data[0];
}

/** The one vehicle the rows stand for: a merged row counts as its live keeper, a deleted one as nobody. */
async function liveOwner(db: DB, query: any, label: string) {
  const { data, error } = await query.limit(10);
  if (error || !Array.isArray(data)) throw Error("Cannot check C&B " + label);
  const rows: { id: string; row: any }[] = [];
  for (const row of data) {
    const state = row.status === "merged" || row.merged_into_vehicle_id ? await vehicleState(db, row.id) : { kind: "live" as const, id: row.id };
    if (state.kind === "error") throw Error("Cannot check C&B " + label);
    if (state.kind === "live") rows.push({ id: state.id, row });
  }
  if (new Set(rows.map((r) => r.id)).size > 1) throw new CabMatchConflict("Ambiguous C&B " + label);
  return rows[0];
}

// A vehicle id is not a listing id. A VIN hit alone must never enter the
// ordinary vehicle update, including on an unpinned scheduled revisit.
// `deleted` is the lot's own vehicle (the supplied id, or the holder of its
// discovery_url) when that one is deleted and no live vehicle was found: the
// unique index on discovery_url counts the deleted row, so nothing can be inserted.
export async function resolveCabMatch(db: DB, url: string, vin: string | null, supplied: string | null) {
  const path = url.replace(/^https?:\/\/[^/]+/, "");
  const parent = supplied ? await vehicleState(db, supplied) : null;
  if (parent?.kind === "error") throw Error("Cannot check C&B supplied owner");
  const provided = parent?.kind === "live" ? parent.id : parent?.kind === "deleted" ? null : supplied;
  const [discovery, chassis] = await Promise.all([
    liveOwner(db, db.from("vehicles").select("id,discovery_url,status,merged_into_vehicle_id").ilike("discovery_url", "%" + path + "%")
      .is("deleted_at", null), "discovery owner"),
    vin && vin.length >= 11
      ? liveOwner(db, db.from("vehicles").select("id,vin,status,merged_into_vehicle_id").in("vin", [vin, vin.toLowerCase()]).is("deleted_at", null), "VIN owner")
      : undefined,
  ]);
  if ((chassis && chassis.row.vin !== vin) || new Set([provided, discovery?.id, chassis?.id].filter(Boolean)).size > 1 ||
      (discovery && discovery.row.discovery_url?.replace(/\/$/, "").toLowerCase() !== url.toLowerCase())) {
    throw new CabMatchConflict("Conflicting C&B owner");
  }
  const vehicleId: string | null = discovery?.id ?? chassis?.id ?? provided;
  if (vehicleId) return { vehicleId, vinOnly: !discovery, deleted: null };

  // The reads above skip rows with deleted_at. Such a row can still hold the URL, or be a merged alias of a live car.
  const byUrl = await findUrlHolder(db, [url, url.toLowerCase(), url + "/"]);
  if (byUrl.kind === "error") throw Error("Cannot check C&B discovery owner");
  if (byUrl.kind === "live") return { vehicleId: byUrl.id, vinOnly: false, deleted: null };
  const byVin = vin && vin.length >= 11 ? await findVinHolder(db, vin) : null;
  if (byVin?.kind === "error") throw Error("Cannot check C&B VIN owner");
  if (byVin?.kind === "ambiguous") throw new CabMatchConflict("Ambiguous C&B VIN owner");
  if (byVin?.kind === "live") return { vehicleId: byVin.id, vinOnly: true, deleted: null };
  const deleted = byUrl.kind === "deleted" ? byUrl.id : parent?.kind === "deleted" ? parent.id : null;
  return { vehicleId: null, vinOnly: false, deleted };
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
  pinnedUnsold?: boolean;
  classifieds?: AdPin[];
  priorPin?: { id: string; digest: string };
  counterpartPin?: { id: string; digest: string };
  expectedSnapshot: string;
  digest: string;
}

const fold = (s?: string) => s?.trim().toLowerCase().replace(/\/$/, "");
const startsWithModel = (title: string, model: string) => title === model || title.startsWith(model + " ");

function readRepeatFields(html: string) {
  const fields = new Map<string, string>();
  for (const [, label, value] of html.matchAll(/<dt>(VIN|Make|Model|Seller Type)<\/dt>\s*<dd[^>]*>([\s\S]*?)<\/dd>/gi)) {
    const key = label.toLowerCase();
    if (fields.has(key)) throw new CabMatchConflict("Duplicate C&B specification");
    fields.set(key, textOf(value.replace(/<button\b[\s\S]*?<\/button>/gi, "")));
  }
  return fields;
}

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
  const fields = readRepeatFields(s.html);
  const headline = fold(s.html.match(/<h1[^>]*>([^<]+)<\/h1>/i)?.[1]);
  const baseModel = fold(fields.get("model"));
  const declared = fields.get("seller type");
  if ((!/^[A-HJ-NPR-Z0-9]{17}$/.test(vin) && !earlySerial(input)) || fields.get("vin") !== vin ||
      !make || fold(make) !== fold(fields.get("make")) || !baseModel || !headline ||
      (input.priorPin || input.counterpartPin
        ? depth.outcome !== "sold" || input.pinnedUnsold || !model ||
          (s.html.match(/<h1\b/gi)?.length !== 1) ||
          s.html.match(/<h1\b[^>]*>([^<]+)<\/h1>/i)?.[1]?.trim() !== [year, make, model].join(" ")
        : !startsWithModel(headline, year + " " + fold(make) + " " + baseModel) ||
          !startsWithModel(fold(model) ?? "", baseModel)) ||
      !(declared === "Private Party" && sellerType === "private" || (declared === "Dealer" ||
          input.counterpartPin && /^Dealer \(\$[1-9]\d{0,3} Dealer Fee\)$/.test(declared ?? "")) && sellerType === "dealer") ||
      !depth.seller?.name || depth.seller.profileUrl !== "https://carsandbids.com/user/" + encodeURIComponent(depth.seller.name)) {
    throw new CabMatchConflict("Unproven C&B repeat identity or seller");
  }
  if (input.counterpartPin) {
    // Match the catalogue's terminal family name, including fused badges
    // such as "560SL". A separate archive must still verify the full title.
    const family = baseModel.split(" ").at(-1)!;
    if (!/^[a-z0-9-]{2,}$/.test(family) ||
        !fold(model)!.split(" ").some(token => token === family || token.replace(/^\d+/, "") === family)) {
      throw new CabMatchConflict("Conflicting C&B model family");
    }
  }
  const bids = depth.comments.filter(c => c.bidAmount != null);
  // The existing auction-close trigger suppresses party notifications
  // for historical results arriving more than one hour after the close.
  const unsold = input.pinnedUnsold === true && depth.outcome === "reserve_not_met" && !depth.buyer;
  if ((!unsold && depth.outcome !== "sold") || depth.postAuctionSale || !depth.endedAt ||
      !(Math.min(Date.parse(s.fetched_at), Date.now()) > Date.parse(depth.endedAt) + 3600000) || !depth.amount || depth.amount <= 0 ||
      !bids.length || bids.length !== depth.bidCount || Math.max(...bids.map(c => c.bidAmount!)) !== depth.amount ||
      depth.comments.length - bids.length !== depth.commentCount ||
      new Set(depth.comments.map(c => c.id)).size !== depth.comments.length ||
      depth.comments.some(c => !c.id || !c.postedAt) ||
      !depth.photos.length || depth.photos.length !== depth.photoCountClaimed) {
    throw new CabMatchConflict("Incomplete C&B repeat close");
  }
  return { baseModel, declared, unsold, headline, day: depth.endedAt.slice(0, 10) };
}

async function absent(query: any, label: string) {
  if (await unique(query, label, true)) throw new CabMatchConflict("Held C&B " + label);
}

// A second independent archive can account for one previously marked
// duplicate of the prior sale. It must reference the actual primary,
// not merely have the same price, vehicle or location.
function shadowOfPrior(d: any, p: any) {
  return p?.source_platform === "cars_and_bids" && p?.event_status === "sold" &&
    p.id && d.id && d.id !== p.id && d.duplicate_of_event_id === p.id && d.sale_truth_role === "duplicate" &&
    d.vehicle_id === p.vehicle_id && d.source_platform === p.source_platform &&
    d.source_url === p.source_url && d.source_listing_id == null &&
    d.event_type === "auction" && d.event_status === "sold" &&
    d.final_price === p.final_price && d.current_price == null &&
    d.ended_at == null && Date.parse(d.sold_at) === Math.floor(Date.parse(p.ended_at) / 60000) * 60000 &&
    !d.merged_from_vehicle_id && !d.source_suspect?.length && !d.price_basis_conflict && d.identity_check !== "mismatch";
}

async function episodes(query: any, url: string, corroborated = false, listings?: number) {
  // Read one beyond the maximum admissible size, including on retry.
  const { data, error } = await query.limit(listings != null ? listings + 2 : corroborated ? 4 : 3);
  if (error || !Array.isArray(data)) throw Error("Cannot check C&B repeat episodes");
  const earlier = data.filter(x => x.source_url !== url);
  if (listings != null) {
    if (earlier.length !== listings || data.length - earlier.length > 1) throw new CabMatchConflict("Unexpected C&B classified episodes");
    return { ads: earlier, current: data.find(x => x.source_url === url) };
  }
  const primary = earlier.filter(x => !x.duplicate_of_event_id);
  const shadows = earlier.filter(x => x.duplicate_of_event_id);
  if (primary.length !== 1 || data.length - earlier.length > 1 || shadows.length > 1 ||
      (shadows.length && (!corroborated || !shadowOfPrior(shadows[0], primary[0])))) {
    throw new CabMatchConflict("Ambiguous C&B repeat episodes");
  }
  return { earlier: primary[0], current: data.find(x => x.source_url === url), shadowId: shadows[0]?.id };
}

async function onlyClaim(query: any, expected: string | undefined, label: string) {
  const row = await unique(query, label, expected == null);
  if (expected ? row?.id !== expected : row) throw new CabMatchConflict("Conflicting C&B " + label);
}

// PostgREST returns timestamptz with offsets and up to six fractional digits.
// Date.parse alone discards the last three, which can collapse two captures.
function sameClock(a: string, b: string) {
  const fraction = (s: string) => typeof s === "string" &&
    /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.(\d{1,6}))?(?:Z|[+-]\d{2}(?::\d{2})?)$/.exec(s);
  const x = fraction(a), y = fraction(b);
  return x && y && Date.parse(a) === Date.parse(b) &&
    (x[1] ?? "").padEnd(6, "0") === (y[1] ?? "").padEnd(6, "0");
}

// An existing event can resume only through the exact observation and
// snapshot keys stamped by this path. Never adopt an older unmarked row.
function verifyContinuation(x: RepeatInput, receipt: any, event: any, auction: any) {
  if (!event && !auction) return;
  const { vehicleId, lot, depth, snapshot, digest } = x;
  const sameClose = (clock: string) => sameClock(clock, depth.endedAt!);
  const sold = depth.outcome === "sold";
  if (!receipt?.id || !event?.id || event.vehicle_id !== vehicleId ||
      event.source_listing_id !== lot || event.source_platform !== "cars_and_bids" ||
      event.event_type !== "auction" || event.event_status !== depth.outcome ||
      (sold ? event.final_price !== depth.amount || !sameClose(event.sold_at)
        : event.current_price !== depth.amount || event.final_price != null || event.sold_at != null) || !sameClose(event.ended_at) || event.bid_count !== depth.bidCount ||
      event.comment_count !== depth.commentCount || event.seller_identifier !== depth.seller?.name ||
      !event.seller_external_identity_id || event.metadata?.seller_id !== x.sellerType ||
      event.metadata.seller_name !== depth.seller?.name || event.extraction_method !== "dom_parse" ||
      event.extraction_source !== "carsandbids_snapshot" || event.extractor_version !== "extract-cars-and-bids-core:3" ||
      event.metadata.auction_observation_id !== receipt.id || event.metadata.repeat_snapshot_id !== snapshot.id ||
      event.metadata.html_sha256 !== digest || event.duplicate_of_event_id || event.merged_from_vehicle_id ||
      event.identity_check === "mismatch" || event.sale_truth_role === "duplicate" || event.source_suspect?.length) {
    throw new CabMatchConflict("Unproven C&B repeat event");
  }
  if (auction && (!auction.id || auction.vehicle_id !== vehicleId || auction.source !== "cars_and_bids" ||
      auction.source_listing_id !== lot || auction.outcome !== depth.outcome || (sold ? auction.winning_bid !== depth.amount : auction.winning_bid != null) ||
      auction.high_bid !== depth.amount || !sameClose(auction.auction_end_date) || auction.total_bids !== depth.bidCount ||
      auction.seller_name !== depth.seller?.name || auction.seller_type !== x.sellerType ||
      auction.raw_data?.repeat_event_id !== event.id || !sameClock(auction.raw_data.snapshot_fetched_at, snapshot.fetched_at) ||
      auction.duplicate_of || auction.merged_from_vehicle_id)) {
    throw new CabMatchConflict("Unproven C&B repeat auction");
  }
}

// A complete retry has no side effects. An incomplete one can only append
// unseen native comment IDs. Conflicting attribution or missing bid links
// require reconciliation rather than recreating the underlying comments.
export async function inspectRepeatThread(db: DB, vehicleId: string, auction: string, depth: CabDepth) {
  const expected = new Map(depth.comments.map(c => [c.id, c.bidAmount]));
  const seen = new Set<string>();
  const { data, error } = await db.from("auction_comments")
    .select("source_comment_id,content_hash,auction_event_id,bid_amount")
    .eq("vehicle_id", vehicleId).eq("platform", "cars_and_bids").limit(1000);
  if (error || !Array.isArray(data) || data.length >= 1000) throw Error("Cannot verify C&B repeat discussion");
  for (const r of data) {
    const key = r.source_comment_id ?? legacyCabCommentId(r.content_hash);
    if (!expected.has(key) && r.auction_event_id !== auction) continue;
    if (r.auction_event_id !== auction || seen.has(key) ||
        (r.bid_amount == null ? null : Number(r.bid_amount)) !== expected.get(key)) {
      throw new CabMatchConflict("Conflicting C&B repeat discussion");
    }
    seen.add(key);
  }
  const held = await cabThreadReceipt(db, auction, vehicleId, depth.comments);
  if (held.bids_landed + held.comments_landed !== seen.size) throw new CabMatchConflict("Unlinked C&B repeat bid");
  return seen.size === expected.size ? held : null;
}

// A retained unsold lot may precede a later unsold BaT appearance. No sale
// price or sale clock can exist on either side. Require matching native URL,
// high bid, exact close and participation on the established BaT record.
function laterUnsold(v: any, e: any, a: any, day: string) {
  const url = e.source_url;
  return e.source_platform === "bat" && a.source === "bat" &&
    /^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+$/.test(url) &&
    e.source_listing_id === url.slice(8) && (a.source_listing_id == null || a.source_listing_id === e.source_listing_id) &&
    [v.listing_url, v.discovery_url, a.source_url].every(u => u === url) &&
    e.event_type === "auction" && e.event_status === "ended" && a.outcome === "reserve_not_met" &&
    v.auction_outcome === a.outcome && v.auction_status === "ended" && v.sale_status === "ended" &&
    [v.sale_price, v.sold_price, v.winning_bid, v.sale_date, e.final_price, e.sold_at, a.winning_bid].every(x => x == null) &&
    v.high_bid > 0 && v.high_bid === e.current_price && v.high_bid === a.high_bid &&
    e.bid_count > 0 && e.bid_count === a.total_bids && !e.price_basis_conflict && !a.price_basis_conflict &&
    !e.metadata?.post_auction_sale && (v.auction_end_date == null || sameClock(v.auction_end_date, e.ended_at)) &&
    sameClock(e.ended_at, a.auction_end_date) && e.ended_at.slice(0, 10) > day && Date.parse(e.ended_at) < Date.now();
}

function lotUrls(url: string) {
  return [url, url.toLowerCase()].flatMap(u => [u, u.replace("://", "://www.")])
    .flatMap(u => [u, u + "/"]);
}

async function checkCustody(db: DB, vehicleId: string, ids: string[]) {
  await Promise.all([
    absent(db.from("record_quarantine").select("row_id").in("tbl", ["vehicles", "vehicle_events", "auction_events"])
      .in("row_id", ids).is("released_at", null), "quarantine"),
    absent(db.from("vehicle_user_permissions").select("vehicle_id").eq("vehicle_id", vehicleId).eq("is_active", true), "permission"),
    absent(db.from("ownership_verifications").select("vehicle_id").eq("vehicle_id", vehicleId), "verification"),
    absent(db.from("organization_vehicles").select("vehicle_id").eq("vehicle_id", vehicleId)
      .or("linked_by_user_id.not.is.null,user_confirmed.eq.true"), "organization claim"),
    absent(db.from("deal_jackets").select("vehicle_id").eq("vehicle_id", vehicleId), "deal"),
    absent(db.from("vehicle_contributors").select("vehicle_id").eq("vehicle_id", vehicleId), "contributor"),
  ]);
}

// A discovery backfill can already own this exact lot before the full
// extractor has seen its page. This is a close of the original event, not
// a second auction on a matching VIN. Never use a 23505 as identity proof.
export async function proveCabSeed(db: DB, x: Omit<RepeatInput, "sellerType" | "vin" | "year"> & {
  eventId: string; vin?: string | null; year: number | null;
}) {
  const { vehicleId, eventId, url, lot, year, make, model, snapshot: s, depth: d } = x;
  const prototype = year === null ? cabPrototype(s.html, d) : null;
  const title = prototype?.title ?? [year, make, model].join(" ");
  const headings = [...s.html.matchAll(/<h1\b[^>]*>([^<]+)<\/h1>/gi)];
  const labels = [...s.html.matchAll(/<dt>VIN<\/dt>\s*<dd[^>]*>\s*([A-Z0-9-]+)\s*<\/dd>/gi)];
  const printed = labels[0]?.[1];
  // Short and hyphenated chassis labels stay on the page. A fallback
  // match in a comment must never supply a VIN to a blank profile.
  const vin = printed && /^[A-HJ-NPR-Z0-9]{17}$/.test(printed) ? printed : null;
  if (!s.id || s.id !== x.expectedSnapshot || !/^[a-f0-9]{64}$/.test(x.digest) || s.html_sha256 !== x.digest ||
      s.platform !== "carsandbids" || s.fetch_method !== "firecrawl" || s.http_status !== 200 ||
      s.listing_url.replace(/\/$/, "") !== url || url.split("/")[4] !== lot ||
      !/^https:\/\/carsandbids\.com\/auctions\/[A-Za-z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      !s.html.includes('href="' + url + '#" class="auctions-toggle ') ||
      (!year && !prototype) || !make || !model || headings.length !== 1 || textOf(headings[0][1]) !== title ||
      (prototype && (prototype.make !== make || prototype.model !== model || prototype.listing_vin !== vin)) ||
      labels.length !== 1 || [...s.html.matchAll(/<dt>VIN<\/dt>/gi)].length !== 1 ||
      (vin ? x.vin !== vin : !/^(?=.*[0-9])[A-Z0-9-]{5,16}$/.test(printed))) {
    throw new CabMatchConflict("Unverified C&B backfill page");
  }
  const bids = d.comments.filter(c => c.bidAmount != null);
  const close = Date.parse(d.endedAt ?? "");
  if (!(Math.min(Date.now(), Date.parse(s.fetched_at)) > close + 3600000) ||
      !(d.outcome === "sold" ? d.buyer && !d.postAuctionSale : d.outcome === "reserve_not_met" && !d.buyer) ||
      !d.seller?.name || d.seller.profileUrl !== "https://carsandbids.com/user/" + encodeURIComponent(d.seller.name) ||
      !d.amount || d.amount <= 0 || !bids.length || bids.length !== d.bidCount ||
      bids.some(b => !b.id || !b.postedAt || !(Date.parse(b.postedAt) <= close + 60000)) ||
      new Set(d.comments.map(c => c.id)).size !== d.comments.length ||
      Math.max(...bids.map(b => b.bidAmount!)) !== d.amount) {
    throw new CabMatchConflict("Incomplete C&B backfill close");
  }
  const variants = lotUrls(url);
  const keys = [lot, lot.toLowerCase()];
  const [v, current, receipt, auction] = await Promise.all([
    unique(db.from("vehicles")
      .select("id,vin,year,make,model,listing_title,listing_url,discovery_url,discovery_source,status,listing_kind,is_public,deleted_at,merged_into_vehicle_id,owner_id,user_id,created_by_user_id,owner_shop_id,uploaded_by,ownership_verified,auction_end_date,high_bid,sale_price,sold_price,winning_bid,sale_date,sale_status,auction_outcome,auction_status,reserve_status,import_metadata,image_count")
      .in("listing_url", variants).is("deleted_at", null), "backfill vehicle"),
    unique(db.from("vehicle_events")
      .select("id,vehicle_id,source_listing_id,source_url,source_platform,event_type,event_status,metadata,extraction_source,extractor_version,extraction_method,current_price,bid_count,final_price,ended_at,sold_at,duplicate_of_event_id,merged_from_vehicle_id,identity_check,sale_truth_role,source_suspect,price_basis_conflict")
      .eq("vehicle_id", vehicleId), "backfill event"),
    unique(db.from("vehicle_observations")
      .select("id,vehicle_id,source_identifier,source_url,is_superseded,extraction_method,observed_at,kind")
      .eq("vehicle_id", vehicleId), "backfill observation", true),
    unique(db.from("auction_events")
      .select("id,vehicle_id,source,source_url,source_listing_id,outcome,auction_end_date,high_bid,winning_bid,total_bids,raw_data,duplicate_of,merged_from_vehicle_id")
      .eq("vehicle_id", vehicleId), "backfill auction", true),
  ]);
  const replaced = current.id !== eventId;
  const closed = replaced && current.event_status === d.outcome;
  let e = current;
  if (replaced) {
    // Resume only from the actual retirement receipt, never from a
    // lookalike row, a restored episode, or a marker in metadata alone.
    const history = await unique(db.from("superseded_rows").select("id,row_data,source")
      .eq("source_table", "vehicle_events").eq("row_id", eventId).is("restored_at", null), "backfill history");
    const link = history.source;
    const lock = current.metadata?.clock_locked_by_supersession;
    if (!receipt || link?.writer !== "supersede_vehicle_event_episode" ||
        link.basis !== "cab_retained_seed_close_v1" || link.ref !== url || link.replacement_event_id !== current.id ||
        link.observation_id !== receipt.id || link.snapshot_id !== s.id || link.html_sha256 !== x.digest ||
        lock?.superseded_row_id !== history.id || lock.fields?.length !== 1 || lock.fields[0] !== "ended_at" ||
        !sameClock(current.ended_at, d.endedAt!) || current.vehicle_id !== v.id || current.source_url !== url ||
        current.source_platform !== "cars_and_bids" || current.source_listing_id !== lot ||
        current.event_type !== "auction" || current.duplicate_of_event_id || current.merged_from_vehicle_id ||
        current.source_suspect?.length || current.price_basis_conflict || current.identity_check === "mismatch" ||
        current.sale_truth_role === "duplicate") throw new CabMatchConflict("Conflicting C&B backfill history");
    e = history.row_data;
    if (closed) {
      if (current.metadata?.auction_observation_id !== receipt.id || current.metadata?.seed_snapshot_id !== s.id ||
          current.metadata?.html_sha256 !== x.digest || current.extraction_source !== "carsandbids_snapshot" ||
          Number(current.current_price) !== d.amount || current.bid_count !== d.bidCount ||
          (d.outcome === "sold" ? Number(current.final_price) !== d.amount || !sameClock(current.sold_at, d.endedAt!)
            : current.final_price != null || current.sold_at)) {
        throw new CabMatchConflict("Changed C&B backfill result");
      }
    } else if (current.event_status !== "active" || current.final_price != null || current.sold_at ||
        current.extractor_version !== e.extractor_version || Number(current.current_price) !== Number(e.current_price)) {
      throw new CabMatchConflict("Changed C&B intermediate event");
    }
  }
  if (auction && (!closed || auction.source !== "cars_and_bids" || auction.source_listing_id !== lot ||
      auction.vehicle_id !== v.id || auction.source_url !== url || auction.duplicate_of || auction.merged_from_vehicle_id ||
      auction.raw_data?.seed_event_id !== current.id || auction.raw_data?.seed_snapshot_id !== s.id ||
      auction.outcome !== d.outcome || !sameClock(auction.auction_end_date, d.endedAt!) ||
      auction.total_bids !== d.bidCount || Number(auction.high_bid) !== d.amount ||
      (d.outcome === "sold" ? Number(auction.winning_bid) !== d.amount : auction.winning_bid != null))) {
    throw new CabMatchConflict("Changed C&B backfill auction");
  }
  // sync-live-auctions may mark an elapsed timer not_sold. Only accept
  // that status when the old price really appears in this same bid ledger
  // and neither a settled vehicle amount nor a closed episode exists.
  if (v.id !== vehicleId || v.listing_url !== url || v.discovery_url != null || v.discovery_source !== "carsandbids" ||
      v.vin != null || v.year !== year || (prototype
        ? v.make != null || v.model != null || v.listing_title !== title
        : v.make !== make || v.model !== model || (v.listing_title && v.listing_title !== title)) ||
      v.status !== "active" || !v.is_public || v.listing_kind !== "vehicle" || v.deleted_at || v.merged_into_vehicle_id ||
      v.owner_id || v.user_id || v.uploaded_by || v.created_by_user_id || v.owner_shop_id || v.ownership_verified ||
      (!replaced && v.image_count) || v.import_metadata || v.sale_price != null || v.sold_price != null || v.winning_bid != null ||
      v.sale_date || v.auction_outcome || v.reserve_status || v.auction_status !== "ended" ||
      !["ended", "not_sold"].includes(v.sale_status) || !(Math.abs(Date.parse(v.auction_end_date) - close) <= 30 * 60000) ||
      !bids.some(b => b.bidAmount === Number(v.high_bid))) {
    throw new CabMatchConflict("Held C&B backfill vehicle");
  }
  if (e.id !== eventId || e.vehicle_id !== v.id || e.source_listing_id !== lot || e.source_url !== url ||
      e.source_platform !== "cars_and_bids" || e.event_type !== "auction" || e.event_status !== "active" ||
      e.metadata?.title !== title || e.extraction_source !== "extract-cars-and-bids-core" ||
      e.extractor_version !== "cab-core-backfill:1.0" || e.extraction_method !== "vehicles_backfill" ||
      Number(e.current_price) !== Number(v.high_bid) || e.final_price != null || e.ended_at || e.sold_at ||
      e.duplicate_of_event_id || e.merged_from_vehicle_id || e.identity_check === "mismatch" ||
      e.sale_truth_role === "duplicate" || e.source_suspect?.length || e.price_basis_conflict ||
      (receipt && (receipt.vehicle_id !== v.id || receipt.kind !== "listing" || receipt.source_identifier !== lot || receipt.source_url !== url ||
        receipt.is_superseded || receipt.extraction_method !== "dom_parse" || !sameClock(receipt.observed_at, s.fetched_at)))) {
    throw new CabMatchConflict("Held C&B backfill event");
  }
  await Promise.all([
    onlyClaim(db.from("vehicle_events").select("id").in("source_url", variants), current.id, "event URL"),
    onlyClaim(db.from("vehicle_events").select("id").in("source_platform", ["cars_and_bids", "carsandbids", "cars-and-bids"])
      .in("source_listing_id", keys), current.id, "event ID"),
    onlyClaim(db.from("vehicle_observations").select("id").eq("kind", "listing").in("source_identifier", keys), receipt?.id, "observation"),
    onlyClaim(db.from("auction_events").select("id").in("source_url", variants), auction?.id, "auction URL"),
    checkCustody(db, v.id, [v.id, e.id, current.id, auction?.id].filter(Boolean)),
  ]);
  return { input: x, eventId: current.id as string, replaced, closed, auctionId: auction?.id as string | undefined,
    retainedMetadata: current.metadata, prototype, vin: prototype ? null : vin, high: v.high_bid, saleStatus: v.sale_status, timer: v.auction_end_date,
    previousMetadata: e.metadata, existingReceipt: receipt?.id as string | undefined };
}

export async function retainCabSeed(db: DB & { rpc: any }, seed: Awaited<ReturnType<typeof proveCabSeed>>, observationId: string) {
  if (seed.replaced) {
    if (seed.existingReceipt !== observationId) throw new CabMatchConflict("Changed C&B backfill observation");
    return seed;
  }
  const x = seed.input;
  const { data, error } = await db.rpc("supersede_vehicle_event_episode", {
    p_event_id: x.eventId,
    p_corrections: { ended_at: { expected: null, value: x.depth.endedAt, precision: "minute" } },
    p_source: { type: "listing_page", ref: x.url, snapshot_id: x.snapshot.id, html_sha256: x.digest,
      observation_id: observationId, basis: "cab_retained_seed_close_v1", asserted_by: "extract-cars-and-bids-core" },
    p_reason: "The native ended page and bid ledger supply the missing end time on this exact open backfill event.",
  });
  if (error || data?.status !== "superseded" || !data.replacement_event_id || !data.superseded_row_id) {
    throw Error("Missing C&B backfill supersession receipt");
  }
  const saved = await proveCabSeed(db, x);
  if (!saved.replaced || saved.eventId !== data.replacement_event_id || saved.existingReceipt !== observationId) {
    throw new CabMatchConflict("Missing C&B backfill before-image");
  }
  return saved;
}

// C&B's specification can include a generation omitted from both headlines,
// or omit the trim both headlines show. Require exact agreement for each
// field across the two captures, not a looser alias or prefix match.
async function priorSale(db: DB, x: RepeatInput, v: any, e: any, a: any, shadowId: string | undefined) {
  const pin = x.priorPin!;
  const s = await unique(db.from("listing_page_snapshots")
    .select("id,listing_url,metadata,html,html_sha256,fetched_at")
    .eq("id", pin.id).eq("success", true).eq("http_status", 200).eq("platform", "carsandbids")
    .eq("fetch_method", "cab_v2_api"), "prior archive");
  const { id, url, sha, d } = await readCabApiFrame(s)
    .catch(() => { throw new CabMatchConflict("Unverified C&B prior archive"); });
  const title = [x.year, x.make, x.model].join(" ");
  const close = d?.stats?.auction_end;
  if (s.id !== pin.id || s.id === x.expectedSnapshot || sha !== pin.digest ||
      e.source_platform !== "cars_and_bids" || id !== e.source_listing_id ||
      url !== e.source_url || url !== a.source_url || url !== v.listing_url ||
      (v.discovery_url != null && v.discovery_url !== url && v.discovery_url !== url.toLowerCase()) ||
      d?.id !== id || d?.auction_id !== id || d?.status !== "sold" ||
      d?.listing?.vin !== x.vin || d.listing.year !== x.year || d.listing.make !== x.make ||
      d.listing.model !== v.model || d.listing.title !== title || v.listing_title?.split(" — ")[0] !== title ||
      v.created_by_user_id || v.owner_shop_id || e.price_basis_conflict || a.price_basis_conflict ||
      !(Date.parse(s.fetched_at) > Date.parse(close)) || !(Date.parse(s.fetched_at) < Date.parse(x.depth.endedAt!)) ||
      ![v.auction_end_date, e.ended_at, e.sold_at, a.auction_end_date].every(t => sameClock(t, close)) ||
      [e.current_price, a.high_bid, d.stats?.sale_amount, d.stats?.current_bid?.amount].some(n => n !== v.sale_price) ||
      (v.high_bid != null && v.high_bid !== v.sale_price)) {
    throw new CabMatchConflict("Conflicting C&B prior archive");
  }
  return { snapshot_id: s.id, html_sha256: sha, event_id: e.id, auction_id: a.id, listing_id: id,
    ...(shadowId && { duplicate_event_id: shadowId }) };
}

// An older serial in the labelled field can agree with an existing
// record. It cannot independently establish a match or be promoted
// to a modern VIN. Require a citation and both complete galleries.
function earlySerial(x: RepeatInput) {
  return !!x.counterpartPin && x.year >= 1900 && x.year < 1981 && /^(?!([A-Z0-9])\1+$)[A-Z0-9]{13}$/.test(x.vin);
}

function citesEarlierListing(html: string, url: string, earlier: string) {
  const marker = '<div class="detail-section detail-seller_notes">';
  const at = html.indexOf(marker);
  if (at < 0 || html.lastIndexOf(marker) !== at || html.slice(0, at).includes('class="comment')) return false;
  const section = balanced(html, at);
  if (!section?.startsWith('<h4>Seller Notes</h4><div class="detail-body"><ul>')) return false;
  const month = new Date(earlier).toLocaleDateString("en-US", { month: "long", year: "numeric", timeZone: "UTC" });
  const lead = " was offered on Cars &amp; Bids in " + month + ', with the prior listing shown ';
  const link = '<a rel="noopener noreferrer nofollow" class="ext-link" href="' + url + '" target="_blank">here</a>.</li>';
  return section.includes(lead + link) && section.split('href="' + url + '"').length === 2;
}

function earlierSerialListing(x: RepeatInput, v: any, e: any, a: any, s: any, title: string) {
  const id = e.source_listing_id, close = x.depth.endedAt!;
  if (s.platform !== "carsandbids" || s.fetch_method !== "firecrawl" ||
      e.source_platform !== "cars_and_bids" || e.extraction_source !== "carsandbids_api" ||
      e.extraction_method !== "api_v2_json" || e.extractor_version !== "cab-api-v2:1.1" ||
      e.sale_outcome !== "bid_to" || e.metadata.title !== title || e.currency_code !== "USD" || a.currency_code !== "USD" ||
      v.sale_status !== "not_sold" || v.is_for_sale !== false || v.asking_price != null ||
      typeof v.listing_title !== "string" || !v.listing_title.startsWith(title + " — ") || !sameClock(v.auction_end_date, e.ended_at) ||
      !/^[a-zA-Z0-9]{8}$/.test(id) || id !== a.source_listing_id || fold(id) === fold(x.lot) ||
      e.source_url !== x.url.replace("/" + x.lot + "/", "/" + id + "/") ||
      !(Date.parse(s.fetched_at) < Date.parse(close)) ||
      !s.html.includes('href="' + e.source_url + '#" class="auctions-toggle ') ||
      !citesEarlierListing(x.snapshot.html, e.source_url, e.ended_at)) return false;
  const fields = readRepeatFields(s.html);
  const old = parseCabDepth(s.html, new Date(s.fetched_at), id);
  const bids = old.comments.filter(c => c.bidAmount != null);
  return fields.get("vin") === x.vin && fields.get("make") === x.make && fields.get("model") === v.model &&
    readRepeatFields(x.snapshot.html).get("model") === v.model && fields.get("seller type") === "Private Party" &&
    x.sellerType === "private" && a.seller_type === "private" && !!e.seller_external_identity_id &&
    x.depth.seller?.name === old.seller?.name && old.seller?.profileUrl === x.depth.seller?.profileUrl &&
    old.seller?.name === a.seller_name && a.seller_name === e.seller_identifier &&
    old.outcome === "reserve_not_met" && !old.postAuctionSale && !old.buyer && !!old.endedAt &&
    sameClock(old.endedAt, e.ended_at) && old.amount === a.high_bid && old.bidCount === a.total_bids &&
    bids.length === a.total_bids && Math.max(...bids.map(c => c.bidAmount!)) === a.high_bid &&
    old.commentCount === e.comment_count && old.comments.length === e.comment_count + bids.length &&
    old.photos.length === old.photoCountClaimed && old.photos.length === x.depth.photos.length &&
    old.photos.every((url, i) => url === x.depth.photos[i]) && old;
}

// A separately pinned HTML page can prove a different auction even when
// the two venues use different identifiers and model catalogues. Do not
// treat the first vehicle match or the price on the parent as that proof.
function exactCounterpartClaim(x: RepeatInput, v: any, e: any, a: any, s: any) {
  const title = [x.year, x.make, x.model].join(" ");
  const url = e.source_url;
  const serial = earlySerial(x);
  if (!v.model || v.created_by_user_id || v.owner_shop_id || (!serial && !vinCheckDigitOk(x.vin)) ||
      v.make !== x.make || !v.listing_title || typeof url !== "string" ||
      a.source_url !== url || v.listing_url !== url || fold(v.discovery_url) !== fold(url) ||
      e.event_type !== "auction" || e.source_platform !== a.source ||
      e.price_basis_conflict || a.price_basis_conflict || e.identity_check != null ||
      e.sale_truth_role != null || e.price_verification != null || e.metadata?.withdrawn_at ||
      e.metadata?.post_auction_sale || a.raw_data?.post_auction_sale ||
      [e.currency_code, e.high_bid_currency, a.currency_code].some(code => code != null && code !== "USD") ||
      !(e.bid_count > 0) || e.bid_count !== a.total_bids || !a.source_listing_id ||
      a.lot_number !== a.source_listing_id || (e.lot_number != null && e.lot_number !== a.lot_number) ||
      !sameClock(e.ended_at, a.auction_end_date) || !(Date.parse(s.fetched_at) > Date.parse(e.ended_at)) ||
      !(Date.parse(s.fetched_at) <= Date.now()) || !(Date.parse(x.snapshot.fetched_at) <= Date.now()) ||
      !Number.isSafeInteger(a.high_bid) || a.high_bid <= 0 ||
      a.high_bid !== e.current_price || v.high_bid !== a.high_bid || (e.high_bid != null && e.high_bid !== a.high_bid)) return false;
  const sold = e.event_status === "sold";
  if (sold) {
    if (serial || e.sale_outcome !== "sold" || a.outcome !== "sold" || v.sale_status !== "sold" ||
        v.auction_outcome !== "sold" || (v.auction_status != null && v.auction_status !== "sold") ||
        !sameClock(e.sold_at, e.ended_at) || v.sale_date !== e.ended_at.slice(0, 10) ||
        [v.sale_price, a.winning_bid, e.final_price].some(n => n !== a.high_bid) ||
        [v.sold_price, v.winning_bid].some(n => n != null && n !== a.high_bid)) return false;
  } else if (e.event_status !== (serial ? "reserve_not_met" : "ended") || a.outcome !== "reserve_not_met" ||
      v.auction_status !== "ended" || v.auction_outcome !== "reserve_not_met" ||
      [v.sale_date, v.sale_price, v.sold_price, v.winning_bid, e.sold_at, e.final_price, a.winning_bid].some(n => n != null)) {
    return false;
  }

  const html = s.html;
  const meta = s.metadata;
  if (!meta || typeof meta !== "object" || Array.isArray(meta) || (meta.vehicle_matched !== undefined && meta.vehicle_matched !== true) ||
      (meta.vehicle_id != null && meta.vehicle_id !== v.id) ||
      (meta.auction_event_id != null && meta.auction_event_id !== a.id) ||
      (e.source_platform === "bat"
        ? (html.match(/<h1 class="post-title listing-post-title">/gi)?.length !== 1) ||
          html.match(/<h1 class="post-title listing-post-title">([^<]+)<\/h1>/i)?.[1]?.trim() !== v.listing_title
        : html.match(/<h1\b/gi)?.length !== 1 ||
          html.match(/<h1\b[^>]*>([^<]+)<\/h1>/i)?.[1]?.trim() !== (serial ? title : v.listing_title))) return false;

  if (serial) return earlierSerialListing(x, v, e, a, s, title);

  if (e.source_platform === "bat") {
    if (s.platform !== "bat" || s.fetch_method !== "direct" || meta.mode !== "free" ||
        !((meta.extractor === "extract-auction-comments" && meta.auction_event_id === a.id && meta.vehicle_id === v.id) ||
          meta.extractor === "extract-bat-core") ||
        !/^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+$/.test(url) ||
        e.source_listing_id !== url.slice(8) || (!sold && (v.sale_status !== "ended" || e.sale_outcome !== "bid_to")) ||
        !(Date.parse(s.fetched_at) < Date.parse(x.depth.endedAt!))) return false;
    const canonical = [...html.matchAll(/<link\b[^>]*rel="canonical"[^>]*>/gi)];
    const lot = [...html.matchAll(/<strong>Lot<\/strong>\s*#([0-9]+)</gi)];
    const chassis = readBatChassis(html);
    if (canonical.length !== 1 || !canonical[0][0].includes('href="' + url + '/"') ||
        lot.length !== 1 || lot[0][1] !== a.source_listing_id || chassis.statements !== 1 ||
        chassis.read?.kind !== "vin17" || !chassis.read.checkDigitOk || chassis.read.value !== x.vin) return false;
    // The title can also name mileage or the transmission. The latter must
    // be on this C&B page as a specification before a suffix can be omitted.
    const bare = v.listing_title.replace(/^\d+k-Mile /, "");
    if (bare !== [x.year, x.make, v.model].join(" ")) return false;
    if (bare !== title) {
      const gears = [...x.snapshot.html.matchAll(/<dt>Transmission<\/dt>\s*<dd[^>]*>([^<]*)<\/dd>/gi)];
      const suffix = gears[0]?.[1].match(/^Manual \(([4-7]-Speed)\)$/)?.[1];
      if (!suffix || gears.length !== 1 || bare !== title + " " + suffix) return false;
    }
    const result = summarizeAuction(html);
    const end = readOwnAuctionEnd(html);
    // BaT's terminal comment can follow its own closing stamp by one second.
    // The two ledgers must agree on one of those observed clocks. Some old
    // parents recorded just the UTC capture day. Never use it to date the sale.
    if (!result.parsed || result.hadCanceledBids || result.soldAfterReserveNotMet ||
        result.sold !== sold || result.reserveNotMet === sold || result.highBid !== a.high_bid ||
        (sold ? result.saleAmount : result.reserveNotMetAmount) !== a.high_bid || result.bidCount !== a.total_bids ||
        !end.postId || end.withdrawn || end.endsAt || !end.closedAt || !result.recordAt ||
        ![0, 1000].includes(Date.parse(result.recordAt) - Date.parse(end.closedAt)) ||
        ![end.closedAt, result.recordAt].some(t => sameClock(t, e.ended_at))) return false;
    return sameClock(v.auction_end_date, e.ended_at) || v.auction_end_date === end.closedAt.slice(0, 10) ||
      (!sold && v.auction_end_date === s.fetched_at.slice(0, 10) &&
        Date.parse(s.fetched_at) - Date.parse(end.closedAt) < 86400000);
  }

  // A later reserve miss cannot erase an earlier sale. Require the exact
  // later retained close and leave that more recent vehicle summary alone.
  if (sold || s.platform !== "carsandbids" || s.fetch_method !== "firecrawl" ||
      e.source_platform !== "cars_and_bids" || e.extraction_source !== "carsandbids_snapshot" ||
      e.extraction_method !== "dom_parse" || e.extractor_version !== "extract-cars-and-bids-core:3" ||
      e.sale_outcome != null || v.sale_status !== "not_sold" ||
      !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      url.split("/")[4] !== e.source_listing_id || a.source_listing_id !== e.source_listing_id ||
      fold(e.source_listing_id) === fold(x.lot) || v.listing_title !== title || v.model !== x.model ||
      !html.includes('href="' + url + '#" class="auctions-toggle ') ||
      !sameClock(v.auction_end_date, e.ended_at) || !(Date.parse(e.ended_at) > Date.parse(x.depth.endedAt!))) return false;
  const other = parseCabDepth(html, new Date(s.fetched_at), e.source_listing_id);
  const fields = readRepeatFields(html);
  return fields.get("vin") === x.vin && fields.get("make") === x.make &&
    fields.get("model") === readRepeatFields(x.snapshot.html).get("model") &&
    other.outcome === "reserve_not_met" && !other.postAuctionSale && !other.buyer && !!other.endedAt &&
    sameClock(other.endedAt, e.ended_at) && other.amount === a.high_bid && other.bidCount === a.total_bids &&
    !!other.seller?.name && other.seller.name === a.seller_name && a.seller_name === e.seller_identifier &&
    other.photos.length > 0 && other.photos.length === other.photoCountClaimed && other;
}

async function counterpartSale(db: DB, x: RepeatInput, v: any, e: any, a: any) {
  const pin = x.counterpartPin!;
  const s = await unique(db.from("listing_page_snapshots")
    .select("id,listing_url,metadata,html,html_sha256,fetched_at,platform,fetch_method")
    .eq("id", pin.id).eq("success", true).eq("http_status", 200), "counterpart archive");
  if (x.priorPin || s.id !== pin.id || s.id === x.expectedSnapshot || !s.html || s.listing_url !== e.source_url + "/" ||
      s.html_sha256 !== pin.digest || !/^[a-f0-9]{64}$/.test(pin.digest) || await sha256Hex(s.html) !== pin.digest) {
    throw new CabMatchConflict("Unverified C&B counterpart archive");
  }
  const proof = exactCounterpartClaim(x, v, e, a, s);
  if (!proof) throw new CabMatchConflict("Conflicting C&B counterpart archive");
  const anchor: Awaited<ReturnType<typeof priorSale>> = {
    snapshot_id: s.id, html_sha256: pin.digest, event_id: e.id, auction_id: a.id, listing_id: a.source_listing_id,
  };
  return { anchor, gallery: proof === true ? null : { url: e.source_url as string, photos: proof.photos, ...(earlySerial(x) && { citedSerial: true }) } };
}

// An existing classified ad has no matching auction row. Account for
// all of its native listings, including one ended predecessor if present.
async function classifiedEvidence(db: DB, x: RepeatInput, v: any, ads: any[], event: any) {
  function conflict(): never { throw new CabMatchConflict("Conflicting C&B classified history"); }
  if (!adPins(x.classifieds) || x.priorPin || x.counterpartPin || !x.pinnedUnsold ||
      x.depth.outcome !== "reserve_not_met" || x.year < 1981 || !(Date.parse(x.snapshot.fetched_at) <= Date.now()) ||
      !x.model || !startsWithModel(x.model, v.model) || v.make !== x.make ||
      !x.snapshot.html.includes("<h1>" + [x.year, x.make, x.model].join(" ") + "</h1>") ||
      (x.snapshot.html.match(/<h1\b/gi)?.length !== 1) ||
      v.status !== "discovered" || v.is_for_sale !== false || v.sale_status !== "available" ||
      v.owner_shop_id || v.created_by_user_id || v.discovery_url != null || v.listing_title != null ||
      [v.sale_price, v.sold_price, v.winning_bid, v.sale_date, v.auction_status, v.auction_outcome,
        v.auction_end_date, v.high_bid].some(n => n != null) ||
      ads.length !== x.classifieds.length || ads.filter(e => e.event_status === "active").length !== 1 ||
      new Set(ads.map(e => e.source_listing_id)).size !== ads.length || new Set(ads.map(e => e.id)).size !== ads.length ||
      new Set(ads.map(e => e.metadata?.snapshot_id)).size !== ads.length ||
      !ads.some(e => e.event_status === (ads.length === 2 ? "ended" : "active") &&
        v.asking_price === e.current_price && v.listing_url === "https://ebay.com/itm/" + e.source_listing_id)) conflict();
  const proof = [];
  for (const pin of x.classifieds) {
    const e = ads.find(r => r.metadata?.snapshot_id === pin.snapshot_id);
    if (!e?.metadata?.observation_id) conflict();
    const [page, receipt] = await Promise.all([
      unique(db.from("listing_page_snapshots")
        .select("id,platform,fetch_method,http_status,success,listing_url,fetched_at,html,html_sha256,metadata")
        .eq("id", pin.snapshot_id), "classified page"),
      unique(db.from("vehicle_observations")
        .select("id,vehicle_id,source_identifier,source_url,kind,is_superseded,extraction_method,observed_at,structured_data,extraction_metadata")
        .eq("id", e.metadata.observation_id), "classified observation"),
    ]);
    const result = await corroborateAd(v, x.depth.endedAt!, pin, e, page, receipt);
    if (!result) conflict();
    proof.push(result);
  }
  proof.sort((a, b) => a.listing_id.localeCompare(b.listing_id));
  if (event) {
    const saved = event.metadata?.classified_anchors;
    if (event.metadata?.repeat_anchor || !Array.isArray(saved) || saved.length !== proof.length ||
        proof.some((r, i) => !saved[i] || Object.keys(saved[i]).length !== Object.keys(r).length ||
          Object.entries(r).some(([k, value]) => saved[i][k] !== value))) conflict();
  }
  return proof;
}

async function verifyRepeatLinks(db: DB, input: RepeatInput, v: any, ids: string[], event: any, auction: any) {
  const { url, lot, snapshot } = input;
  const keys = [lot, lot.toLowerCase()];
  const variants = lotUrls(url);
  await Promise.all([
    absent(db.from("vehicles").select("id").in("listing_url", variants).is("deleted_at", null), "listing URL"),
    onlyClaim(db.from("vehicle_events").select("id").in("source_url", variants), event?.id, "event URL"),
    onlyClaim(db.from("vehicle_events").select("id").in("source_platform", ["cars_and_bids", "carsandbids", "cars-and-bids"])
      .in("source_listing_id", keys), event?.id, "event ID"),
    onlyClaim(db.from("auction_events").select("id").in("source_url", variants), auction?.id, "auction URL"),
    checkCustody(db, v.id, [v.id, ...ids, event?.id, auction?.id].filter(Boolean)),
  ]);
  const receipt = await unique(db.from("vehicle_observations")
    .select("id,vehicle_id,source_identifier,source_url,is_superseded,extraction_method,observed_at")
    .eq("kind", "listing").in("source_identifier", keys), "listing observation", true);
  if (receipt && (receipt.vehicle_id !== v.id || receipt.source_identifier !== lot || receipt.source_url !== url ||
      receipt.is_superseded || receipt.extraction_method !== "dom_parse" ||
      !sameClock(receipt.observed_at, snapshot.fetched_at))) {
    throw new CabMatchConflict("Conflicting C&B repeat observation");
  }
  verifyContinuation(input, receipt, event, auction);
  return { existingReceipt: receipt?.id as string | undefined,
    eventId: event?.id as string | undefined, auctionId: auction?.id as string | undefined,
    sellerId: event?.seller_external_identity_id as string | undefined };
}

// Narrow admission for retained listings on one unclaimed chassis.
// More complex histories remain held. All lookups are read-only and bounded.
export async function proveCabRepeat(db: DB, input: RepeatInput) {
  const { vehicleId, url, lot, vin, year, make, classifieds } = input;
  if (classifieds !== undefined && !adPins(classifieds)) throw new CabMatchConflict("Invalid C&B classified pins");
  const { baseModel, declared, day, unsold, headline } = checkPage(input);
  const [v, events, auctions] = await Promise.all([
    unique(db.from("vehicles")
      .select("id,vin,year,make,model,listing_title,listing_url,discovery_url,status,listing_kind,is_public,deleted_at,merged_into_vehicle_id,owner_id,user_id,created_by_user_id,owner_shop_id,uploaded_by,ownership_verified,auction_end_date,high_bid,sale_price,sold_price,winning_bid,sale_date,sale_status,auction_outcome,auction_status,asking_price,is_for_sale")
      .in("vin", [vin, vin.toLowerCase()]).is("deleted_at", null), "repeat vehicle"),
    episodes(db.from("vehicle_events")
      .select("id,metadata,lot_number,high_bid,high_bid_currency,currency_code,price_verification,sale_outcome,extraction_method,extraction_source,extractor_version,bid_count,comment_count,seller_identifier,seller_external_identity_id,vehicle_id,source_listing_id,source_url,source_platform,event_type,event_status,current_price,price_basis_conflict,final_price,ended_at,sold_at,duplicate_of_event_id,merged_from_vehicle_id,identity_check,sale_truth_role,source_suspect")
      .eq("vehicle_id", vehicleId), url, !!input.priorPin, classifieds?.length),
    episodes(db.from("auction_events")
      .select("id,raw_data,lot_number,currency_code,high_bid,price_basis_conflict,total_bids,seller_name,seller_type,vehicle_id,source_listing_id,source_url,source,outcome,winning_bid,auction_end_date,duplicate_of,merged_from_vehicle_id")
      .eq("vehicle_id", vehicleId), url, false, classifieds ? 0 : undefined),
  ]);
  const { earlier: e, current: event } = events;
  const { earlier: a, current: auction } = auctions;
  if (v.id !== vehicleId || v.vin !== vin || v.year !== year || fold(v.make) !== fold(make) || (unsold && !classifieds
      ? headline !== year + " " + fold(make) + " " + fold(v.model) || fold(input.model) !== fold(v.model)
      : !input.counterpartPin && fold(v.model) !== baseModel) ||
      v.status !== (classifieds ? "discovered" : "active") || !v.is_public || v.listing_kind !== "vehicle" || v.deleted_at || v.merged_into_vehicle_id ||
      v.owner_id || v.user_id || v.uploaded_by || v.ownership_verified) {
    throw new CabMatchConflict("Protected or mismatched C&B repeat vehicle");
  }
  if (classifieds) {
    const ads = await classifiedEvidence(db, input, v, events.ads ?? [], event);
    const links = await verifyRepeatLinks(db, input, v, ads.map(r => r.event_id), event, auction);
    return { ...links, declared, classifiedAnchors: ads, anchor: undefined, counterpartGallery: null };
  }
  if (event?.metadata?.classified_anchors) throw new CabMatchConflict("Missing C&B classified pins");
  const prior = fold(e.source_url);
  if (e.vehicle_id !== v.id || a.vehicle_id !== v.id || a.duplicate_of || e.duplicate_of_event_id ||
      e.merged_from_vehicle_id || a.merged_from_vehicle_id || e.identity_check === "mismatch" ||
      e.sale_truth_role === "duplicate" || e.source_suspect?.length) throw new CabMatchConflict("Held C&B anchor");
  let counterpart;
  if (input.counterpartPin) {
    counterpart = await counterpartSale(db, input, v, e, a);
  } else if (unsold) {
    if (!laterUnsold(v, e, a, day)) throw new CabMatchConflict("Unproven later unsold auction for C&B");
  } else if (!prior || !e.source_listing_id || !["cars_and_bids", "bat"].includes(e.source_platform) ||
      (e.source_platform === "cars_and_bids"
        ? !prior.startsWith("https://carsandbids.com/auctions/" + fold(e.source_listing_id) + "/") ||
          fold(e.source_listing_id) === fold(lot)
        : !prior.startsWith("https://bringatrailer.com/listing/")) ||
      a.source !== e.source_platform || a.source_listing_id !== e.source_listing_id ||
      [v.listing_url, a.source_url].some(u => fold(u) !== prior) ||
      ((!input.priorPin || v.discovery_url != null) && fold(v.discovery_url) !== prior) ||
      (v.auction_outcome && v.auction_outcome !== "sold") || (v.auction_status && v.auction_status !== "sold") ||
      v.sale_status !== "sold" || e.event_type !== "auction" || e.event_status !== "sold" || a.outcome !== "sold" ||
      !(v.sale_price > 0) || a.winning_bid !== v.sale_price || e.final_price !== v.sale_price ||
      [v.sold_price, v.winning_bid].some(p => p != null && p !== v.sale_price) ||
      !v.sale_date || !(Date.parse(v.sale_date) < Date.parse(day)) ||
      [e.ended_at, e.sold_at ?? e.ended_at, a.auction_end_date].some(t => t?.slice(0, 10) !== v.sale_date)) {
    throw new CabMatchConflict("Unproven prior C&B sale");
  }

  const anchor = input.priorPin ? await priorSale(db, input, v, e, a, events.shadowId) : counterpart?.anchor;
  const stamped = event?.metadata?.repeat_anchor;
  if (event && ((!!anchor !== !!stamped) || (anchor &&
      (Object.keys(stamped).length !== Object.keys(anchor).length ||
        Object.entries(anchor).some(([k, value]) => stamped[k] !== value))))) {
    throw new CabMatchConflict("Changed C&B repeat anchor");
  }
  const links = await verifyRepeatLinks(db, input, v, [e.id, a.id, events.shadowId], event, auction);
  return { ...links, declared, anchor, counterpartGallery: counterpart?.gallery, classifiedAnchors: undefined };
}

export async function verifyRepeatSeller(db: DB, row: LotSignalRow, accepted: number | "if-present" | "required") {
  if (typeof accepted === "number" && accepted !== 1) throw Error("Missing C&B repeat seller receipt");
  await absent(db.from("record_quarantine").select("row_id").eq("tbl", "vehicle_events")
    .eq("row_id", row.event_id).is("released_at", null), "new event quarantine");
  const saved = await unique(db.from("lot_quality_signal").select("value,evidence")
    .eq("event_id", row.event_id).eq("signal", row.signal).eq("method", row.method), "seller signal", accepted === "if-present");
  if (!saved) return false;
  if (saved.value !== row.value || saved.evidence?.basis !== "declared" ||
      saved.evidence?.field !== row.evidence.field || saved.evidence?.text !== row.evidence.text) {
    throw new CabMatchConflict("Mismatched C&B repeat seller receipt");
  }
  return true;
}
