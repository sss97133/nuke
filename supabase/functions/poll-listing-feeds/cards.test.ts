import { assertEquals } from "jsr:@std/assert@1";
import { cardConfig, parseCraigslistCards, runCraigslistCards } from "./cards.ts";

const T1 = "3Rtw2rH3EMwnMpaZrLPQxq", T2 = "jN8wVrj962hg76D6UcPAWx", T3 = "nerApx5whUkBoLXf8RaQ6J", T4 = "6G1pSs61aZJ3YKna9HByTi";
const li = (token: string, title: string, price: string | null, hood: string | null, slug = "carson-car") => `
<li class="cl-static-search-result" title="${title}">
  <a href="https://www.craigslist.org/view/d/${slug}/${token}">
    <div class="title">${title}</div>
    <div class="details">${price ? `<div class="price">${price}</div>` : ""}${hood ? `<div class="location">\n ${hood}\n</div>` : ""}</div>
  </a>
</li>`;
const ldItem = (name: string, price: string, lat = 33.82, lng = -118.26, img = "https://images.craigslist.org/00303_ahRAdKB440H_0t20CI_600x450.jpg", priceCurrency: unknown = "USD") => ({
  "@type": "ListItem",
  item: { name, image: [img], offers: { price, priceCurrency, availableAtOrFrom: { geo: { latitude: lat, longitude: lng },
    address: { addressLocality: "Carson", addressRegion: "CA" } } } },
});
function page(lis: string[], items: unknown[]) {
  return `<html><script type="application/ld+json" id="ld_searchpage_results">${JSON.stringify({ "@type": "ItemList", itemListElement: items })}</script>
<ol class="cl-static-search-results">${lis.join("")}</ol></html>`;
}

Deno.test("parse: card fields, JSON-LD paired by unique title and agreeing price", () => {
  const html = page([
    li(T1, "1965 el camino", "$14,000", "carson"),
    li(T2, "1971 Chevrolet C10 &amp; trailer", "$9,500", null),
    li(T3, "1971 Chevrolet C10 &amp; trailer", "$9,500", null),  // duplicate title: never paired
    li(T4, "1980 Ford F100", "$5,000", "lomita"),                // JSON-LD price disagrees: not paired
    `<li class="cl-static-search-result" title="x"><a href="https://losangeles.craigslist.org/cto/d/x/123.html"><div class="title">x</div></a></li>`,
  ], [ldItem("1965 el camino", "14000.00"), ldItem("1971 Chevrolet C10 & trailer", "9500.00"),
    ldItem("1971 Chevrolet C10 & trailer", "9500.00"), ldItem("1980 Ford F100", "4000.00")]);
  const cards = parseCraigslistCards(html);
  assertEquals(cards.length, 4);
  assertEquals(cards[0], { token: T1, url: `https://www.craigslist.org/view/d/carson-car/${T1}`, title: "1965 el camino", price: 14000,
    currency: "USD", hood: "carson", locality: "Carson", region: "CA", latitude: 33.82, longitude: -118.26,
    image: "https://images.craigslist.org/00303_ahRAdKB440H_0t20CI_600x450.jpg" });
  assertEquals(cards[1].title, "1971 Chevrolet C10 & trailer");
  assertEquals([cards[1].image, cards[2].image, cards[3].image], [null, null, null]);
  // The currency comes with the pairing: an item that is not this card's says nothing about this card's price.
  assertEquals([cards[1].currency, cards[2].currency, cards[3].currency], [null, null, null]);
  const stated = (currency: unknown, price = "14000") => parseCraigslistCards(page([li(T1, "1965 el camino", price === "0" ? null : "$14,000", null)],
    [ldItem("1965 el camino", price, undefined, undefined, undefined, currency)]))[0].currency;
  assertEquals([stated("CAD"), stated("$"), stated(null), stated("USD", "0")], ["CAD", null, null, null]);
  assertEquals(cards[3].hood, "lomita");
});

Deno.test("config: defaults off, bounds enforced", () => {
  assertEquals(cardConfig({}).enabled, false);
  const c = cardConfig({ enabled: true, max_land: 9999, live_hours: 72, max_pages: 3 });
  assertEquals([c.enabled, c.max_land, c.live_hours, c.max_pages], [true, 30, 72, 3]);
});

