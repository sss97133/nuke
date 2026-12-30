/**
 * The shop reader against made-up shops: no network, no clock. Each shop answers by path and counts what it was asked.
 *   deno test --node-modules-dir=none supabase/functions/concierge-partner/feed.test.ts
 */
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { availability, type Key, keyOf, kindOf, pieceOf, plain, type Product, readShop, retryAfter } from "./feed.ts";

type Answer = { status?: number; body?: unknown; headers?: Record<string, string>; takes?: number };
const LOCKED: Answer = {
  status: 429, body: "local_rate_limited",
  headers: { "retry-after": "60", "accept-signature": 'sig1=("@authority" "signature-agent";key="sig1");created;expires;tag="web-bot-auth"' },
};

/** A shop that answers from a list: the last answer for a path repeats. */
function shop(paths: Record<string, Answer | Answer[]>) {
  let clock = Date.parse("2026-12-30T06:00:00Z");
  const asked: { path: string; init?: RequestInit; at: number }[] = [];
  const slept: number[] = [];
  return {
    asked, slept,
    paths: () => asked.map((a) => a.path),
    io: {
      now: () => clock,
      sleep: (ms: number) => { slept.push(ms); clock += ms; return Promise.resolve(); },
      fetch: (url: string, init?: RequestInit) => {
        const path = url.replace("https://shop.example", "");
        const nth = asked.filter((a) => a.path === path).length;
        asked.push({ path, init, at: clock });
        const said = paths[path] ?? { status: 404, body: "" };
        const { status = 200, body = {}, headers = {}, takes = 700 } = Array.isArray(said) ? said[Math.min(nth, said.length - 1)] : said;
        clock += takes;
        return Promise.resolve(new Response(typeof body === "string" ? body : JSON.stringify(body), { status, headers }));
      },
    },
  };
}
const product = (id: number, price = "270.00", more: Partial<Product> = {}): Product => ({
  id, title: `Piece ${id}`, handle: `piece-${id}`, product_type: "Dress", vendor: "House", tags: [],
  variants: [{ id: id * 10, price, available: true }], images: [{ src: `https://cdn.example/${id}.jpg` }], ...more,
});
const many = (from: number, n: number) => Array.from({ length: n }, (_, i) => product(from + i));
const page = (n: number, country = "IT") => `/products.json?limit=250&country=${country}&page=${n}`;
const own = (id: number, price = "270.00", currency = "EUR") => ({ body: { product: { variants: [{ id: id * 10, price, price_currency: currency }] } } });
const meta = (published: number) => ({ body: { currency: "EUR", country: "IT", published_products_count: published } });
const read = (s: ReturnType<typeof shop>, key: Key = null) => readShop("shop.example", key, s.io);

Deno.test("a whole shop: asked in its own country, vouched for by one piece's own page, read to its own count", async () => {
  const s = shop({
    "/meta.json": meta(251), [page(1)]: { body: { products: many(1, 250) }, headers: { "set-cookie": "cart_currency=EUR; path=/" } },
    "/products/piece-1.json?country=IT": own(1), [page(2)]: { body: { products: many(251, 1) } },
  });
  const { pieces, reading } = await read(s);
  assertEquals(s.paths(), ["/meta.json", page(1), "/products/piece-1.json?country=IT", page(2)]);
  assertEquals([pieces.length, reading.published, reading.pages, reading.ended, reading.stopped], [251, 251, 2, true, undefined]);
  assertEquals(reading.witness, { external_id: "1", price: 270, price_currency: "EUR", url: "https://shop.example/products/piece-1.json?country=IT" });
  assertEquals(s.slept, [1000, 1000, 1000]); // never two requests on each other's heels
  assertEquals(pieces[0], {
    name: "Piece 1", description: null, kind: "retail_item", price: 270, media: { images: ["https://cdn.example/1.jpg"] },
    structured_data: {
      product_type: "Dress", vendor: "House", tags: [], sku: null, compare_at_price: null, variants: 1, published_at: null,
      availability: { in_stock: true, variants_available: 1, variants_total: 1, preorder: false, preorder_tags: [] },
    },
    observed_at: "2026-12-30T06:00:02.400Z", provenance: { external_id: "1", url: "https://shop.example/products/piece-1" },
  });
});

Deno.test("a page in another currency stops the run, and what was read before it is not called whole", async () => {
  const s = shop({
    "/meta.json": meta(500), [page(1)]: { body: { products: many(1, 250) } }, "/products/piece-1.json?country=IT": own(1),
    [page(2)]: { body: { products: many(251, 250) }, headers: { "set-cookie": "cart_currency=USD; path=/" } },
  });
  const { pieces, reading } = await read(s);
  assertEquals([pieces.length, reading.ended], [250, false]);
  assertMatch(reading.stopped!, /page=2 answered in USD, and the shop sells in EUR/);
});

