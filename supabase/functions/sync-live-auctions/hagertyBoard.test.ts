import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { hagertyArchivePage } from "../_shared/hagertyDoor.ts";
import { hagertyChanged, parseHagertyBoard, syncHagerty } from "./hagertyBoard.ts";

// Three lots of https://www.hagerty.com/marketplace/search as saved 2026-12-31 00:43Z: their links, documents and places.
const PAGE = await Deno.readTextFile(new URL("./fixtures/hagerty_search_2026-12-31.html", import.meta.url));
const NOW = Date.parse("2026-12-31T00:43:00Z");
const JEEP = "1e3e85a6-bc72-4e94-afcc-81ad4184d47c", VETTE = "9dd30aa9-37e4-4c30-a3fc-444c088d2b37", OLDS = "155d6e8b-e172-4a6d-a87f-241c488396f4";
const JEEP_URL = `https://www.hagerty.com/marketplace/auction/2023-Jeep-Wrangler/${JEEP}`;
// a page whose last place is a classified: the auctions end here
const LAST = PAGE.replace(new RegExp(`("AuctionVehicleSearchNode:\\{\\\\"id\\\\":\\\\"${OLDS}\\\\"\\}":\\{"__typename":")AuctionVehicleSearchNode`), "$1ClassifiedVehicleSearchNode");

type Row = Record<string, unknown>;
function db(opts: { error?: string | null; vehicles?: Row[]; last?: Row[]; noSource?: boolean; claimMisses?: boolean } = {}) {
  const claims: { patch: Row; where: unknown[] }[] = [];
  const source = { id: "src", last_sync_error: opts.error ?? null };
  // live_auction_board_sync with an error stores the text on the source row
  const rpc = (_: string, a: Row) => { source.last_sync_error = a.p_error as string; return Promise.resolve({ data: null, error: null }); };
  const from = (table: string) => {
    let patch: Row | null = null, picked: Row[] = table === "vehicles" ? opts.vehicles ?? [] : opts.last ?? [];
    const where: unknown[] = [];
    const q: any = { // deno-lint-ignore-line no-explicit-any
      select: () => q, is: (c: string, v: unknown) => (where.push([c, "is", v]), q), eq: (c: string, v: unknown) => (where.push([c, v]), q),
      in: (c: string, vs: unknown[]) => { if (table === "vehicles") picked = picked.filter((r) => vs.includes(r[c])); return q; },
      update: (p: Row) => (patch = p, q),
      single: () => Promise.resolve(opts.noSource ? { data: null, error: { message: "timeout" } } : { data: { ...source }, error: null }),
      then: (ok: (v: unknown) => unknown) => { if (patch) claims.push({ patch, where }); return Promise.resolve({ data: patch ? (opts.claimMisses ? [] : [{ id: "v" }]) : picked, error: null }).then(ok); },
    };
    return q;
  };
  return { client: { from, rpc }, claims, source };
}
function pages(...answers: { html: string | null; error?: string; statusCode?: number }[]) {
  const asked: { url: string; options: unknown }[] = [];
  const get = (url: string, options: unknown) => { asked.push({ url, options }); return Promise.resolve({ source: "direct" as const, ...answers[asked.length - 1] }); };
  return { asked, get: get as any }; // deno-lint-ignore-line no-explicit-any
}
function keeper() {
  const kept: Row[] = [];
  return { kept, keep: ((_: unknown, i: Row) => { kept.push(i); return Promise.resolve({ status: "retained", snapshot_id: "s", html_sha256: "h", fetched_at: "" }); }) as any }; // deno-lint-ignore-line no-explicit-any
}
const noPause = () => Promise.resolve();
// the lots close 2026-12-31 19:00-19:10Z: the reader runs at the time the page was saved
async function at<T>(ms: number, run: () => Promise<T>): Promise<T> {
  const real = Date.now;
  Date.now = () => ms;
  try { return await run(); } finally { Date.now = real; }
}

Deno.test("Hagerty page: bid in dollars, count, close and link, as the page shows them", () => {
  const board = parseHagertyBoard(PAGE, NOW)!;
  assertEquals([board.lots.length, board.full, board.unread], [3, true, 0]);
  const { node: _, ...jeep } = board.lots[0];
  assertEquals(jeep, {
    id: JEEP, url: JEEP_URL, title: "11k-Mile 2023 Jeep Wrangler Rubicon 392", year: 2023, make: "Jeep", model: "Wrangler",
    ends: "2026-12-31T19:00:00.000Z", current_bid: 33000, bid_count: 22, has_reserve: true,
    image: "https://hagerty-marketplace-prod.imgix.net/assets/Ga3BP-gNrdmDqnNV7Qc_fw.jpg",
  });
});