const MAKES = [{ canonical_name: "chevrolet", display_name: "Chevrolet", short_name: "Chevy", aliases: ["chevy"] },
  { canonical_name: "ford", display_name: "Ford", short_name: null, aliases: [] }, { canonical_name: "honda", display_name: "Honda", short_name: null, aliases: [] }];

// ---- a fake PostgREST client: just enough of the builder for cards.ts ----
type Rows = Record<string, any[]>;
function fakeClient(rows: Rows, writes: any[]) {
  return {
    from(table: string) {
      const f: Array<(r: any) => boolean> = [];
      let lim = Infinity, single = false, upsert: any = null;
      const b: any = {
        select: () => b, order: () => b, like: () => b, or: () => b, gte: () => b,
        eq: (k: string, v: any) => { f.push((r) => k === "platform" || k === "success" ? true : r[k] === v); return b; },
        in: (k: string, v: any[]) => { f.push((r) => v.includes(r[k])); return b; },
        limit: (n: number) => { lim = n; return b; },
        maybeSingle: () => { single = true; return b; },
        upsert: (v: any) => { upsert = v; writes.push({ table, upsert: v }); return b; },
        then: (res: any, rej: any) => {
          if (upsert) return Promise.resolve({ data: null, error: null }).then(res, rej);
          const src = table === "canonical_makes" && !rows[table] ? MAKES : rows[table] ?? [];
          const data = src.filter((r) => f.every((p) => p(r))).slice(0, lim);
          return Promise.resolve({ data: single ? data[0] ?? null : data, error: null }).then(res, rej);
        },
      };
      return b;
    },
  };
}

Deno.test("run: lands unheld cards, skips detail-held and ledger-skipped, stamps stale card episodes", async () => {
  const P = "11111111-1111-1111-1111-111111111111";
  const html = page([li(T1, "1965 el camino", "$14,000", "carson"), li(T2, "1971 Chevrolet C10", "$9,500", null),
    li(T3, "1972 Ford Bronco", "$30,000", null), li(T4, "1999 Honda Civic", "$3,000", null)], [ldItem("1965 el camino", "14000")]);
  const fetched = new Date(Date.now() - 30 * 60_000).toISOString();
  const rows: Rows = {
    system_state: [],
    listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta?purveyor=owner", fetched_at: fetched, html }],
    vehicle_events: [
      { id: "e2", vehicle_id: "v2", source_listing_id: "8009691447", source_url: `https://www.craigslist.org/view/d/carson-car/${T2}`, current_price: 9500, checked: null, source_platform: "craigslist" },
      { id: "e3", vehicle_id: "v3", source_listing_id: `card:${T3}`, source_url: `https://www.craigslist.org/view/d/carson-car/${T3}`, current_price: 30000,
        checked: new Date(Date.now() - 20 * 3_600_000).toISOString(), source_platform: "craigslist" },
    ],
    import_queue: [{ listing_url: `https://www.craigslist.org/view/d/carson-car/${T4}`, status: "skipped" }],
  };
  const writes: any[] = [], ingested: any[] = [], stamped: any[] = [];
  const rep = await runCraigslistCards({
    supabase: fakeClient(rows, writes),
    gate: async () => ({ open: false, io_waiters: 4, lock_waiters: 0, slow_rest_queries: 0 }),
    ingest: async (input) => { ingested.push(input); return { status: "created", vehicle_id: "v1", card_landing: { event: "inserted", place: "written" } }; },
    writeEvent: (async (_sb: unknown, row: any) => { stamped.push(row); return { action: "updated", id: "e3" }; }) as any,
  }, { enabled: true, max_io_waiters: 5 });
  assertEquals([rep.status, rep.cards, rep.landed, rep.created, rep.held_detail, rep.held_card, rep.ledger_skipped, rep.stamped],
    ["ok", 4, 1, 1, 1, 1, 1, 1]);
  assertEquals(ingested[0].url, `https://www.craigslist.org/view/d/carson-car/${T1}`);
  assertEquals(ingested[0].text, "1965 el camino");
  assertEquals(ingested[0].price, 14000);
  assertEquals(ingested[0].image_urls, ["https://images.craigslist.org/00303_ahRAdKB440H_0t20CI_600x450.jpg"]);
  assertEquals(ingested[0].location, "Carson, CA");
  assertEquals(ingested[0].craigslist_card.token, T1);
  assertEquals(ingested[0].craigslist_card.snapshot_id, P);
  assertEquals(ingested[0].craigslist_card.sighting_live_hours, 72);
  assertEquals(stamped[0].source_listing_id, `card:${T3}`);
  assertEquals(stamped[0].metadata.last_checked_at, new Date(fetched).toISOString());
  const state = writes.find((w) => w.table === "system_state").upsert.value;
  assertEquals([state.cursor_id, state.landed_total, state.runs], [P, 1, 1]);
});

