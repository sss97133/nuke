import { legacyCabCommentId } from "../_shared/batAuctionRecord.ts";
import type { CabComment } from "./cabPage.ts";

// Parsed entries, newly inserted rows and retained, linked evidence are
// different counts. Count a bid once only when its ledger entry agrees.
export async function cabThreadReceipt(
  db: { from: (table: string) => any }, eventId: string, vehicleId: string, comments: Pick<CabComment, "id" | "bidAmount">[],
) {
  const claimed = new Map(comments.map(c => [c.id, c.bidAmount]));
  const messages = new Set<string>();
  const byComment = new Map<string, string>();
  const bids = new Set<string>();
  for (const table of ["auction_comments", "external_auction_bids"]) {
    if (table === "external_auction_bids" && !byComment.size) break;
    for (let from = 0; ; from += 500) {
      const isBid = table === "external_auction_bids";
      const fields = isBid ? "id,auction_comment_id,source_comment_id,bid_amount" : "id,source_comment_id,content_hash,bid_amount";
      let query = db.from(table).select(fields).eq("auction_event_id", eventId).eq("vehicle_id", vehicleId);
      if (isBid) query = query.is("superseded_by", null);
      const { data, error } = await query.order("id").range(from, from + 499);
      if (error || !Array.isArray(data)) throw new Error("Missing " + table + " receipts");
      for (const row of data) {
        if (isBid) {
          const key = byComment.get(row.auction_comment_id);
          if (key && (!row.source_comment_id || row.source_comment_id === key) &&
            claimed.get(key) === Number(row.bid_amount)) bids.add(key);
        } else {
          const key = row.source_comment_id ?? legacyCabCommentId(row.content_hash);
          if (!key || !claimed.has(key)) continue;
          if (claimed.get(key) == null && row.bid_amount == null) messages.add(key);
          else if (claimed.get(key) === Number(row.bid_amount) && Number(row.bid_amount) > 0) byComment.set(row.id, key);
        }
      }
      if (data.length < 500) break;
    }
  }
  return { comments_landed: messages.size, bids_landed: bids.size };
}
