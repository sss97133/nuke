// Append missing native entries from a retained C&B discussion or Bid History.
// A filtered capture is never a replacement for the auction or the vehicle.
import { legacyCabCommentId, sha256Hex } from "../_shared/batAuctionRecord.ts";
import { parseCabDepth, parseEnd, repeatedSlotAlbum, type CabComment } from "./cabPage.ts";
import { saveCabGallery } from "./cabGallery.ts";
import { cabThreadReceipt } from "./cabThread.ts";

type Client = { from: (table: string) => any };
type Request = { snapshot_id: string; auction_id: string; vehicle_id: string; html_sha256: string; gallery_observation_id?: string };
type Binding = { vehicle_id: string; source_listing_id: string; source_url: string; total_bids: number;
  auction_end_date: string; high_bid: number; outcome: string; winning_bid: number | null };
type Capture = { html: string; fetched_at: string; metadata: { view?: string } };

function requireProof(good: unknown, why: string): asserts good {
  if (!good) throw new Error("C&B thread refused: " + why);
}

export function readClosedDiscussion(s: Capture, a: Binding, subject: string | { chassis: string }) {
  const { html, fetched_at } = s;
  const url = a.source_url;
  const lot = url.match(/^https:\/\/carsandbids\.com\/auctions\/([A-Za-z0-9]+)\/[a-z0-9-]+$/)?.[1];
  const vin = typeof subject === "string" ? subject : subject.chassis;
  const valid = typeof subject === "string" ? /^[A-Z0-9]{11,17}$/.test(vin) : /^[A-Z0-9]{5,10}$/.test(vin);
  requireProof(lot && lot === a.source_listing_id && html.includes('href="' + url + '#"') &&
    valid && [...html.matchAll(/<dt>VIN<\/dt>/gi)].length === 1 &&
    html.match(/<dt>VIN<\/dt><dd[^>]*>\s*([A-Z0-9]{5,17})\s*<\/dd>/i)?.[1] === vin, "identity");
  const parsed = parseCabDepth(html, new Date(fetched_at), lot);
  const close = Date.parse(a.auction_end_date);
  let pageClose = parsed.endedAt;
  // Older pages put the year before "at". Bind it to the printed short date
  // as well, so the capture year can never silently replace the auction year.
  if (!pageClose) {
    const phrase = html.match(/class="end-time">([^<]+)</)?.[1] ?? "";
    const year = phrase.match(/, (20\d\d) at /)?.[1];
    const short = html.match(/class="time-ended">(\d{1,2}\/\d{1,2}\/\d\d)</)?.[1];
    requireProof(year && short && short.endsWith("/" + year.slice(-2)), "year");
    pageClose = parseEnd(phrase.replace(", " + year, ""), short, new Date(fetched_at));
  }
  requireProof(pageClose && Math.floor(close / 60000) === Date.parse(pageClose) / 60000 &&
    close < Date.parse(fetched_at) && parsed.outcome !== "active", "clock");
  const bids = parsed.comments.filter(c => c.bidAmount != null);
  const high = Number(a.high_bid);
  const bidOnly = s.metadata?.view === "bid_history_only";
  requireProof((a.outcome === "sold" && Number(a.winning_bid) === high && parsed.outcome === "sold") ||
    (a.outcome === "reserve_not_met" && a.winning_bid === null &&
      (parsed.outcome === a.outcome || (bidOnly && parsed.outcome === "ended"))), "result");
  requireProof(high > 0 && high === parsed.amount && a.total_bids === parsed.bidCount &&
    bids.length === parsed.bidCount && Math.max(...bids.map(b => b.bidAmount!)) === high &&
    bids.every(b => b.bidAmount! > 0 && Date.parse(b.postedAt!) <= close), "bids");
  requireProof(parsed.comments.every(c => c.author && c.postedAt && Date.parse(c.postedAt) <= Date.parse(fetched_at) &&
    /^[a-zA-Z0-9]+$/.test(c.id)) && new Set(parsed.comments.map(c => c.id)).size === parsed.comments.length, "entries");
  const messages = parsed.comments.length - bids.length;
  const flagged = (html.match(/<li\b[^>]*class="flagged-comment"/g) ?? []).length;
  // A removed account is rendered as an unlinked placeholder. Acknowledge
  // only its own native comment row, never a quote, bid, or missing author.
  const removed = new Set<string>();
  const visible = new Set(parsed.comments.map(c => c.id));
  const stream = html.slice(Math.max(0, html.indexOf("cnb-details-comments")));
  for (const match of stream.matchAll(/<li data-id="([a-zA-Z0-9]+)"(?: id="comment-\1")? class="comment\s*">/g)) {
    const end = stream.indexOf("</li>", match.index);
    if (end < 0) continue;
    const row = stream.slice(match.index + match[0].length, end);
    const head = row.split('<div class="content">', 1)[0];
    if (head.includes('<span class="user">[removed]</span>') && !head.includes('<a class="user"') &&
        !row.includes("<li") && !row.includes('class="placed-bid') && row.includes('<div class="message">')) {
      if (parsed.comments.some(c => c.id === match[1] && c.author === "Unknown" && !c.profileUrl)) continue;
      requireProof(!removed.has(match[1]) && !visible.has(match[1]), "removed entry");
      removed.add(match[1]);
    }
  }
  requireProof(bidOnly ? messages === 0 : messages + flagged + removed.size === parsed.commentCount, "incomplete discussion");
  return { comments: parsed.comments, endAt: new Date(close), url, bidOnly, messages, bids: bids.length,
    flagged, removed: removed.size };
}

