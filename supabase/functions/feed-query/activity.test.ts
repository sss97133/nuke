// Run: deno test supabase/functions/feed-query/activity.test.ts
// The feed-query activity segment (feed consolidation step 2): parse rules, the
// card mapping over feed_event_items rows, and the keyset query built against the
// view — against a fake client that records every builder call, in the style of
// extract-facebook-marketplace's tests.
import {
  activityCursor,
  activityDisplayPrice,
  activityItem,
  fetchActivitySegment,
  parseActivityRequest,
  type FeedEventItemRow,
} from "./activity.ts";

function equal(actual: unknown, expected: unknown, note = "") {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${note} expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
  }
}
function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

const EVENT_ID = "11111111-1111-4111-8111-111111111111";
const VEHICLE_ID = "22222222-2222-4222-8222-222222222222";

function row(over: Partial<FeedEventItemRow> = {}): FeedEventItemRow {
  return {
    event_id: EVENT_ID,
    item_type: "new_listing",
    vehicle_id: VEHICLE_ID,
    source_platform: "facebook_marketplace",
    source_listing_id: "1234567890",
    source_url: "https://www.facebook.com/marketplace/item/1234567890/",
    event_type: "listing",
    event_status: "active",
    price_kind: "asking",
    current_price: 4000,
    buy_now_price: null,
    final_price: null,
    currency_code: "USD",
    event_at: "2026-12-03T05:50:00.000Z",
    created_at: "2026-12-03T05:50:00.000Z",
    year: 1979,
    make: "Chevrolet",
    model: "Blazer",
    series: null,
    trim: null,
    primary_image_url: "https://example.test/primary.jpg",
    thumbnail_url: "https://example.test/thumb.jpg",
    display_price: 4500,
    ...over,
  };
}

interface Call { table: string; ops: Array<[string, unknown[]]> }
function fakeSupabase(result: { data?: unknown; error?: unknown }) {
  const calls: Call[] = [];
  const client = {
    from(table: string) {
      const call: Call = { table, ops: [] };
      calls.push(call);
      const builder: any = new Proxy({}, {
        get(_t, prop: string) {
          if (prop === "then") return (resolve: any, reject: any) => Promise.resolve(result).then(resolve, reject);
          return (...args: unknown[]) => {
            call.ops.push([prop, args]);
            return builder;
          };
        },
      });
      return builder;
    },
  };
  return { client, calls };
}
const op = (call: Call, name: string) => call.ops.filter((o) => o[0] === name).map((o) => o[1]);

Deno.test("parse: defaults are both item types, limit 50, no cursor", () => {
  const parsed = parseActivityRequest({});
  assert("request" in parsed, "parses");
  equal(parsed.request.itemTypes, ["new_listing", "sold"]);
  equal(parsed.request.limit, 50);
  equal(parsed.request.cursorVal, null);
});

Deno.test("parse: limit clamps to 1..200 and sources keep their underscores", () => {
  const parsed = parseActivityRequest({
    limit: 9999,
    included_sources: ["facebook_marketplace", " bring a trailer! "],
  });
  assert("request" in parsed, "parses");
  equal(parsed.request.limit, 200);
  equal(parsed.request.includedSources, ["facebook_marketplace", "bring a trailer"]);
});

Deno.test("parse: an item_types list with no valid type is an error, valid subsets pass", () => {
  const bad = parseActivityRequest({ item_types: ["price_change", "new_images"] });
  assert("error" in bad, "price_change/new_images are not step-2 types");
  const good = parseActivityRequest({ item_types: ["sold", "bogus"] });
  assert("request" in good, "parses");
  equal(good.request.itemTypes, ["sold"]);
});

Deno.test("parse: a cursor must be timestamp::uuid", () => {
  const ok = parseActivityRequest({ cursor: `2026-12-03T05:50:00.000Z::${EVENT_ID}` });
  assert("request" in ok, "parses");
  equal(ok.request.cursorId, EVENT_ID);
  const bad = parseActivityRequest({ cursor: "2026-12-03::not-a-uuid" });
  assert("error" in bad, "rejects a non-uuid cursor id");
});

