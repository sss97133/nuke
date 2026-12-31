import { assertEquals, assertRejects, assertThrows } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { sha256Hex } from "../_shared/batAuctionRecord.ts";
import { readClosedDiscussion, recoverThread } from "./retainedDiscussion.ts";

const uuid = (n: number) => "10000000-0000-4000-8000-" + n.toString().padStart(12, "0");
const lot = "3aBcDE12";
const url = "https://carsandbids.com/auctions/" + lot + "/2000-test";
const vin = "TESTCAR1234567890";
const a = {
  source_listing_id: lot, source_url: url, id: uuid(2), vehicle_id: uuid(1), total_bids: 2,
  auction_end_date: "2020-02-11T19:14:30Z", outcome: "sold", winning_bid: 6200, high_bid: 6200,
};
const bid = (id: string, value: number) =>
  `<li data-id="${id}" class="bid"><a class="user" href="/user/test">test</a>` +
  '<span class="time" title="February 11, 2020 @ 1:55 PM"></span>' +
  `<div class="placed-bid"><span class="bid-value">$${value}</span></div></li>`;
const s = {
  fetched_at: "2026-12-10T00:00:00Z", listing_url: url, metadata: { view: "bid_history_only" },
  html: `<a href="${url}#"></a><dt>VIN</dt><dd>${vin}</dd>` +
    '<ul class="bid-stats"><li class="ended">Sold for <span class="bid-value">$6,200</span></li>' +
    '<li class="num-bids"><span class="value">2</span></li><li class="num-comments"><span class="value">1300</span></li>' +
    '<li class="time-ended">2/11/20</li></ul><p class="end-time">Ended February 11th, 2020 at 2:14 PM EST</p>' +
    '<div class="cnb-details-comments">' + bid("high", 6200) + bid("first", 6000) + "</div>",
};

Deno.test("filtered history binds the printed year, clock, VIN, exact lot and full bid count", () => {
  const d = readClosedDiscussion(s, a, vin);
  assertEquals([d.bids, d.messages, d.bidOnly], [2, 0, true]);
  assertThrows(() => readClosedDiscussion({ ...s, metadata: {} }, a, vin));
  assertThrows(() => readClosedDiscussion(s, a, vin.toLowerCase()));
  for (const change of [
    { source_listing_id: lot.toLowerCase() }, { total_bids: 3 }, { high_bid: 6400 },
    { winning_bid: null }, { auction_end_date: "2020-02-11T19:15:00Z" },
  ]) assertThrows(() => readClosedDiscussion(s, { ...a, ...change }, vin));
  for (const html of [s.html.replace('11th, 2020', '11th, 2021'), s.html.replace('"first"', '"high"'),
    s.html.replace('1:55 PM', '2:16 PM'), s.html.replace('1:55 PM', '?')]) {
    assertThrows(() => readClosedDiscussion({ ...s, html }, a, vin));
  }
});

Deno.test("readback precedes append and only both linked ledgers complete the repair", async () => {
  const body = { snapshot_id: uuid(3), vehicle_id: a.vehicle_id, auction_id: a.id, html_sha256: await sha256Hex(s.html) };
  const entry = (id: string, value: number) => ({
    id, auction_event_id: a.id, source_comment_id: id, bid_amount: value, auction_comment_id: id,
  });
  const held = [entry("high", 6200)];
  const bids = [...held];
  const tables: Record<string, unknown[]> = {
    auction_events: [a], vehicles: [{ vin }], vehicle_events: [{ source_url: url, event_status: "sold", bid_count: 2 }],
    listing_page_snapshots: [s], auction_comments: held, external_auction_bids: bids,
  };
  const db = { from(table: string) {
    const rows = tables[table];
    const q: any = { select: () => q, eq: () => q, is: () => q, order: () => q,
      in: (key: string, values: string[]) => { assertEquals(key, "source_url"); assertEquals(values, [url, url + "/"]); return q; },
      range: () => ({ data: rows }), limit: () => ({ data: rows }) };
    return q;
  } };
  const never = async () => { throw Error("unexpected write"); };
  tables.listing_page_snapshots = [{ ...s, listing_url: url + "/" }];
  const slash = await recoverThread(db, body, never);
  assertEquals([slash.missing, slash.complete], [1, false]);
  tables.auction_events.push({ ...a, source_url: url + "/" });
  await assertRejects(() => recoverThread(db, { ...body, apply: true }, never), Error, "auction");
  tables.auction_events.pop();
  tables.listing_page_snapshots = [{ ...s, listing_url: url + "//" }];
  await assertRejects(() => recoverThread(db, body, never), Error, "capture URL");
  tables.listing_page_snapshots = [s];
  const preview = await recoverThread(db, body, never);
  assertEquals([preview.missing, preview.complete], [1, false]);
  await assertRejects(() => recoverThread(db, { ...body, html_sha256: "f".repeat(64), apply: true }, never), Error, "digest");
  const mismatch = entry("first", 3000);
  held.push(mismatch);
  await assertRejects(() => recoverThread(db, { ...body, apply: true }, never), Error, "conflicting entry");
  held.pop();
  const applied = await recoverThread(db, { ...body, apply: true }, async (vid, aid, link, end, rows) => {
    assertEquals([vid, aid, link, end?.toISOString(), rows.length], [a.vehicle_id, a.id, url, a.auction_end_date.replace("Z", ".000Z"), 2]);
    held.push(entry("first", 6000));
    return { commentsWritten: 1, thread: { comments_landed: 0, bids_landed: 1 } };
  });
  assertEquals(applied.success, false);
  await assertRejects(() => recoverThread(db, { ...body, apply: true }, never), Error, "prior receipts");
  bids.push(entry("first", 6000));
  const settled = await recoverThread(db, { ...body, apply: true }, never);
  assertEquals([settled.success, settled.complete, settled.missing], [true, true, 0]);
});

Deno.test("removed author accounts for one native comment, never a new identity or a missing bid", () => {
  const marker = '<li data-id="gone" id="comment-gone" class="comment "><div class="username">' +
    '<span class="user">[removed]</span></div><div class="content"><div class="message"><p>text</p></div></div></li>';
  const page = { ...s, metadata: {}, html: s.html.replace("1300", "1") + marker };
  const read = readClosedDiscussion(page, a, vin);
  assertEquals([read.bids, read.messages, read.removed, read.comments.length], [2, 0, 1, 2]);
  for (const html of [page.html.replace('[removed]', 'anonymous'), page.html.replace('class="comment "', 'class="bid "'),
    page.html.replace('id="comment-gone"', 'id="comment-other"'), page.html + marker,
    page.html.replace('class="username"', 'class="content"'), page.html.replace('>2</span>', '>3</span>')]) {
    assertThrows(() => readClosedDiscussion({ ...page, html }, a, vin));
  }
});

Deno.test("a short number is admissible only as a previously cited chassis, never through the VIN path", () => {
  const capture = { ...s, html: s.html.replace(vin, "554411") };
  assertThrows(() => readClosedDiscussion(capture, a, "554411"));
  assertThrows(() => readClosedDiscussion(capture, a, { chassis: "554412" }));
  assertEquals(readClosedDiscussion(capture, a, { chassis: "554411" }).bids, 2);
  assertThrows(() => readClosedDiscussion({ ...capture, html: capture.html + "<dt>VIN</dt><dd>554411</dd>" },
    a, { chassis: "554411" }));
});