export async function inspectRetainedThread(db: Client, body: Request) {
  const { snapshot_id, auction_id, vehicle_id, html_sha256 } = body;
  requireProof([snapshot_id, auction_id, vehicle_id].every(id => typeof id === "string" &&
    /^[0-9a-f-]{36}$/.test(id)) && /^[a-f0-9]{64}$/.test(html_sha256), "pins");
  const one = async (q: any, label: string) => {
    const { data, error } = await q.limit(2);
    requireProof(!error && Array.isArray(data) && data.length === 1, label);
    return data[0];
  };
  const s = await one(db.from("listing_page_snapshots")
    .select("listing_url,html,fetched_at,metadata").eq("id", snapshot_id).eq("html_sha256", html_sha256)
    .eq("platform", "carsandbids").eq("fetch_method", "firecrawl").eq("success", true).eq("http_status", 200), "capture");
  requireProof(s.html && await sha256Hex(s.html) === html_sha256, "digest");
  // The target worker archives a trailing slash. The event and the page's
  // own auction link use the canonical path. Keep the case-sensitive lot key.
  const canonical = s.listing_url?.replace(/\/$/, "");
  requireProof(canonical && !canonical.endsWith("/"), "capture URL");
  const variants = [canonical, canonical + "/"];
  const a = await one(db.from("auction_events")
    .select("id,vehicle_id,source_listing_id,source_url,outcome,total_bids,auction_end_date,high_bid,winning_bid,duplicate_of")
    .eq("source", "cars_and_bids").in("source_url", variants), "auction");
  requireProof(a.source_url === canonical && a.id === auction_id && a.vehicle_id === vehicle_id && !a.duplicate_of, "auction owner");
  const v = await one(db.from("vehicles").select("vin,year,listing_title,listing_url,status").eq("id", vehicle_id).eq("is_public", true)
    .eq("listing_kind", "vehicle").is("merged_into_vehicle_id", null).is("deleted_at", null), "vehicle");
  const e = await one(db.from("vehicle_events").select("source_url,bid_count,event_status,duplicate_of_event_id")
    .eq("source_platform", "cars_and_bids").eq("vehicle_id", vehicle_id).in("source_url", variants)
    .eq("source_listing_id", a.source_listing_id), "listing event");
  requireProof(e.source_url === canonical && e.bid_count === a.total_bids && e.event_status === a.outcome && !e.duplicate_of_event_id, "listing result");
  // The earlier chassis reader has already cited an advertised label on
  // this very car and lot. It does not become a VIN or bind a different sale.
  let subject = v.vin;
  if (v.vin == null && v.year < 1981 && v.listing_url === canonical && v.status === "active") {
    const label = await one(db.from("vehicle_identifiers").select("value,value_norm,quote,rule_status")
      .eq("vehicle_id", vehicle_id).eq("kind", "chassis").eq("source_url", canonical)
      .eq("source_kind", "listing_text").eq("extractor", "cab_quick_facts_chassis_v1")
      .is("superseded_at", null).is("source_image_id", null), "chassis");
    requireProof(label.value === label.value_norm && label.quote === "VIN " + label.value &&
      ["in_range", "no_rule"].includes(label.rule_status) && Number.isInteger(v.year) &&
      v.listing_title?.startsWith(v.year + " ") && s.html.includes("<h1>" + v.listing_title + "</h1>"), "chassis subject");
    subject = { chassis: label.value };
  }
  requireProof(subject, "subject");
  const page = readClosedDiscussion(s, a, subject);
  const expected = new Map(page.comments.map(c => [c.id, c.bidAmount]));
  const seen = new Set<string>();
  for (let from = 0; ; from += 500) {
    const { data, error } = await db.from("auction_comments")
      .select("id,auction_event_id,source_comment_id,content_hash,bid_amount")
      .eq("vehicle_id", vehicle_id).eq("platform", "cars_and_bids").order("id").range(from, from + 499);
    requireProof(!error && Array.isArray(data), "inventory");
    for (const r of data) {
      const key = r.source_comment_id ?? legacyCabCommentId(r.content_hash);
      if (!expected.has(key)) {
        requireProof(r.auction_event_id !== auction_id || r.bid_amount == null, "unmatched prior bid");
        continue;
      }
      requireProof(r.auction_event_id === auction_id && !seen.has(key) &&
        (r.bid_amount == null ? null : Number(r.bid_amount)) === expected.get(key), "conflicting entry");
      seen.add(key);
    }
    if (data.length < 500) break;
  }
  const before = await cabThreadReceipt(db, auction_id, vehicle_id, page.comments);
  requireProof(before.bids_landed > 0 && before.bids_landed + before.comments_landed === seen.size, "prior receipts");
  let album: ReturnType<typeof repeatedSlotAlbum> = null;
  if (body.gallery_observation_id !== undefined) {
    requireProof(/^[0-9a-f-]{36}$/.test(body.gallery_observation_id) && !page.bidOnly &&
      v.vin && v.status === "active" && v.listing_url === canonical && seen.size === page.comments.length,
      "archive album owner");
    // Only the queue receipt that named this exact DOM capture and
    // recorded a preview-only landing can authorize an album extension.
    const q = await one(db.from("import_queue").select("revision_detail")
      .eq("vehicle_id", vehicle_id).eq("snapshot_id", snapshot_id).eq("listing_url", canonical)
      .eq("revision_reason", "thin_landing").eq("status", "revision").is("outcome", null), "queue receipt");
    const r = q.revision_detail?.cab_control_retry_receipt_v1;
    album = repeatedSlotAlbum(s.html, a.source_listing_id);
    requireProof(album && r?.kind === "landed" && r.vehicle_id === vehicle_id && r.listing_url === canonical &&
      r.snapshot_id === snapshot_id && r.observation_id === body.gallery_observation_id &&
      r.completeness?.photos_landed === 9 && r.completeness.photos_claimed === album.slots, "numbered album");
    const source = await one(db.from("vehicle_observations").select("structured_data")
      .eq("id", r.observation_id).eq("vehicle_id", vehicle_id).eq("source_identifier", a.source_listing_id)
      .eq("source_url", canonical).eq("kind", "listing").eq("extraction_method", "dom_parse")
      .eq("is_superseded", false), "album observation");
    requireProof(v.listing_title && source.structured_data?.title === v.listing_title &&
      s.html.includes("<h1>" + v.listing_title + "</h1>"), "album title");
  }
  return { ...page, before, seen, missing: page.comments.length - seen.size, album };
}