Deno.test("a shop whose own pages say another price or currency is read no further, and carries no false witness", async () => {
  for (const [price, currency] of [["280.00", "USD"], ["280.00", "EUR"], ["270.00", "USD"]]) {
    const s = shop({
      "/meta.json": meta(500), [page(1)]: { body: { products: many(1, 250) } },
      ...Object.fromEntries([1, 2, 3, 4].map((id) => [`/products/piece-${id}.json?country=IT`, own(id, price, currency)])),
    });
    const { reading } = await read(s);
    assertEquals(s.paths().slice(2), [1, 2, 3].map((id) => `/products/piece-${id}.json?country=IT`)); // three pieces, then no more pages
    assertEquals([reading.ended, reading.witness?.price, reading.witness?.price_currency], [false, Number(price), currency]);
  }
});

Deno.test("a piece whose page is gone does not vouch for anything; the next one does", async () => {
  const s = shop({ "/meta.json": meta(2), [page(1)]: { body: { products: many(1, 2) } }, "/products/piece-2.json?country=IT": own(2) });
  const { reading } = await read(s);
  assertEquals([reading.witness?.external_id, reading.ended, reading.refused], ["2", true, undefined]);
});

Deno.test("an unsigned reader that is refused stops at once, says what the shop wants, and does not come back in the same run", async () => {
  const s = shop({ "/meta.json": meta(45), [page(1)]: LOCKED });
  const { pieces, reading } = await read(s);
  assertEquals([s.paths(), s.slept, pieces.length], [["/meta.json", page(1)], [1000], 0]);
  assertEquals(reading.refused, { status: 429, path: page(1), at: "2026-12-30T06:00:02.400Z", retry_after_s: 60, wants: "signature" });
  assertMatch(reading.stopped!, /answered 429: the shop lets in only crawlers its owner has signed/);
  assert(s.asked.every((a) => !new Headers(a.init?.headers).has("user-agent"))); // under the runtime's own name
});

Deno.test("a shop's signature goes with every request, to that address alone, and a refused one is said to be refused", async () => {
  const key = keyOf(JSON.stringify({ signature_input: 'sig1=("@authority");expires=1', signature: "sig1=:abc:" }));
  const s = shop({ "/meta.json": meta(1), [page(1)]: { body: { products: many(1, 1) } }, "/products/piece-1.json?country=IT": own(1) });
  assertEquals((await read(s, key)).reading.ended, true);
  for (const { init } of s.asked) {
    assertEquals(init?.headers, { "Signature-Input": 'sig1=("@authority");expires=1', "Signature": "sig1=:abc:", "Signature-Agent": '"https://shopify.com"' });
    assertEquals(init?.redirect, "manual");
  }
  assertMatch((await read(shop({ "/meta.json": meta(1), [page(1)]: LOCKED }), key)).reading.stopped!, /does not take our crawler signature/);
});

Deno.test("a busy shop is given the time it asks for, twice at most, and never more than a minute", async () => {
  const busy = (after?: string): Answer => ({ status: 429, body: "", headers: after ? { "retry-after": after } : {} });
  const pages = { "/meta.json": meta(1), "/products/piece-1.json?country=IT": own(1) };
  const good = { body: { products: many(1, 1) } };

  let s = shop({ ...pages, [page(1)]: [busy("7"), busy(), good] });
  assertEquals([(await read(s)).reading.ended, s.slept], [true, [1000, 7000, 1000, 15000, 1000, 1000]]);

  s = shop({ ...pages, [page(1)]: busy("5") });
  let { reading } = await read(s);
  assertEquals([s.paths().filter((p) => p === page(1)).length, reading.waited_s, reading.refused?.retry_after_s, reading.refused?.wants], [3, 10, 5, undefined]);

  s = shop({ ...pages, [page(1)]: busy("600") });
  ({ reading } = await read(s));
  assertEquals([s.paths().length, reading.waited_s, reading.refused?.retry_after_s], [2, 0, 600]);
  assertMatch(reading.stopped!, /answered 429, ask again in 600 s/);
});

Deno.test("a slow shop is read as far as the time allows, and the rest is left for landing", async () => {
  const s = shop({
    "/meta.json": meta(7675), "/products/piece-1.json?country=IT": own(1),
    ...Object.fromEntries(Array.from({ length: 31 }, (_, i) => [page(i + 1), { body: { products: many(1 + i * 250, 250) }, takes: 9_000 }])),
  });
  const { pieces, reading } = await read(s);
  assertMatch(reading.stopped!, /^out of time before \/products\.json/);
  assert(pieces.length > 2000 && !reading.ended);
  assert(s.io.now() - Date.parse("2026-12-30T06:00:00Z") < 125_000);
});