Deno.test("run: a price lands and is stamped with the currency its page states", async () => {
  const P = "55555555-5555-5555-5555-555555555555";
  const html = page([li(T1, "1965 Chevrolet El Camino", "$14,000", null), li(T2, "1971 Chevrolet C10", "$9,500", null),
    li(T3, "1972 Ford Bronco", "$28,000", null), li(T4, "1999 Honda Civic", "$3,000", null)],
    [ldItem("1965 Chevrolet El Camino", "14000"), ldItem("1971 Chevrolet C10", "9500", undefined, undefined, undefined, "CAD")]);
  const held = (id: string, token: string, current_price: number) => ({ id, vehicle_id: `v-${id}`, source_listing_id: `card:${token}`,
    source_url: `https://www.craigslist.org/view/d/carson-car/${token}`, current_price, checked: new Date(Date.now() - 20 * 3_600_000).toISOString(), source_platform: "craigslist" });
  const ingested: any[] = [], stamped: any[] = [];
  await runCraigslistCards({
    supabase: fakeClient({ system_state: [], import_queue: [],
      vehicle_events: [held("same", T2, 9500), held("new", T3, 30000), held("quiet", T4, 3000)],
      listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html }] }, []),
    gate: async () => ({ open: true }),
    ingest: async (input) => { ingested.push(input); return { status: "created", vehicle_id: "v1", card_landing: { event: "inserted", place: "none" } }; },
    writeEvent: (async (_sb: unknown, row: any) => { stamped.push(row); return { action: "updated", id: "e" }; }) as any,
  }, { enabled: true });
  assertEquals(ingested.map((i) => [i.price, i.craigslist_card.currency]), [[14000, "USD"]]);
  const by = (token: string) => stamped.find((s) => s.source_listing_id === `card:${token}`);
  assertEquals([by(T2).current_price, by(T2).currency_code, by(T2).currency_source], [9500, "CAD", `craigslist offers.priceCurrency, page ${P}`]);
  // a new amount the page states no currency for drops the old amount's; the same amount keeps what was stated for it
  assertEquals([by(T3).current_price, by(T3).currency_code, by(T3).currency_source], [28000, null, null]);
  assertEquals([by(T4).current_price, "currency_code" in by(T4)], [3000, false]);
});

Deno.test("run: a card that is still up moves the clock the live board follows, for a new price or once in half a sighting's life", async () => {
  const hoursAgo = (h: number) => new Date(Date.now() - h * 3_600_000).toISOString();
  const held = (id: string, token: string, current_price: number, updated_at: string | null) => ({ id, vehicle_id: `v-${id}`, source_listing_id: `card:${token}`,
    source_url: `https://www.craigslist.org/view/d/carson-car/${token}`, current_price, checked: hoursAgo(20), updated_at, source_platform: "craigslist" });
  const stamped: any[] = [], from = Date.now();
  await runCraigslistCards({
    supabase: fakeClient({ system_state: [], import_queue: [],
      // 20 h, 40 h and never; and 20 h with another price on the page than the card holds
      vehicle_events: [held("lately", T1, 14000, hoursAgo(20)), held("long-ago", T2, 9500, hoursAgo(40)), held("never", T3, 28000, null), held("repriced", T4, 3500, hoursAgo(20))],
      listing_page_snapshots: [{ id: "77777777-7777-7777-7777-777777777777", listing_url: "https://x.craigslist.org/search/cta", fetched_at: hoursAgo(0.1),
        html: page([li(T1, "1965 Chevrolet El Camino", "$14,000", null), li(T2, "1971 Chevrolet C10", "$9,500", null),
          li(T3, "1972 Ford Bronco", "$28,000", null), li(T4, "1999 Honda Civic", "$3,000", null)], []) }] }, []),
    gate: async () => ({ open: true }), ingest: async () => ({ status: "created" }),
    writeEvent: (async (_sb: unknown, row: any) => { stamped.push(row); return { action: "updated", id: "e" }; }) as any,
  }, { enabled: true, live_hours: 72 });
  const moved = (token: string) => stamped.find((s) => s.source_listing_id === `card:${token}`).updated_at;
  assertEquals([T1, T2, T3, T4].map((token) => moved(token) !== undefined), [false, true, true, true]);
  assertEquals([T2, T3, T4].every((token) => Date.parse(moved(token)) >= from), true);
});

