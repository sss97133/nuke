/**
 * The two shop readers (feed.ts for Shopify, store.ts for WooCommerce) against made-up shops: no network, no clock. Each shop answers by path
 * and counts what it was asked.
 *   deno test --node-modules-dir=none supabase/functions/concierge-partner/feed.test.ts
 */
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { availability, type Key, keyOf, kindOf, pieceOf, plain, type Product, readShop, retryAfter, timeOf } from "./feed.ts";
import { robots } from "./robots.ts";
import { readStore, storePiece, type StoreProduct } from "./store.ts";

type Answer = { status?: number; body?: unknown; headers?: Record<string, string>; takes?: number };
const LOCKED: Answer = {
  status: 429, body: "local_rate_limited",
  headers: { "retry-after": "60", "accept-signature": 'sig1=("@authority" "signature-agent";key="sig1");created;expires;tag="web-bot-auth"' },
};

/** A shop that answers from a list: the last answer for a path repeats. */
function shop(paths: Record<string, Answer | Answer[]>) {
  let clock = Date.parse("2026-12-30T06:00:00Z");
  const asked: { path: string; init: RequestInit; at: number }[] = [];
  const slept: number[] = [];
  return {
    asked, slept,
    paths: () => asked.map((a) => a.path),
    io: {
      now: () => clock,
      sleep: (ms: number) => { slept.push(ms); clock += ms; return Promise.resolve(); },
      get: (url: string, init: RequestInit) => {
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
  assertMatch(reading.stopped!, /answered 429: it asked for a crawler signature/);
  assert(s.asked.every((a) => !new Headers(a.init.headers).has("user-agent"))); // under the runtime's own name
});

Deno.test("a shop's signature goes with every request, to that address alone, and a refused one is said to be refused", async () => {
  const key = keyOf(JSON.stringify({ signature_input: 'sig1=("@authority");expires=1', signature: "sig1=:abc:" }));
  const s = shop({ "/meta.json": meta(1), [page(1)]: { body: { products: many(1, 1) } }, "/products/piece-1.json?country=IT": own(1) });
  assertEquals((await read(s, key)).reading.ended, true);
  for (const { init } of s.asked) {
    assertEquals(init.headers, { "Signature-Input": 'sig1=("@authority");expires=1', "Signature": "sig1=:abc:", "Signature-Agent": '"https://shopify.com"' });
    assertEquals(init.redirect, "manual");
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
  assertEquals([pieces.length, reading.published, reading.pages, reading.ended], [498, 500, 3, true]); // the database will not call it whole
});

Deno.test("an answer that is no feed is the shop's, and is written down", async () => {
  const about = { "/meta.json": meta(1) };
  assertMatch((await read(shop({ ...about, [page(1)]: { body: "<html>Enter the store password</html>" } }))).reading.stopped!, /answered a page, not the feed/);
  assertMatch((await read(shop({ ...about, [page(1)]: { body: { error: "x" } } }))).reading.stopped!, /answered without products/);
  assertMatch((await read(shop({ ...about, [page(1)]: { status: 402, body: "" } }))).reading.stopped!, /answered 402$/);
  assertMatch((await read(shop({ "/meta.json": { body: { country: "IT" } } }))).reading.stopped!, /does not say its currency/);
  const s = shop(about);
  s.io.get = () => Promise.reject(new TypeError("dns error"));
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
  assert(s.asked.every((a) => new Headers(a.init.headers).get("x-shopify-access-token") === "shpat_x" && a.init.redirect === "manual"));
});

Deno.test("fields: what is unset is null, a pre-order says so, a kind is a whole word, a text is never cut inside an emoji", () => {
  const p = pieceOf(product(1, "", { product_type: " ", vendor: "", body_html: "", images: [], handle: "" }), "shop.example", "t");
  assertEquals([p.price, p.description, p.media, p.structured_data.product_type, p.structured_data.vendor, p.provenance.url], [null, null, {}, null, null, "https://shop.example"]);
  assertEquals([false, true].map((open) => pieceOf(product(1, "0.00"), "shop.example", "t", open).price), [null, null]); // 0 is no price
  const struck = (compare_at_price: string) => pieceOf(product(1, "90", { variants: [{ id: 1, price: "90", compare_at_price }] }), "s", "t").structured_data.compare_at_price;
  assertEquals([struck("0.00"), struck("125.00")], [null, 125]);
  assertEquals(availability([{ id: 1, price: "1", available: true }], ["Pre-Order_November", "Silk"]).preorder_tags, ["Pre-Order_November"]);
  assertEquals(availability([], []).in_stock, null);
  assertEquals(["ESPADRILLES", "Party Dresses", "Decor - Art", "Massage", "Beach class", undefined].map(kindOf), ["retail_item", "retail_item", "artwork", "treatment", "experience", "retail_item"]);
  assertEquals(plain("<style>.a{color:red}</style><p>Linen&amp;silk</p>\n<b>dress</b>\u0000"), "Linen&amp;silk dress");
  assertEquals(plain("a".repeat(599) + "\u{1F41A}"), "a".repeat(599));
  assertEquals([retryAfter("7", 0), retryAfter("Wed, 30 Dec 2026 06:01:00 GMT", Date.parse("2026-12-30T06:00:00Z")), retryAfter(null, 0), retryAfter("soon", 0)], [7, 60, null, null]);
});

// ---- An open Shopify shop: it did not sign up, and publishes its feed for anyone ----

const openly = (s: ReturnType<typeof shop>) => readShop("shop.example", null, s.io, true);
const witness = (id: number) => `/products/piece-${id}.json?country=IT`;

Deno.test("an open shop: its robots.txt first, then its feed, at the pace it names", async () => {
  const s = shop({
    "/robots.txt": { body: "User-agent: *\nAllow: /\nDisallow: /cart\nCrawl-delay: 3" }, "/meta.json": meta(2),
    [page(1)]: { body: { products: many(1, 2) } }, [witness(1)]: own(1),
  });
  const { pieces, reading } = await openly(s);
  assertEquals([s.paths(), s.slept], [["/robots.txt", "/meta.json", page(1), witness(1)], [3000, 3000, 3000]]);
  assertEquals([pieces.length, reading.method, reading.ended, reading.currency, reading.refused], [2, "shopify_products_json", true, "EUR", undefined]);
  assert(s.asked.every((a) => Object.keys(a.init.headers!).length === 0)); // nothing signed, and under the runtime's own name
  const partner = shop({ "/meta.json": meta(1), [page(1)]: { body: { products: many(1, 1) } }, [witness(1)]: own(1) });
  assertEquals([(await read(partner)).reading.method, partner.paths()[0]], ["shopify_public_feed", "/meta.json"]); // a partner has asked us in
});

Deno.test("an open shop's no is the end of it: a closed feed, a refusal, or a request to sign", async () => {
  const closed = shop({ "/robots.txt": { body: "User-agent: *\nDisallow: /products.json" }, "/meta.json": meta(1), [page(1)]: { body: { products: many(1, 1) } } });
  const none = await openly(closed);
  assertEquals([closed.paths(), none.pieces.length, none.reading.refused], [["/robots.txt", "/meta.json"], 0,
    { status: 200, path: "/robots.txt", at: "2026-12-30T06:00:02.400Z", retry_after_s: null, wants: "left_alone" }]);
  assertMatch(none.reading.stopped!, /^its robots\.txt closes \/products\.json/);
  for (const [at, answer] of [["/meta.json", LOCKED], ["/robots.txt", LOCKED], ["/meta.json", { status: 403, body: "" }]] as [string, Answer][]) {
    const s = shop({ "/meta.json": meta(1), [at]: answer });
    const { reading } = await openly(s);
    assertEquals([s.paths().at(-1), s.slept.length, reading.refused?.status, reading.refused?.wants], [at, s.asked.length - 1, answer.status, "left_alone"]);
    if (answer === LOCKED) assertMatch(reading.stopped!, /answered 429: it asked for a crawler signature/);
  }
  const later = await openly(shop({ "/meta.json": { status: 429, body: "", headers: { "retry-after": "3600" } } }));
  assertEquals([later.reading.refused?.wants, later.reading.refused?.retry_after_s], [undefined, 3600]); // not now is not never
});

Deno.test("an open shop that counts pieces its feed leaves out: the end is asked for twice, and nine in ten read is all of it", async () => {
  const feed = (count: number, ...pages: Answer[]) => shop({
    "/meta.json": meta(count), [page(1)]: { body: { products: many(1, 250) } }, [witness(1)]: own(1), [page(2)]: { body: { products: many(251, 20) } }, [page(3)]: pages,
  });
  const end: Answer = { body: { products: [] } };
  let s = feed(300, end), got = await openly(s);
  assertEquals([got.pieces.length, got.reading.published, got.reading.unlisted, got.reading.ended, got.reading.pages], [270, 270, 30, true, 3]);
  assertEquals(s.paths().filter((p) => p === page(3)).length, 2);
  got = await openly(feed(301, end));
  assertEquals([got.reading.published, got.reading.unlisted], [301, undefined]); // the database will not call it whole
  s = feed(300, end, { body: { products: many(271, 30) } }), got = await openly(s);
  assertEquals([got.pieces.length, got.reading.published, got.reading.unlisted, s.paths().at(-1)], [300, 300, undefined, page(3)]); // the first end was none
});

Deno.test("an open shop's fields: a range when its options differ, a brand when it sells its own, and never 'available'", async () => {
  const sizes = (...prices: string[]) => product(1, "", { variants: prices.map((price, i) => ({ id: i, price, title: `Size ${i}` })) });
  const range = (p: Product, open = true) => { const { price, structured_data: d } = pieceOf(p, "s", "t", open); return [price, d.price_min, d.price_max]; };
  assertEquals([range(sizes("80", "60", "90")), range(sizes("80", "80")), range(sizes("80", "0.00")), range(sizes("80", "60"), false)],
    [[80, 60, 90], [80, undefined, undefined], [80, undefined, undefined], [80, undefined, undefined]]);
  const brands = async (...vendors: string[]) => {
    const products = vendors.map((vendor, i) => product(i + 1, "270.00", { vendor }));
    return (await openly(shop({ "/meta.json": meta(products.length), [page(1)]: { body: { products } }, [witness(1)]: own(1) }))).pieces.map((p) => p.structured_data.brand);
  };
  assertEquals([await brands("House", "House"), await brands("House", "Other"), await brands("", "")], [["House", "House"], [undefined, undefined], [undefined, undefined]]);
  assert(!("available" in pieceOf(product(1), "s", "t", true).structured_data)); // that key would put the piece in the advertising catalogue
});

Deno.test("what an open shop hires out is priced by the first option that names its time, and its own page vouches for that one", async () => {
  const boat = (id: number, ...options: [string, string][]) => product(id, "", {
    tags: ["boat", "halfday", "fullday"], variants: options.map(([title, price], i) => ({ id: id * 10 + i, title, price })),
  });
  const products = [boat(1, ["Transfer by day", "880.00"], ["Half Day / St Barth", "1520.00"], ["Full Day / St Barth", "2400.00"]), boat(2, ["Transfer", "770.00"])];
  const vouches = { body: { product: { variants: [{ id: 10, price: "880.00", price_currency: "EUR" }, { id: 11, price: "1520.00", price_currency: "EUR" }] } } };
  const { pieces, reading } = await openly(shop({ "/meta.json": meta(2), [page(1)]: { body: { products } }, [witness(1)]: vouches }));
  assertEquals(pieces.map((p) => [p.price, p.price_unit, p.structured_data.option, p.structured_data.price_min]), [
    [1520, "half day", "Half Day / St Barth", undefined], [null, undefined, undefined, undefined], // the second names no time: no price rather than a wrong one
  ]);
  assertEquals([reading.witness?.price, reading.ended], [1520, true]);
  assertEquals(pieceOf(products[0], "s", "t").price, 880); // a partner's price is its first option's
  assertEquals(["Full Day Cruise", "HALF-DAY", "Demi-journée", "1h30", "1 H", "2 hours", "1 hour 30", "30 min / 2 pers", "45 minutes"].map(timeOf),
    ["day", "half day", "half day", "1 h 30", "hour", "2 hours", "1 h 30", "30 minutes", "45 minutes"]);
  assertEquals(["Day", "Night / Blue", "90H", "30 ml", "10 mini", "Sunday", "Default Title", "", undefined].map(timeOf), Array(9).fill(null));
});

// ---- An open WooCommerce store ----

const item = (id: number, price = "27000", more: Partial<StoreProduct> = {}): StoreProduct => ({
  id, name: `Piece ${id}`, permalink: `https://shop.example/product/${id}/`, sku: "", on_sale: false, is_in_stock: true, is_on_backorder: false,
  short_description: "", description: `<p>About ${id}</p>`, price_html: "<bdi>270,00&nbsp;<span>&euro;</span></bdi>",
  prices: { price, regular_price: price, price_range: null, currency_code: "EUR", currency_minor_unit: 2 },
  images: [{ src: `https://shop.example/${id}.jpg` }], categories: [{ name: "Shoes", link: "https://shop.example/cat/shoes/" }], variations: [], ...more,
});
const items = (from: number, n: number, more: Partial<StoreProduct> = {}) => Array.from({ length: n }, (_, i) => item(from + i, "27000", more));
const V1 = "/wp-json/wc/store/v1/products", OLD = "/wp-json/wc/store/products";
const leaf = (n: number, root = V1) => `${root}?catalog_visibility=catalog&per_page=100&page=${n}`;
const says = (total: number, body: StoreProduct[]) => ({ body, headers: { "x-wp-total": `${total}`, "x-wp-totalpages": `${Math.ceil(total / 100)}` } });
const open = (s: ReturnType<typeof shop>) => readStore("shop.example", s.io);

Deno.test("an open store: its robots.txt first, then what its catalogue shows, page by page to its own count", async () => {
  const s = shop({ [leaf(1)]: says(102, items(1, 100)), [leaf(2)]: says(102, items(101, 2)) });
  const { pieces, reading } = await open(s);
  assertEquals(s.paths(), ["/robots.txt", leaf(1), leaf(2)]);
  assertEquals(s.slept, [1000, 1000]);
  assertEquals([pieces.length, reading.published, reading.pages, reading.ended, reading.stopped, reading.refused], [102, 102, 2, true, undefined, undefined]);
  assertEquals([reading.method, reading.currency], ["woocommerce_store_api", "EUR"]);
  assertEquals(reading.witness, { external_id: "1", price: 270, price_currency: "EUR", url: `https://shop.example${V1}` });
  assertEquals(pieces[0], {
    name: "Piece 1", description: "About 1", kind: "retail_item", price: 270, price_unit: "each",
    media: [{ url: "https://shop.example/1.jpg", type: "image", source: "shop.example" }],
    structured_data: {
      product_type: "Shoes", brand: null, categories: ["Shoes"], sku: null, compare_at_price: null, variant_count: 0,
      availability: { in_stock: true, backorder: false },
    },
    observed_at: "2026-12-30T06:00:02.400Z", provenance: { external_id: "1", url: "https://shop.example/product/1/" },
  });
});

Deno.test("a store that is not read to its own count says so, and hands on what it read", async () => {
  const gone = shop({ [leaf(1)]: says(150, items(1, 100)), [leaf(2)]: { status: 500, body: "" } });
  const { pieces, reading } = await open(gone);
  assertEquals([pieces.length, reading.published, reading.ended, reading.refused?.wants], [100, 150, false, undefined]);
  assertMatch(reading.stopped!, /page=2 answered 500/);
  const short = await open(shop({ [leaf(1)]: says(150, items(1, 100)), [leaf(2)]: says(150, items(100, 49)) })); // one piece twice, one missed
  assertEquals([short.pieces.length, short.reading.published, short.reading.ended], [148, 150, true]);
});

Deno.test("what a store closes is not asked for, and its no is the end of it", async () => {
  const closed = shop({ "/robots.txt": { body: "User-agent: *\nDisallow: /wp-json/" }, [leaf(1)]: says(1, items(1, 1)) });
  const { pieces, reading } = await open(closed);
  assertEquals([closed.paths(), pieces.length, reading.refused?.wants, reading.refused?.path], [["/robots.txt"], 0, "left_alone", "/robots.txt"]);
  assertMatch(reading.stopped!, /^its robots\.txt closes/);
  for (const status of [401, 403, 451]) {
    const s = shop({ [leaf(1)]: { status, body: "" } });
    const no = await open(s);
    assertEquals([s.paths(), no.reading.refused?.status, no.reading.refused?.wants], [["/robots.txt", leaf(1)], status, "left_alone"]);
  }
  const later = await open(shop({ [leaf(1)]: { status: 429, body: "", headers: { "retry-after": "3600" } } }));
  assertEquals([later.reading.refused?.wants, later.reading.refused?.retry_after_s], [undefined, 3600]); // not now is not never
  const broken = await open(shop({ "/robots.txt": { status: 500, body: "" }, [leaf(1)]: says(1, items(1, 1)) }));
  assertEquals([broken.pieces.length, broken.reading.refused?.wants], [0, undefined]); // a robots.txt nobody can read allows nothing
});

Deno.test("a store's crawl-delay is kept, and too many requests are waited out for the time it asks", async () => {
  const slow = shop({ "/robots.txt": { body: "User-agent: *\nCrawl-delay: 10\nDisallow: /cart" }, [leaf(1)]: says(101, items(1, 100)), [leaf(2)]: says(101, items(101, 1)) });
  assertEquals([(await open(slow)).pieces.length, slow.slept], [101, [10_000, 10_000]]);
  const busy = shop({ [leaf(1)]: [{ status: 429, body: "", headers: { "retry-after": "5" } }, says(1, items(1, 1))] });
  assertEquals([(await open(busy)).pieces.length, busy.slept.includes(5000)], [1, true]);
});

Deno.test("robots.txt: our own name before everyone's, the longest rule first, a tie allows", () => {
  const can = (file: string, path = `${V1}?per_page=100`) => robots(file).allows(path);
  assertEquals([can(""), can("User-agent: *\nDisallow:"), can("User-agent: *\nDisallow: /")], [true, true, false]);
  assert(can("User-agent: *\nDisallow: /wp-json/ # the API\nAllow: /wp-json/wc/store/"));
  assert(can("User-agent: *\nDisallow: /wp-json/wc\nAllow: /wp-json/wc"));
  assert(can("User-agent: *\nDisallow: /\n\nUser-agent: Deno\nDisallow: /cart"));
  assert(!can("User-agent: GPTBot\nUser-agent: *\nCrawl-delay: 2\nDisallow: /wp-json"));
  assert(can("User-agent: GPTBot\nDisallow: /\nUser-agent: *\nDisallow: /cart"));
  assert(!can("User-agent: *\nDisallow: /*?*per_page="));
  assert(can("User-agent: *\nDisallow: /*?*orderby=\nDisallow: /wp-json$"));
});

Deno.test("a store that lists every piece once per language is read in English, and counted that way", async () => {
  const [fr, en] = ["product", "en/product"].map((w) => (id: number) => item(id, "27000", { permalink: `https://shop.example/${w}/${id}/` }));
  const { pieces, reading } = await open(shop({ [leaf(1)]: says(6, [fr(1), fr(2), fr(3), en(11), en(12), en(13)]) }));
  assertEquals(pieces.map((p) => p.provenance.external_id), ["11", "12", "13"]);
  assertEquals([reading.published, reading.other_language, reading.witness?.external_id], [3, 3, "11"]);
  const few = await open(shop({ [leaf(1)]: says(5, [fr(1), fr(2), fr(3), fr(4), en(11)]) })); // one piece translated is no translated store
  assertEquals([few.pieces.length, few.reading.published, few.reading.other_language], [5, 5, undefined]);
});

Deno.test("prices in two currencies prove neither", async () => {
  const usd = item(2, "9900", { prices: { price: "9900", currency_code: "USD", currency_minor_unit: 2 } });
  const { pieces, reading } = await open(shop({ [leaf(1)]: says(2, [item(1), usd]) }));
  assertEquals([pieces.length, reading.witness], [0, undefined]);
  assertMatch(reading.stopped!, /in EUR and in USD/);
});

Deno.test("an old store: the address without a version, whole euros, and 0 where it gives no price", async () => {
  const whole = (id: number, price: string) => item(id, price, { prices: { price, currency_code: "EUR" } });
  const s = shop({ [leaf(1, OLD)]: says(2, [whole(1, "0"), whole(2, "120")]) });
  const { pieces, reading } = await open(s);
  assertEquals(s.paths(), ["/robots.txt", leaf(1), leaf(1, OLD)]);
  assertEquals([pieces.map((p) => p.price), reading.witness?.external_id, reading.ended], [[null, 120], "2", true]);
  const none = await open(shop({}));
  assertMatch(none.reading.stopped!, /products\?.* answered 404/);
  assertMatch((await open(shop({ [leaf(1)]: { body: "<html>Soon</html>" } }))).reading.stopped!, /answered a page, not the feed/);
});

Deno.test("a store's fields: a name as people read it, the broad section, what a price is for, four different photographs", () => {
  const as = (more: Partial<StoreProduct>) => storePiece(item(1, "27000", more), "shop.example", "t");
  assertEquals(as({ name: "House &#8211; L&#8217;&Eacute;t&#xE9; &amp; co" }).name, "House – L’&Eacute;té & co");
  assertEquals(as({ name: "Pearl &#55357; &#0;ring" }).name, "Pearl ring"); // half an emoji, and a letter PostgreSQL has not
  const cat = (name: string, path: string) => ({ name, link: `https://shop.example/${path}/` });
  assertEquals(as({ categories: [cat("Mid Heels", "cat/shoes/mid-heels"), cat("Shoes &amp; Bags", "cat/shoes")] }).structured_data.product_type, "Shoes & Bags");
  assertEquals(as({ categories: [cat("Non classé", "cat/non-classe")] }).structured_data.product_type, null);
  assertEquals(as({ categories: [cat("Paintings", "cat/paintings")] }).kind, "artwork");
  for (const [shown, unit] of [["45,00&nbsp;&euro; <small>/ day</small>", "day"], ["45 € par personne", "person"], ["45 € / séance", "séance"], ["45 € / pièce", "each"],
    ["45 € HT / 50 € TTC", "each"], ["From 45 € – 90 €", "each"]]) assertEquals(as({ price_html: shown }).price_unit, unit, shown);
  const range = { price: "4500", regular_price: "6000", price_range: { min_amount: "4500", max_amount: "9000" }, currency_code: "EUR", currency_minor_unit: 2 };
  const priced = (more: Partial<StoreProduct> = {}) => { const { compare_at_price, price_min, price_max } = as({ prices: range, ...more }).structured_data; return [compare_at_price, price_min, price_max]; };
  assertEquals([priced(), priced({ on_sale: true }), priced({ on_sale: true, price_html: "45 € / day" })], [[null, 45, 90], [60, 45, 90], [undefined, undefined, undefined]]);
  assertEquals(as({ images: ["a", "a", "b", "", "c", "d", "e"].map((src) => ({ src })) }).media, ["a", "b", "c", "d"].map((url) => ({ url, type: "image" as const, source: "shop.example" })));
  // The copy nearest 800 px goes with the photograph, not in its place. None when the store keeps no such copy, or only the photograph itself.
  const at = (n: string) => `https://shop.example/${n}.jpg`;
  const copyIn = (...sizes: [string, number][]) => {
    const [m] = as({ images: [{ src: at("a"), srcset: sizes.map(([n, w]) => `${at(n)} ${w}w`).join(", ") }] }).media as { url: string; copy?: string }[];
    return [m.url, m.copy];
  };
  assertEquals(copyIn(["a", 2000], ["a-300", 300], ["a-1024", 1024], ["a-768", 768], ["a-900", 900]), [at("a"), at("a-768")]);
  assertEquals(copyIn(["a", 2000], ["a-300", 300], ["a-1024", 1024]), [at("a"), undefined]);
  assertEquals(copyIn(["a", 810], ["a-300", 300]), [at("a"), undefined]);
  assertEquals(as({ is_in_stock: false }).structured_data.availability, { in_stock: false, backorder: false });
});