export type ThreadWriter = (vehicleId: string, eventId: string, url: string, endAt: Date | null, comments: CabComment[], retained?: Set<string>) =>
  Promise<{ commentsWritten: number; thread: { comments_landed: number; bids_landed: number } }>;

export async function recoverThread(db: Client, body: Request & { apply?: boolean }, write: ThreadWriter) {
  const { before, seen, missing, comments, endAt, url, messages, bids, bidOnly, flagged, removed, album } = await inspectRetainedThread(db, body);
  const result = body.apply === true && missing > 0
    ? await write(body.vehicle_id, body.auction_id, url, endAt, comments, seen) : { thread: before, commentsWritten: 0 };
  let gallery;
  if (album) {
    const saved = await saveCabGallery(db, body.vehicle_id, url, album.photos, album.slots, {
      source_observation_id: body.gallery_observation_id!, snapshot_id: body.snapshot_id, html_sha256: body.html_sha256,
      byUrl: new Map(album.photos.map(u => [u, { category: "gallery", photo_id: null }])),
      domAnchors: album.anchors, preview: body.apply !== true,
    });
    requireProof(!saved.error, "album links");
    gallery = { slots: album.slots, distinct: album.photos.length, inserted: saved.inserted, landed: saved.landed };
  }
  const complete = result.thread.bids_landed === bids && result.thread.comments_landed === messages &&
    (!gallery || gallery.landed === gallery.distinct);
  return { success: body.apply !== true || complete, complete, before, missing, messages, bids, bidOnly, flagged, removed, gallery, ...result };
}