Deno.test("run: gated above the IO ceiling, disabled when off", async () => {
  const deps = { supabase: fakeClient({}, []), ingest: async () => ({ status: "created" }),
    gate: async () => ({ open: false, io_waiters: 6, lock_waiters: 0, slow_rest_queries: 0 }) };
  assertEquals((await runCraigslistCards(deps, { enabled: true, max_io_waiters: 5 })).status, "gated");
  assertEquals((await runCraigslistCards(deps, { enabled: true, max_io_waiters: 5 }, {})).landed, 0);
  assertEquals((await runCraigslistCards(deps, { enabled: false })).status, "disabled");
  const locked = { ...deps, gate: async () => ({ open: false, io_waiters: 1, lock_waiters: 2, slow_rest_queries: 0 }) };
  assertEquals((await runCraigslistCards(locked, { enabled: true, max_io_waiters: 5 })).status, "gated");
});

Deno.test("run: newest page first; the mark is the newest page read, and cards past the cap are not held back", async () => {
  const PNEW = "22222222-2222-2222-2222-222222222222", POLD = "22222222-2222-2222-2222-222222222221";
  const html = (a: string, b: string) => page([li(a, "1965 Chevrolet El Camino", "$14,000", null), li(b, "1971 Chevrolet C10", "$9,500", null)], []);
  const writes: any[] = [], ingested: any[] = [];
  // The fake returns rows in the order given: the query orders fetched_at descending, so the newest is first.
  const rep = await runCraigslistCards({
    supabase: fakeClient({ system_state: [], vehicle_events: [], import_queue: [], listing_page_snapshots: [
      { id: PNEW, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html: html(T1, T2) },
      { id: POLD, listing_url: "https://y.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 3_600_000).toISOString(), html: html(T3, T4) },
    ] }, writes),
    gate: async () => ({ open: true }),
    ingest: async (input) => { ingested.push(input); return { status: "created", vehicle_id: "v", card_landing: { event: "inserted", place: "none" } }; },
  }, { enabled: true, max_land: 1 });
  assertEquals(rep.landed, 1);
  assertEquals(ingested.map((i) => i.craigslist_card.token), [T1]);
  const state = writes.find((w) => w.table === "system_state").upsert.value;
  assertEquals(state.cursor_id, PNEW);
  assertEquals(rep.cursor.lag_minutes, 1);
});

Deno.test("run: the model stops at the catalog; a held twin lands with no vehicle; one key per page", async () => {
  const P = "44444444-4444-4444-4444-444444444444", T5 = "Zz8wVrj962hg76D6UcPAWq";
  const html = page([
    li(T1, "2014 Kia SORENTO IN PERFECT", "$6,500", null),
    li(T2, "2015 Ford F150 XLT crew", "$9,000", null),
    li(T3, "2012 Honda Civic LX", "$5,000", null),
    li(T5, "2012 Honda civic coupe", "$5,000", null),
  ], [ldItem("2014 Kia SORENTO IN PERFECT", "6500"), ldItem("2015 Ford F150 XLT crew", "9000"),
  ]);  // the Civics carry no JSON-LD place: keyed by their search site
  const rows: Rows = {
    system_state: [], vehicle_events: [], import_queue: [],
    canonical_makes: [...MAKES, { canonical_name: "kia", display_name: "Kia", short_name: null, aliases: [] }],
    canonical_models: [
      { make: "Kia", canonical_model: "Sorento", canonical_series: null, aliases: ["sorento"] },
      { make: "Ford", canonical_model: "F-150", canonical_series: null, aliases: ["f150", "f 150"] },
      { make: "Honda", canonical_model: "Civic", canonical_series: null, aliases: [] },
    ],
    oem_trim_levels: [{ trim_name: "XLT", trim_level: null }, { trim_name: "LX", trim_level: null }],
    classified_asks_live: [{ vehicle_id: "vheld", source_platform: "craigslist", region_code: "CA", current_price: 9000, year: 2015, mk: "Ford", md: "f150 crew cab" }],
    listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html }],
  };
  const ingested: any[] = [];
  const rep = await runCraigslistCards({
    supabase: fakeClient(rows, []),
    gate: async () => ({ open: true }),
    ingest: async (input) => {
      ingested.push(input);
      return input.craigslist_card.twins ? { status: "unresolved", reason: "craigslist_card_twin" }
        : { status: "created", vehicle_id: `v-${input.craigslist_card.token}`, card_landing: { event: "inserted", place: "written" } };
    },
  }, { enabled: true });
  const by = (t: string) => ingested.find((i) => i.craigslist_card.token === t);
  assertEquals([by(T1).year, by(T1).make, by(T1).model], [2014, "Kia", "SORENTO"]);
  assertEquals(by(T1).craigslist_card.twins, undefined);
  assertEquals(by(T2).model, "F150 XLT");
  assertEquals(by(T2).craigslist_card.twins, ["vheld"]);
  // Two Civics at one price on one search page: the first lands, the second lands after it as its twin.
  assertEquals([by(T3).craigslist_card.twins, by(T5).craigslist_card.twins], [undefined, [`v-${T3}`]]);
  assertEquals([rep.landed, rep.twin_held, rep.twin_in_page, rep.model_clipped], [2, 2, 1, 3]);
});

