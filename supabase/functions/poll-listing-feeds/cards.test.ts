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
const ldItem = (name: string, price: string, lat = 33.82, lng = -118.26, img = "https://images.craigslist.org/00303_ahRAdKB440H_0t20CI_600x450.jpg") => ({
  "@type": "ListItem",
  item: { name, image: [img], offers: { price, availableAtOrFrom: { geo: { latitude: lat, longitude: lng },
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
    hood: "carson", locality: "Carson", region: "CA", latitude: 33.82, longitude: -118.26,
    image: "https://images.craigslist.org/00303_ahRAdKB440H_0t20CI_600x450.jpg" });
  assertEquals(cards[1].title, "1971 Chevrolet C10 & trailer");
  assertEquals([cards[1].image, cards[2].image, cards[3].image], [null, null, null]);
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

Deno.test("run: gated above the IO ceiling, disabled when off", async () => {
  const deps = { supabase: fakeClient({}, []), ingest: async () => ({ status: "created" }),
    gate: async () => ({ open: false, io_waiters: 6, lock_waiters: 0, slow_rest_queries: 0 }) };
  assertEquals((await runCraigslistCards(deps, { enabled: true, max_io_waiters: 5 })).status, "gated");
  assertEquals((await runCraigslistCards(deps, { enabled: true, max_io_waiters: 5 }, {})).landed, 0);
  assertEquals((await runCraigslistCards(deps, { enabled: false })).status, "disabled");
  const locked = { ...deps, gate: async () => ({ open: false, io_waiters: 1, lock_waiters: 2, slow_rest_queries: 0 }) };
  assertEquals((await runCraigslistCards(locked, { enabled: true, max_io_waiters: 5 })).status, "gated");
});

Deno.test("run: a page whose landings exceed the cap stays the cursor's next page", async () => {
  const P = "22222222-2222-2222-2222-222222222222";
  const html = page([li(T1, "1965 el camino", "$14,000", null), li(T2, "1971 Chevrolet C10", "$9,500", null)], []);
  const writes: any[] = [];
  const rep = await runCraigslistCards({
    supabase: fakeClient({ system_state: [], vehicle_events: [], import_queue: [],
      listing_page_snapshots: [{ id: P, listing_url: "https://x.craigslist.org/search/cta", fetched_at: new Date(Date.now() - 60_000).toISOString(), html }] }, writes),
    gate: async () => ({ open: true }),
    ingest: async () => ({ status: "created", vehicle_id: "v", card_landing: { event: "inserted", place: "none" } }),
  }, { enabled: true, max_land: 1 });
  assertEquals(rep.landed, 1);
  const state = writes.find((w) => w.table === "system_state").upsert.value;
  assertEquals(state.cursor_id === P, false);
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