Deno.test("Hagerty page: a closed lot is left out, a lot without a link is counted, another page shape is no board", () => {
  assertEquals(parseHagertyBoard(PAGE, Date.parse("2026-12-31T19:01:00Z"))!.lots.map((l) => l.id), [VETTE, OLDS]);
  assertEquals(parseHagertyBoard(PAGE.replace(/<a href="[^"]+Jeep[^"]+">lot<\/a>/, ""), NOW)!.unread, 1);
  assertEquals(parseHagertyBoard("<html><body>hello</body></html>", NOW), null);
  assertEquals(parseHagertyBoard(PAGE.replace("marketplaceExplore", "somethingElse"), NOW), null);
});

Deno.test("the next page is asked for only while a page is full, each once and under our own name", async () => {
  const one = pages({ html: LAST, statusCode: 200 });
  const r1 = await at(NOW, () => syncHagerty(db().client, true, one.get, keeper().keep, noPause));
  assertEquals([one.asked.map((a) => a.url), r1.truncated, r1.auctions.length], [["https://www.hagerty.com/marketplace/search"], false, 2]);
  const two = pages({ html: PAGE, statusCode: 200 }, { html: LAST, statusCode: 200 });
  const r2 = await at(NOW, () => syncHagerty(db().client, true, two.get, keeper().keep, noPause));
  assertEquals(two.asked, [
    { url: "https://www.hagerty.com/marketplace/search", options: { publicOnly: true, timeout: 10_000 } },
    { url: "https://www.hagerty.com/marketplace/search?page=2", options: { publicOnly: true, timeout: 10_000 } },
  ]);
  assertEquals(r2.truncated, false);
});

// One search page: `auctions` open lots from number `from`, then `classifieds`; `total` is the page's count of everything for sale.
function made(from: number, auctions: number, classifieds = 0, total = 1074) {
  const state: Row = {}, edges: Row[] = [];
  let links = "";
  for (let i = 0; i < auctions + classifieds; i++) {
    const id = `lot-${from + i}`, type = i < auctions ? "AuctionVehicleSearchNode" : "ListingVehicleSearchNode";
    state[`${type}:${id}`] = { __typename: type, id, year: "1970", make: "Ford", model: "Mustang", auctionTitle: id, status: "ACTIVE",
      endDateTime: "2027-01-08T19:00:00.000Z", currentHighestBid: { amount: 100000 }, successfulBidCount: 3, hasReserve: true };
    edges.push({ node: { __ref: `${type}:${id}` } });
    links += `<a href="/marketplace/auction/1970-Ford-Mustang/${id}">lot</a>`;
  }
  state.ROOT_QUERY = { marketplaceSearch: { search: { "marketplaceExplore:{}": { "paginated:{}": { totalCount: total, edges } } } } };
  return { html: `<script id="__NEXT_DATA__" type="application/json">${JSON.stringify({ props: { pageProps: { __APOLLO_STATE__: state } } })}</script>${links}`, statusCode: 200 };
}
const read = (p: ReturnType<typeof pages>, now = NOW) => at(now, () => syncHagerty(db().client, true, p.get, keeper().keep, noPause));

Deno.test("the board is read until a page holds more than auctions, or nothing: 33, 66, 67 and 108 lots, each complete", async () => {
  for (const lots of [33, 66, 67, 108]) {
    const auctions = (i: number) => Math.max(0, Math.min(33, lots - i * 33)), last = Math.floor(lots / 33) + 1;
    const mixed = pages(...Array.from({ length: last }, (_, i) => made(i * 33, auctions(i), 33 - auctions(i))));
    const bare = pages(...Array.from({ length: Math.ceil(lots / 33) + 1 }, (_, i) => made(i * 33, auctions(i)))); // no classifieds: an empty page is the end
    for (const p of [mixed, bare]) {
      const r = await read(p);
      assertEquals([r.auctions.length, r.truncated, r.state, r.error, r.write_errors], [lots, false, undefined, null, []], `${lots} lots`);
    }
    assertEquals([mixed.asked.length, bare.asked.length], [last, Math.ceil(lots / 33) + 1]);
  }
});

Deno.test("one pause before each further page, none before the first", async () => {
  const steps: string[] = [], p = pages(made(0, 33), made(33, 33), made(66, 1, 32));
  await at(NOW, () => syncHagerty(db().client, true, ((u: string, o: unknown) => (steps.push("page"), p.get(u, o))) as any, keeper().keep, // deno-lint-ignore-line no-explicit-any
    () => (steps.push("pause"), Promise.resolve())));
  assertEquals(steps, ["page", "pause", "page", "pause", "page"]);
});