Deno.test("run: a title with no identity is left for the detail ingest; a refusal is not sent again", async () => {
  const P = "33333333-3333-3333-3333-333333333333";
  const html = page([li(T1, "reliable SUV", "$4,000", null), li(T2, "1971 Chevrolet C10", "$9,500", null)], []);
  const rows: any = { system_state: [], vehicle_events: [], import_queue: [],
    listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html }] };
  const writes: any[] = [];
  let calls = 0;
  const deps = { supabase: fakeClient(rows, writes), gate: async () => ({ open: true }),
    ingest: async () => { calls++; return { status: "rejected", reason: "quality_gate_reject" }; } };
  const first = await runCraigslistCards(deps, { enabled: true });
  assertEquals([first.no_identity, first.rejected, calls], [1, 1, 1]);
  const state = writes.find((w) => w.table === "system_state").upsert.value;
  assertEquals(state.refused, [T2]);
  rows.system_state = [{ key: "craigslist_cards", value: { ...state, cursor_at: undefined, cursor_id: undefined } }];
  const second = await runCraigslistCards(deps, { enabled: true });
  assertEquals([second.refused_before, calls], [1, 1]);
});

Deno.test("run: a make that is no canonical make is left for the detail ingest", async () => {
  const P = "44444444-4444-4444-4444-444444444444";
  const html = page([li(T1, "1972 FJ40 Land Cruiser", "$29,500", null), li(T2, "1966 Chevy C10", "$6,500", null)], []);
  const sent: any[] = [];
  const rep = await runCraigslistCards({
    supabase: fakeClient({ system_state: [], vehicle_events: [], import_queue: [],
      listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html }] }, []),
    gate: async () => ({ open: true }),
    ingest: async (i) => { sent.push(i.text); return { status: "created", vehicle_id: "v", card_landing: { event: "inserted", place: "none" } }; },
  }, { enabled: true });
  assertEquals([rep.make_unknown, rep.landed, sent], [1, 1, ["1966 Chevy C10"]]);
});