Deno.test("a short page before the shop's own count is not the end, and a piece seen twice is one piece", async () => {
  const s = shop({
    "/meta.json": meta(500), "/products/piece-1.json?country=IT": own(1), [page(1)]: { body: { products: many(1, 249) } },
    [page(2)]: { body: { products: many(249, 250) } }, [page(3)]: { body: { products: [] } },
  });
  const { pieces, reading } = await read(s);
  assertEquals([pieces.length, reading.pages, reading.ended], [498, 3, true]); // 498 of 500: the database will not call it whole
});

Deno.test("an answer that is no feed is the shop's, and is written down", async () => {
  const about = { "/meta.json": meta(1) };
  assertMatch((await read(shop({ ...about, [page(1)]: { body: "<html>Enter the store password</html>" } }))).reading.stopped!, /answered a page, not the feed/);
  assertMatch((await read(shop({ ...about, [page(1)]: { body: { error: "x" } } }))).reading.stopped!, /answered without products/);
  assertMatch((await read(shop({ ...about, [page(1)]: { status: 402, body: "" } }))).reading.stopped!, /answered 402$/);
  assertMatch((await read(shop({ "/meta.json": { body: { country: "IT" } } }))).reading.stopped!, /does not say its currency/);
  const s = shop(about);
  s.io.fetch = () => Promise.reject(new TypeError("dns error"));
  assertMatch((await read(s)).reading.stopped!, /^\/meta\.json: no answer \(dns error\)$/);
});

Deno.test("with an Admin API token: the shop's own count, its stock, and every page its link names", async () => {
  const api = "/admin/api/2024-10", first = `${api}/products.json?limit=250&status=active&published_status=published`;
  const sold = product(2, "90.00", { variants: [{ id: 20, price: "90.00", inventory_management: "shopify", inventory_policy: "deny", inventory_quantity: 0 }] });
  const s = shop({
    [`${api}/shop.json`]: { body: { shop: { currency: "EUR", country_code: "FR" } } },
    [`${api}/products/count.json?status=active&published_status=published`]: { body: { count: 2 } },
    [first]: {
      body: { products: [product(1, "270.00", { tags: "PRE-ORDER, Silk", variants: [{ id: 10, price: "270.00" }] })] },
      headers: { link: `<https://shop.example${api}/products.json?page_info=b>; rel="next"` },
    },
    [`${api}/products.json?page_info=b`]: { body: { products: [sold] } },
  });
  const { pieces, reading } = await read(s, keyOf("shpat_x"));
  assertEquals([reading.method, reading.published, reading.ended, reading.witness?.price_currency], ["shopify_admin_api", 2, true, "EUR"]);
  assertEquals(pieces.map((p) => (p.structured_data.availability as { in_stock: boolean }).in_stock), [true, false]);
  assertEquals(pieces[0].structured_data.tags, ["PRE-ORDER", "Silk"]);
  assert(s.asked.every((a) => new Headers(a.init?.headers).get("x-shopify-access-token") === "shpat_x" && a.init?.redirect === "manual"));
});

Deno.test("fields: what is unset is null, a pre-order says so, a kind is a whole word, a text is never cut inside an emoji", () => {
  const p = pieceOf(product(1, "", { product_type: " ", vendor: "", body_html: "", images: [], handle: "" }), "shop.example", "t");
  assertEquals([p.price, p.description, p.media, p.structured_data.product_type, p.structured_data.vendor, p.provenance.url], [null, null, {}, null, null, "https://shop.example"]);
  const struck = (compare_at_price: string) => pieceOf(product(1, "90", { variants: [{ id: 1, price: "90", compare_at_price }] }), "s", "t").structured_data.compare_at_price;
  assertEquals([struck("0.00"), struck("125.00")], [null, 125]);
  assertEquals(availability([{ id: 1, price: "1", available: true }], ["Pre-Order_November", "Silk"]).preorder_tags, ["Pre-Order_November"]);
  assertEquals(availability([], []).in_stock, null);
  assertEquals(["ESPADRILLES", "Party Dresses", "Decor - Art", "Massage", "Beach class", undefined].map(kindOf), ["retail_item", "retail_item", "artwork", "treatment", "experience", "retail_item"]);
  assertEquals(plain("<style>.a{color:red}</style><p>Linen&amp;silk</p>\n<b>dress</b>\u0000"), "Linen&amp;silk dress");
  assertEquals(plain("a".repeat(599) + "\u{1F41A}"), "a".repeat(599));
  assertEquals([retryAfter("7", 0), retryAfter("Wed, 30 Dec 2026 06:01:00 GMT", Date.parse("2026-12-30T06:00:00Z")), retryAfter(null, 0), retryAfter("soon", 0)], [7, 60, null, null]);
});
