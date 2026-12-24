/** Public BaT Pusher events, measured 2026-10-04. No auction-clock inference.
 * Raw frames become immutable observations; the native auction record alone
 * qualifies a result. Transport receipt time is explicit when event time is absent.
 */
import { buildAuctionCommentRows, sha256Hex, summarizeAuction } from "./batAuctionRecord.ts";

export const BAT_LIVE_MODE = "bat_live_events_v1";
export const BAT_LIVE_COLLECT_MODE = "bat_live_collect_v1";
export const BAT_PUBLIC_SOCKET = "wss://ws-us3.pusher.com/app/dea479875ad558950918?protocol=7&client=js&version=7.0.0&flash=false";
export interface BatLiveTarget {
  id: string; vehicle_id: string; post_id: number; source_url: string;
  last_comment_id: number;
}
export interface BatLiveFrame {
  monitored_auction_id: string; event: string; data: Record<string, any>;
  received_at: string; transport: "public_pusher" | "missed_comments" | "direct_html";
  /** Saved while an older comment of the lot is refused: it must not move the recovery cursor past that comment. */
  after_refused?: true;
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function batUrl(value: string): string {
  const u = new URL(value);
  if (u.protocol !== "https:" || !["bringatrailer.com", "www.bringatrailer.com"].includes(u.hostname)
    || !/^\/listing\/[^/]+\/?$/.test(u.pathname) || u.search || u.hash) throw new Error("invalid_bat_listing_url");
  return `https://bringatrailer.com${u.pathname.replace(/\/$/, "")}`;
}
const positive = (v: any) => typeof v === "number" && Number.isFinite(v) && v > 0 ? v : null;
const amount = (v: any) => typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : null;
const integer = (v: any) => Number.isSafeInteger(v) && v >= 0 ? v : null;
const unix = (v: any) => positive(v) && v >= 1577836800 && v < 4102444800 ? new Date(v * 1000).toISOString() : null;

// Native metadata frames expose a member link without a username field. Keep
// the displayed source alias only when its one canonical member route agrees.
// This is the current high bidder label, not a buyer or resolved person identity.
function metadataHighBidder(data: Record<string, any>): string | null {
  if (typeof data.high_bidder_username === "string") return data.high_bidder_username;
  if (typeof data.high_bidder_link !== "string" || data.high_bidder_link.length > 1024) return null;
  const match = /^(?:by|<span class="data-listing-high-bidder-link-text-by">by<\/span>)[ \t\r\n]+<a href="https:\/\/bringatrailer\.com\/member\/([A-Za-z0-9._-]{1,80})\/?" target="_blank">([A-Za-z0-9._-]{1,80})<\/a>$/.exec(data.high_bidder_link);
  return match && match[1].toLowerCase() === match[2].toLowerCase() ? match[2] : null;
}

export async function prepareBatLiveFrame(frame: BatLiveFrame, target: BatLiveTarget) {
  if (!uuid.test(target.id) || !uuid.test(target.vehicle_id) || !Number.isSafeInteger(target.post_id) || target.post_id <= 0
    || frame.monitored_auction_id !== target.id || !frame.data || typeof frame.data !== "object" || Array.isArray(frame.data)
    || !/^[a-z][a-z0-9-]{0,80}$/.test(frame.event) || !Number.isFinite(Date.parse(frame.received_at))
    || !["public_pusher", "missed_comments", "direct_html"].includes(frame.transport)) throw new Error("invalid_bat_live_frame");
  const sourceUrl = batUrl(target.source_url);
  const d = frame.data;
  const comment = frame.event === "comment-added" ? d.comment : null;
  const postId = d.post_id ?? comment?.post ?? (frame.event === "comments-updated" ? d.content : null);
  if (postId != null && Number(postId) !== target.post_id) throw new Error("bat_live_post_mismatch");
  if (comment?.post != null && Number(comment.post) !== target.post_id) throw new Error("bat_live_post_mismatch");
  const qualifiedComment = comment && positive(comment.id) && unix(comment.timestamp) && Number(comment.post) === target.post_id;
  const projectionError = comment && !qualifiedComment ? "native_comment_identity_or_source_clock_unqualified" : null;
  const nativeTime = qualifiedComment ? unix(comment.timestamp) : null;
  const observedAt = nativeTime || frame.received_at;
  // Native comment identity survives reconnect and overlap. Other source events
  // have no published sequence/id: retain distinct 5-second receipt windows,
  // including reversals, and claim neither exact publication time nor exactly-once delivery.
  const identity = comment && positive(comment.id) ? `comment:${comment.id}` : `receipt-window:${Math.floor(Date.parse(frame.received_at) / 5000)}`;
  const rawJson = JSON.stringify({ event: frame.event, data: d });
  if (new TextEncoder().encode(rawJson).byteLength > 262144) throw new Error("bat_live_frame_too_large");
  // A native comment (every bid is one) is keyed on its BaT comment id alone: the same bid arrives by public_pusher,
  // missed_comments and direct_html with differently shaped frames, and hashing the frame body made three rows of one
  // bid (110 of 172 vehicle+amount pairs in a 20-minute read, 2026-10-15). Frames without a native id keep the body hash.
  const hash = await sha256Hex(comment && positive(comment.id)
    ? [target.id, sourceUrl, identity, frame.event].join("|")
    : [target.id, sourceUrl, identity, rawJson].join("|"));
  const auction = summarizeAuction(qualifiedComment ? [comment] : []);
  const outcome = auction.sold ? "sold" : auction.reserveNotMet ? "reserve_not_met" : null;
  const endAt = unix(d.end_timestamp ?? comment?.end_timestamp ?? d.listing_card_data?.timestamp_end);
  const metadata = frame.event === "metadata-updated";
  const stats = frame.event === "stats-updated";
  const commentRows = qualifiedComment ? await buildAuctionCommentRows({ rawComments: [comment], listingUrlNorm: sourceUrl,
    vehicleId: target.vehicle_id, auctionEventId: null, endAt: endAt ? new Date(endAt) : null }) : [];
  if (commentRows[0]) commentRows[0].content_hash = await sha256Hex(`bat|${sourceUrl}|native-comment:${comment.id}`);
  return {
    monitored_auction_id: target.id, post_id: target.post_id, vehicle_id: target.vehicle_id, source_url: sourceUrl,
    event: frame.event, source_identifier: `public-live:${target.post_id}:${frame.event}:${identity}:${hash}`,
    content_hash: hash, observed_at: observedAt, received_at: frame.received_at,
    kind: outcome ? "sale_result" : comment ? (commentRows[0]?.comment_type === "bid" ? "bid" : "comment") : "listing",
    content_text: comment ? String(comment.content ?? "") : null,
    raw_frame_json: rawJson, transport: frame.transport,
    clock_basis: nativeTime ? "native_comment_timestamp" : "collector_receipt_time_publication_unknown",
    end_at: endAt, current_bid: metadata ? amount(d.current_numeric) : positive(commentRows[0]?.bid_amount),
    bid_count: metadata ? integer(d.count) : null,
    high_bidder: metadata ? metadataHighBidder(d) : null,
    views: stats ? integer(d.views_numeric) : null, watchers: stats ? integer(d.watchers_numeric) : null,
    comment_count: frame.event === "comments-updated" ? integer(d.numeric) : null,
    ...(frame.after_refused === true ? { after_refused: true } : {}),
    native_comment_id: qualifiedComment ? comment.id : null, comment_row: commentRows[0] ?? null, projection_error: projectionError,
    outcome, sale_amount: outcome === "sold" ? auction.saleAmount : null,
    sale_at: outcome === "sold" ? auction.recordAt : null,
    buyer: outcome === "sold" ? auction.buyer : null,
    author_profile_url: commentRows[0] ? `https://bringatrailer.com/member/${encodeURIComponent(commentRows[0].author_username)}` : null,
  };
}

export class BatLiveAdmissionError extends Error {
  constructor(readonly category: "transient" | "semantic", message: string) { super(message); }
}
export function isTransientBatLiveAdmission(error: unknown): boolean {
  return error instanceof BatLiveAdmissionError && error.category === "transient";
}

const commentId = (f: BatLiveFrame) => f.event === "comment-added" ? positive(Number(f.data.comment?.id)) : null;

/** One acknowledgement loop, ordered within each lot. The canonical batch owner
 * already accepts multiple lots. Isolate a rejected batch without discarding its
 * unacknowledged prefixes or making every healthy lot pay one HTTP round trip.
 * A single comment the intake refuses while its lot's other frames save is set aside,
 * so it cannot hold the lot. The recovery cursor stays before it and the next recovery
 * asks for it again: one refused attempt per recovery, until the lot leaves the window. */
export class BatLiveBuffer {
  private frames: BatLiveFrame[] = [];
  private draining = false;
  private failures = new Map<string, string>();
  private semanticFailures = new Set<string>();
  private refused = new Map<string, Map<number, string>>();
  private width = new Map<string, number>();
  constructor(private admit: (frames: BatLiveFrame[]) => Promise<void>, private capacity = 5000) {}
  get pending() { return this.frames.length; }
  get oldestReceivedAt() { return this.frames[0]?.received_at ?? null; }
  statusFor(id: string) {
    const frames = this.frames.filter(f => f.monitored_auction_id === id);
    return { pending: frames.length, oldestReceivedAt: frames[0]?.received_at ?? null,
      error: this.failures.get(id) ?? this.refused.get(id)?.values().next().value ?? null };
  }
  private mark(f: BatLiveFrame): BatLiveFrame {
    const id = commentId(f), refused = this.refused.get(f.monitored_auction_id);
    return id && refused && [...refused.keys()].some(r => r < id) ? { ...f, after_refused: true } : f;
  }
  private saved(batch: BatLiveFrame[]) {
    for (const f of batch) {
      const id = commentId(f), refused = this.refused.get(f.monitored_auction_id);
      if (id && refused?.delete(id) && !refused.size) this.refused.delete(f.monitored_auction_id);
    }
  }
  /** The lot's first frame was refused alone. Set it aside only if another frame of the lot saves; otherwise the lot
   * itself is refused and everything stays queued. Arrivals only append, so positions hold while admission waits. */
  private async setAside(head: BatLiveFrame, error: unknown): Promise<boolean> {
    const lot = head.monitored_auction_id, id = commentId(head);
    if (!id) return false;
    const others = this.frames.flatMap((f, i) => f.monitored_auction_id === lot && f !== head && commentId(f) !== id ? [i] : []).slice(0, 49);
    const refused = this.refused.get(lot) ?? new Map<number, string>(), known = refused.has(id);
    this.refused.set(lot, refused.set(id, `refused_comment:${id}:${String(error)}`.slice(0, 500)));
    for (const at of new Set([others[0], others[others.length - 1]])) {
      if (at === undefined) break;
      try { await this.admit([this.mark(this.frames[at])]); }
      catch (e) {
        if (!isTransientBatLiveAdmission(e)) continue;
        if (!known) refused.delete(id);
        throw e;
      }
      this.saved([this.frames[at]]);
      const first = this.frames.indexOf(head);
      this.frames = this.frames.filter((_, i) => i !== at && i !== first);
      return true;
    }
    if (!known) refused.delete(id);
    if (!refused.size) this.refused.delete(lot);
    return false;
  }
  push(frame: BatLiveFrame) {
    if (this.frames.length >= this.capacity) throw new Error("bat_live_unacknowledged_capacity_exceeded");
    this.frames.push(frame);
  }
  async flush() {
    if (this.draining) return;
    this.draining = true;
    try {
      const rejected = new Set<string>();
      let firstFailure: unknown;
      let isolate = this.semanticFailures.size > 0;
      while (true) {
        const next = this.frames.find(f => !rejected.has(f.monitored_auction_id));
        if (!next) break;
        const id = next.monitored_auction_id;
        const batch = this.frames.filter(f => !rejected.has(f.monitored_auction_id)
          && (!isolate || f.monitored_auction_id === id)).slice(0, isolate ? this.width.get(id) ?? 50 : 50);
        const counts = new Map<string, number>();
        for (const f of batch) counts.set(f.monitored_auction_id, (counts.get(f.monitored_auction_id) ?? 0) + 1);
        try {
          await this.admit(batch.map(f => this.mark(f)));
          this.saved(batch);
          // Only remove the acknowledged prefix of each lot. Arrivals appended
          // while admission waits, including repeated frame objects, stay queued.
          this.frames = this.frames.filter(f => {
            const remaining = counts.get(f.monitored_auction_id) ?? 0;
            if (!remaining) return true;
            counts.set(f.monitored_auction_id, remaining - 1);
            return false;
          });
          for (const lot of counts.keys()) { this.failures.delete(lot); this.semanticFailures.delete(lot); }
          const width = this.width.get(id);
          if (isolate && width) { if (width < 25) this.width.set(id, width * 2); else this.width.delete(id); }
        } catch (error) {
          if (isTransientBatLiveAdmission(error)) {
            for (const lot of counts.keys()) this.failures.set(lot, `admission:${String(error)}`.slice(0, 500));
            // Availability does not identify a poison lot. Preserve this atomic
            // prefix and retry it once on the next drain, without fan-out.
            throw error;
          }
          // A mixed atomic rejection establishes no per-lot failure. Retry its
          // unchanged prefixes separately; canonical intake remains idempotent.
          if (counts.size > 1) { isolate = true; continue; }
          // Narrow to the one refused frame. The width is kept between drains, so a
          // lot refused as a whole costs at most three requests per drain.
          if (batch.length > 1) { isolate = true; this.width.set(id, Math.ceil(batch.length / 2)); continue; }
          let aside = false;
          try { aside = await this.setAside(next, error); }
          catch (e) { this.failures.set(id, `admission:${String(e)}`.slice(0, 500)); throw e; }
          if (aside) { this.width.delete(id); this.failures.delete(id); this.semanticFailures.delete(id); continue; }
          rejected.add(id);
          this.semanticFailures.add(id);
          this.failures.set(id, `admission:${String(error)}`.slice(0, 500));
          firstFailure ??= error;
        }
      }
      if (rejected.size) throw firstFailure;
    } finally { this.draining = false; }
  }
}