Deno.test("six full pages, or no time for the next one, are an incomplete board that says so", async () => {
  const six = pages(...Array.from({ length: 7 }, (_, i) => made(i * 33, 33)));
  const r = await read(six);
  assertEquals([r.auctions.length, six.asked.length, r.truncated, r.state], [198, 6, true, "incomplete: more auctions after page 6, not read"]);
  let clock = NOW;
  const slow = pages(made(0, 33), made(33, 33), made(66, 1, 32));
  const real = Date.now;
  Date.now = () => clock;
  try {
    const s = await syncHagerty(db().client, true, ((u: string, o: unknown) => (clock += 16_000, slow.get(u, o))) as any, keeper().keep, noPause); // deno-lint-ignore-line no-explicit-any
    assertEquals([slow.asked.length, s.auctions.length, s.truncated, s.state], [2, 66, true, "incomplete: more auctions after page 2, not read"]);
  } finally { Date.now = real; }
});

Deno.test("a first page without places is no board; a list that moved, a lot without a link or a failed page is an incomplete one", async () => {
  assertEquals((await read(pages(made(0, 0)))).error, "Hagerty search page 1: not in the shape read here");
  const moved = await read(pages(made(0, 33), made(34, 5, 28, 1073)));
  assertEquals([moved.auctions.length, moved.truncated, moved.state], [38, true, "incomplete: the list changed while its pages were read"]);
  const bare = made(0, 3, 30);
  const unread = await read(pages({ ...bare, html: bare.html.replace(/<a href="[^"]+lot-1">lot<\/a>/, "") }));
  assertEquals([unread.auctions.length, unread.truncated, unread.state], [2, true, "incomplete: 1 lots without a link or close"]);
  const no = { html: null, error: "HTTP 500", statusCode: 500 };
  const cut = await read(pages({ html: PAGE, statusCode: 200 }, no, no));
  assertEquals([cut.error, cut.truncated, cut.auctions.length, cut.write_errors, cut.state],
    [null, true, 3, ["Hagerty search page 2: HTTP 500"], "incomplete: Hagerty search page 2: HTTP 500"]);
});

// The three readers as they ask: the board, and the feed and the lot importer through hagertyArchivePage.
type Answer = { html: string | null; error?: string; statusCode?: number };
const SEARCH = "https://www.hagerty.com/marketplace/search";
const READERS: Record<string, (client: unknown, ...answers: Answer[]) => Promise<{ stop: string | null; asked: { url: string; options: unknown }[] }>> = {
  board: async (client, ...answers) => {
    const p = pages(...answers);
    return { stop: (await syncHagerty(client, true, p.get, keeper().keep, noPause)).error, asked: p.asked };
  },
  feed: async (client, ...answers) => {
    const p = pages(...answers);
    return { stop: (await hagertyArchivePage(client, SEARCH, { skipCache: true, callerName: "poll-listing-feeds" }, p.get)).stop, asked: p.asked };
  },
  importer: async (client, ...answers) => {
    const p = pages(...answers);
    return { stop: (await hagertyArchivePage(client, JEEP_URL, { maxAgeSec: 3600, callerName: "extract-hagerty-listing" }, p.get)).stop, asked: p.asked };
  },
};
const OK: Answer = { html: LAST, statusCode: 200 };

for (const [name, refused] of Object.entries(READERS)) {
  Deno.test(`a refusal at the ${name} stops all three readers for 24 hours; the 25th hour asks again`, async () => {
    for (const no of [{ html: null, error: "HTTP 403", statusCode: 403 }, { html: null, error: "HTTP 429", statusCode: 429 }, { html: null, error: "Blocked by site", statusCode: 200 }]) {
      const d = db();
      const first = await at(NOW, () => refused(d.client, no, OK));
      assertEquals(first.asked.length, 1); // no second try
      assert(first.stop!.startsWith("Hagerty refused 2026-12-31T00:43:00.000Z"), first.stop!);
      assertEquals(d.source.last_sync_error, first.stop);
      for (const read of Object.values(READERS)) {
        const later = await at(NOW + 86_399_000, () => read(d.client, OK));
        assertEquals([later.asked.length, later.stop], [0, first.stop]); // the same text goes back, so the stop does not move
        const next = await at(NOW + 25 * 3_600_000, () => read(d.client, OK));
        assertEquals([next.asked.length > 0, next.stop], [true, null]);
      }
    }
  });

  Deno.test(`the ${name}: a timeout or a 5xx is asked once more, the same way, and is no refusal`, async () => {
    for (const no of [{ html: null, error: "The signal has been aborted" }, { html: null, error: "HTTP 503", statusCode: 503 }]) {
      const d = db();
      const r = await at(NOW, () => refused(d.client, no, OK));
      assertEquals([r.asked.length, r.stop, d.source.last_sync_error], [2, null, null]);
      assertEquals(r.asked[0], r.asked[1]);
      assertEquals((await at(NOW, () => refused(d.client, no, no))).asked.length, 2);
      assertEquals(d.source.last_sync_error, null);
      const then = await at(NOW, () => refused(db().client, no, { html: null, error: "HTTP 403", statusCode: 403 }));
      assert(then.stop!.startsWith("Hagerty refused "));
    }
  });
}

Deno.test("the feed and the importer ask under our own name and never the paid route", async () => {
  for (const name of ["feed", "importer"]) {
    const o = (await at(NOW, () => READERS[name](db().client, OK))).asked[0].options as Row;
    assertEquals([o.useFirecrawl, o.firecrawlOnBlock, o.directFetchOptions], [false, false, { publicOnly: true }]);
  }
  const importer = await Deno.readTextFile(new URL("../extract-hagerty-listing/index.ts", import.meta.url));
  assertEquals(/archiveFetch\(|fetchPage\(|firecrawlScrape\(|firecrawlOnBlock/.test(importer), false); // no way round the door
});

Deno.test("a refusal on page 2 stops, and one that lands during the read is not cleared by it", async () => {
  const second = pages({ html: PAGE, statusCode: 200 }, { html: null, error: "HTTP 403", statusCode: 403 });
  assert((await at(NOW, () => syncHagerty(db().client, true, second.get, keeper().keep, noPause))).error!.startsWith("Hagerty refused "));
  const d = db(), text = `Hagerty refused ${new Date(NOW).toISOString()} (HTTP 403): no request for 24 hours`;
  const during = () => { d.source.last_sync_error = text; return Promise.resolve({ source: "direct" as const, ...OK }); };
  const r = await at(NOW, () => syncHagerty(d.client, true, during, keeper().keep, noPause));
  assertEquals([r.error, r.auctions.length], [text, 0]);
});

Deno.test("no request when the stop cannot be read, and nothing is returned to store over it", async () => {
  for (const read of Object.values(READERS)) await assertRejects(() => read(db({ noSource: true }).client, OK), Error, "Hagerty not asked");
});

Deno.test("a car held by key is claimed, a car held by URL keeps its own, an unknown lot goes on the schedule only", async () => {
  const d = db({ vehicles: [
    { id: "v1", listing_url: null, platform_source: null, source_listing_key: `hagerty:${JEEP}` },
    { id: "v2", listing_url: `https://www.hagerty.com/marketplace/auction/2008-Chevrolet-Corvette/${VETTE}`, platform_source: "hagerty-marketplace", source_listing_key: null },
  ] });
  const p = pages({ html: PAGE, statusCode: 200 }, { html: LAST, statusCode: 200 });
  const r = await at(NOW, () => syncHagerty(d.client, true, p.get, keeper().keep, noPause));
  assertEquals(r.auctions.map((a) => [a.external_id, a.schedule_only]), [[JEEP, false], [VETTE, false], [OLDS, true]]);
  assertEquals(d.claims, [{ patch: { listing_url: JEEP_URL, platform_source: "hagerty-marketplace" }, where: [["id", "v1"], ["listing_url", "is", null], ["platform_source", "is", null]] }]);
});

Deno.test("a claim that matched no row keeps the lot off the vehicles upsert", async () => {
  const d = db({ claimMisses: true, vehicles: [{ id: "v1", listing_url: null, platform_source: null, source_listing_key: `hagerty:${JEEP}` }] });
  const r = await at(NOW, () => syncHagerty(d.client, true, pages({ html: LAST, statusCode: 200 }).get, keeper().keep, noPause));
  assertEquals(r.auctions.map((a) => a.schedule_only), [true, true]);
});

Deno.test("only lots that changed are kept, as documents and not as a page", async () => {
  const same = (id: string, cents: number, n: number, end: string) => ({ external_auction_id: id, current_bid_cents: cents, bid_count: n, auction_end_time: end });
  const lots = parseHagertyBoard(PAGE, NOW)!.lots;
  const last = lots.map((l) => same(l.id, l.current_bid! * 100, l.bid_count!, l.ends.replace(".000Z", "+00:00")));
  assertEquals(hagertyChanged(lots, last), []);
  last[1].bid_count--;
  const k = keeper(), quiet = keeper();
  await at(NOW, () => syncHagerty(db({ last }).client, true, pages({ html: PAGE, statusCode: 200 }, { html: PAGE, statusCode: 200 }).get, k.keep, noPause));
  assertEquals(k.kept.length, 1);
  assertEquals(JSON.parse(k.kept[0].html as string).map((n: Row) => n.id), [VETTE]);
  last[1].bid_count++;
  await at(NOW, () => syncHagerty(db({ last }).client, true, pages({ html: PAGE, statusCode: 200 }, { html: PAGE, statusCode: 200 }).get, quiet.keep, noPause));
  assertEquals(quiet.kept.length, 0);
});