Deno.test("price: sold shows final_price, a listing shows current_price, MV price is the fallback", () => {
  equal(activityDisplayPrice(row({ item_type: "sold", final_price: 22000 })), 22000);
  equal(activityDisplayPrice(row({})), 4000);
  equal(activityDisplayPrice(row({ current_price: null, buy_now_price: 3900 })), 3900);
  equal(activityDisplayPrice(row({ current_price: null, buy_now_price: null })), 4500);
  equal(activityDisplayPrice(row({ item_type: "sold", final_price: null, display_price: null, current_price: null })), null);
});

Deno.test("item: card identity is the vehicle, the episode keeps its own event_id", () => {
  const item = activityItem(row({ item_type: "sold", event_status: "sold", final_price: 22000 }));
  equal(item.id, VEHICLE_ID);
  equal(item.event_id, EVENT_ID);
  equal(item.item_type, "sold");
  equal(item.is_sold, true);
  equal(item.display_price, 22000);
  equal(item.discovery_source, "facebook_marketplace");
  equal(item.listing_url, "https://www.facebook.com/marketplace/item/1234567890/");
  equal(item.thumbnail_url, "https://example.test/thumb.jpg");
});

Deno.test("fetch: queries the view in event_at/event_id keyset order with the 14-day horizon", async () => {
  const rows = [row({}), row({ event_id: "33333333-3333-4333-8333-333333333333" })];
  const { client, calls } = fakeSupabase({ data: rows, error: null });
  const parsed = parseActivityRequest({ limit: 1 });
  assert("request" in parsed, "parses");
  const out = await fetchActivitySegment(client, parsed.request, new Date("2026-12-03T06:00:00.000Z"));
  assert("items" in out, "succeeds");
  equal(calls.length, 1);
  equal(calls[0].table, "feed_event_items");
  equal(op(calls[0], "in")[0], ["item_type", ["new_listing", "sold"]]);
  equal(op(calls[0], "lte")[0], ["event_at", "2026-12-17T06:00:00.000Z"]);
  equal(op(calls[0], "order"), [["event_at", { ascending: false }], ["event_id", { ascending: true }]]);
  equal(op(calls[0], "limit")[0], [2], "limit + 1 probes for a next page");
  equal(out.items.length, 1);
  equal(out.next_cursor, activityCursor(rows[0]));
});

Deno.test("fetch: source filters and the cursor become PostgREST predicates; last page has no cursor", async () => {
  const { client, calls } = fakeSupabase({ data: [row({})], error: null });
  const parsed = parseActivityRequest({
    included_sources: ["facebook_marketplace"],
    excluded_sources: ["sbx"],
    cursor: `2026-12-03T05:50:00.000Z::${EVENT_ID}`,
  });
  assert("request" in parsed, "parses");
  const out = await fetchActivitySegment(client, parsed.request, new Date("2026-12-03T06:00:00.000Z"));
  assert("items" in out, "succeeds");
  equal(op(calls[0], "in")[1], ["source_platform", ["facebook_marketplace"]]);
  const ors = op(calls[0], "or").map((a) => a[0] as string);
  assert(ors.some((s) => s.includes("source_platform.not.in.(\"sbx\")")), "exclusion keeps unsourced rows");
  assert(
    ors.some((s) => s === `event_at.lt.2026-12-03T05:50:00.000Z,and(event_at.eq.2026-12-03T05:50:00.000Z,event_id.gt.${EVENT_ID})`),
    "keyset predicate matches the order",
  );
  equal(out.next_cursor, null);
});

Deno.test("fetch: a query error is returned, never thrown", async () => {
  const { client } = fakeSupabase({ data: null, error: { message: "canceling statement due to statement timeout", code: "57014" } });
  const parsed = parseActivityRequest({});
  assert("request" in parsed, "parses");
  const out = await fetchActivitySegment(client, parsed.request);
  assert("error" in out, "error surfaces");
  equal((out.error as { code: string }).code, "57014");
});
