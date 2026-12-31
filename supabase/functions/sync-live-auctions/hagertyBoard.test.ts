import { assert, assertEquals } from "jsr:@std/assert@1";
import { hagertyChanged, hagertyStopped, parseHagertyBoard, syncHagerty } from "./hagertyBoard.ts";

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
  const from = (table: string) => {
    let patch: Row | null = null, picked: Row[] = table === "vehicles" ? opts.vehicles ?? [] : opts.last ?? [];
    const where: unknown[] = [];
    const q: any = { // deno-lint-ignore-line no-explicit-any
      select: () => q, is: (c: string, v: unknown) => (where.push([c, "is", v]), q), eq: (c: string, v: unknown) => (where.push([c, v]), q),
      in: (c: string, vs: unknown[]) => { if (table === "vehicles") picked = picked.filter((r) => vs.includes(r[c])); return q; },
      update: (p: Row) => (patch = p, q),
      single: () => Promise.resolve(opts.noSource ? { data: null, error: { message: "timeout" } } : { data: { id: "src", last_sync_error: opts.error ?? null }, error: null }),
      then: (ok: (v: unknown) => unknown) => { if (patch) claims.push({ patch, where }); return Promise.resolve({ data: patch ? (opts.claimMisses ? [] : [{ id: "v" }]) : picked, error: null }).then(ok); },
    };
    return q;
  };
  return { client: { from }, claims };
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

Deno.test("page 2 is asked for only while page 1 is full, each once and under our own name", async () => {
  const one = pages({ html: LAST, statusCode: 200 });
  const r1 = await at(NOW, () => syncHagerty(db().client, true, one.get, keeper().keep));
  assertEquals([one.asked.map((a) => a.url), r1.truncated, r1.auctions.length], [["https://www.hagerty.com/marketplace/search"], false, 2]);
  const two = pages({ html: PAGE, statusCode: 200 }, { html: LAST, statusCode: 200 });
  const r2 = await at(NOW, () => syncHagerty(db().client, true, two.get, keeper().keep));
  assertEquals(two.asked, [
    { url: "https://www.hagerty.com/marketplace/search", options: { publicOnly: true } },
    { url: "https://www.hagerty.com/marketplace/search?page=2", options: { publicOnly: true } },
  ]);
  assertEquals(r2.truncated, false);
});

Deno.test("two full pages, or a failed page 2, are an incomplete board: it ends nothing", async () => {
  const full = pages({ html: PAGE, statusCode: 200 }, { html: PAGE, statusCode: 200 });
  assertEquals((await at(NOW, () => syncHagerty(db().client, true, full.get, keeper().keep))).truncated, true);
  const cut = pages({ html: PAGE, statusCode: 200 }, { html: null, error: "HTTP 500", statusCode: 500 });
  const r = await at(NOW, () => syncHagerty(db().client, true, cut.get, keeper().keep));
  assertEquals([r.error, r.truncated, r.auctions.length, r.write_errors], [null, true, 3, ["Hagerty search page 2: HTTP 500"]]);
});

Deno.test("one refusal stops every request for 24 hours, and the stored error is the stop", async () => {
  for (const no of [{ html: null, error: "HTTP 403", statusCode: 403 }, { html: null, error: "HTTP 429", statusCode: 429 }, { html: null, error: "Blocked by site", statusCode: 200 }]) {
    const first = pages(no);
    const r = await at(NOW, () => syncHagerty(db().client, true, first.get, keeper().keep));
    assert(r.error!.startsWith("Hagerty refused 2026-12-31T00:43:00.000Z"), r.error!);
    assertEquals([first.asked.length, r.auctions.length], [1, 0]);
    const later = pages({ html: PAGE, statusCode: 200 });
    const stopped = await at(NOW + 86_399_000, () => syncHagerty(db({ error: r.error }).client, true, later.get, keeper().keep));
    assertEquals([later.asked.length, stopped.error], [0, r.error]); // the same text goes back, so the stop does not move
    const next = pages({ html: LAST, statusCode: 200 });
    assertEquals([(await at(NOW + 86_400_000 - 36_000_000, () => syncHagerty(db({ error: "HTTP 500" }).client, true, next.get, keeper().keep))).error, next.asked.length], [null, 1]);
    assertEquals(hagertyStopped(r.error, NOW + 86_400_000), false);
  }
  const second = pages({ html: PAGE, statusCode: 200 }, { html: null, error: "HTTP 403", statusCode: 403 });
  assert((await at(NOW, () => syncHagerty(db().client, true, second.get, keeper().keep))).error!.startsWith("Hagerty refused "));
});

Deno.test("no request when the stop cannot be read", async () => {
  const p = pages({ html: PAGE, statusCode: 200 });
  const r = await at(NOW, () => syncHagerty(db({ noSource: true }).client, true, p.get, keeper().keep));
  assertEquals([p.asked.length, r.error], [0, "Hagerty sync failed: source row: timeout"]);
});

Deno.test("a car held by key is claimed, a car held by URL keeps its own, an unknown lot goes on the schedule only", async () => {
  const d = db({ vehicles: [
    { id: "v1", listing_url: null, platform_source: null, source_listing_key: `hagerty:${JEEP}` },
    { id: "v2", listing_url: `https://www.hagerty.com/marketplace/auction/2008-Chevrolet-Corvette/${VETTE}`, platform_source: "hagerty-marketplace", source_listing_key: null },
  ] });
  const p = pages({ html: PAGE, statusCode: 200 }, { html: LAST, statusCode: 200 });
  const r = await at(NOW, () => syncHagerty(d.client, true, p.get, keeper().keep));
  assertEquals(r.auctions.map((a) => [a.external_id, a.schedule_only]), [[JEEP, false], [VETTE, false], [OLDS, true]]);
  assertEquals(d.claims, [{ patch: { listing_url: JEEP_URL, platform_source: "hagerty-marketplace" }, where: [["id", "v1"], ["listing_url", "is", null], ["platform_source", "is", null]] }]);
});

Deno.test("a claim that matched no row keeps the lot off the vehicles upsert", async () => {
  const d = db({ claimMisses: true, vehicles: [{ id: "v1", listing_url: null, platform_source: null, source_listing_key: `hagerty:${JEEP}` }] });
  const r = await at(NOW, () => syncHagerty(d.client, true, pages({ html: LAST, statusCode: 200 }).get, keeper().keep));
  assertEquals(r.auctions.map((a) => a.schedule_only), [true, true]);
});

Deno.test("only lots that changed are kept, as documents and not as a page", async () => {
  const same = (id: string, cents: number, n: number, end: string) => ({ external_auction_id: id, current_bid_cents: cents, bid_count: n, auction_end_time: end });
  const lots = parseHagertyBoard(PAGE, NOW)!.lots;
  const last = lots.map((l) => same(l.id, l.current_bid! * 100, l.bid_count!, l.ends.replace(".000Z", "+00:00")));
  assertEquals(hagertyChanged(lots, last), []);
  last[1].bid_count--;
  const k = keeper(), quiet = keeper();
  await at(NOW, () => syncHagerty(db({ last }).client, true, pages({ html: PAGE, statusCode: 200 }, { html: PAGE, statusCode: 200 }).get, k.keep));
  assertEquals(k.kept.length, 1);
  assertEquals(JSON.parse(k.kept[0].html as string).map((n: Row) => n.id), [VETTE]);
  last[1].bid_count++;
  await at(NOW, () => syncHagerty(db({ last }).client, true, pages({ html: PAGE, statusCode: 200 }, { html: PAGE, statusCode: 200 }).get, quiet.keep));
  assertEquals(quiet.kept.length, 0);
});
