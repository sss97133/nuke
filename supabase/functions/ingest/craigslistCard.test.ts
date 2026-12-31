import { assertEquals } from "jsr:@std/assert@1";
import { landCardTwin, landCraigslistCard, validCard } from "./craigslistCard.ts";

const URL_ = "https://www.craigslist.org/view/d/carson-1965-el-camino/3Rtw2rH3EMwnMpaZrLPQxq";
const card = { token: "3Rtw2rH3EMwnMpaZrLPQxq", snapshot_id: "8b5c032b-0498-4724-a5e7-449bdfb4bcdf", observed_at: "2026-12-03T18:00:00Z",
  title: "1965 el camino", hood: "carson", place: { locality: "Carson", region: "CA", latitude: 33.82, longitude: -118.26 }, sighting_live_hours: 72 };

Deno.test("validCard: the token must be the URL's; bad clocks, ids and hours refuse", () => {
  assertEquals(validCard(URL_, card)?.token, card.token);
  assertEquals(validCard(URL_, { ...card, token: "other0000000" }), null);
  assertEquals(validCard("https://losangeles.craigslist.org/cto/d/x/8006904360.html", card), null);
  assertEquals(validCard(URL_, { ...card, snapshot_id: "x" }), null);
  assertEquals(validCard(URL_, { ...card, observed_at: "2099-01-01T00:00:00Z" }), null);
  assertEquals(validCard(URL_, { ...card, sighting_live_hours: 0 }), null);
  assertEquals(validCard(URL_, { ...card, place: { locality: "Carson", region: "California", latitude: 33.8, longitude: null } })?.place, null);
});

Deno.test("landCraigslistCard: episode keyed by the share token with the sighting clock, place row once", async () => {
  const inserts: any[] = [];
  let seen: any[] = [];
  const sb = { from: (t: string) => {
    const b: any = { select: () => b, eq: () => b, is: () => b, limit: async () => ({ data: seen, error: null }),
      insert: async (row: any) => { inserts.push({ t, row }); return { error: null }; } };
    return b;
  } };
  const events: any[] = [];
  const write = (async (_sb: unknown, row: any, policy: any) => { events.push({ row, policy }); return { action: "inserted", id: "e1" }; }) as any;
  const got = await landCraigslistCard(sb, { vehicleId: "v1", listingUrl: URL_, card: validCard(URL_, card)!, price: 14000 }, write);
  assertEquals([got.listing_event.action, got.place], ["inserted", "written"]);
  assertEquals(events[0].row.source_listing_id, "card:3Rtw2rH3EMwnMpaZrLPQxq");
  assertEquals(events[0].row.current_price, 14000);
  assertEquals(events[0].row.metadata.sighting_live_hours, 72);
  assertEquals(events[0].row.metadata.last_checked_at, "2026-12-03T18:00:00.000Z");
  assertEquals(events[0].policy, { preserveEventStatus: true, sourceObservedAt: "2026-12-03T18:00:00.000Z" });
  assertEquals([inserts[0].t, inserts[0].row.region_code, inserts[0].row.latitude, inserts[0].row.metadata.method],
    ["vehicle_location_observations", "CA", 33.82, "search_card_json_ld"]);
  seen = [{ id: "x" }];
  assertEquals((await landCraigslistCard(sb, { vehicleId: "v1", listingUrl: URL_, card: validCard(URL_, card)!, price: 14000 }, write)).place, "duplicate");
  assertEquals(inserts.length, 1);
});

Deno.test("the card's price lands with the currency the search page states", async () => {
  const events: any[] = [];
  const sb = { from: () => { const b: any = { select: () => b, eq: () => b, is: () => b, limit: async () => ({ data: [{ id: "x" }], error: null }) }; return b; } };
  const write = (async (_sb: unknown, row: any) => { events.push(row); return { action: "inserted", id: "e1" }; }) as any;
  const land = (over: Record<string, unknown>, price: number | null = 14000) =>
    landCraigslistCard(sb, { vehicleId: "v1", listingUrl: URL_, card: validCard(URL_, { ...card, ...over })!, price }, write);
  await land({ currency: "USD" });
  await land({});
  await land({ currency: "dollars" });
  await land({ currency: "USD" }, null);
  assertEquals(events.map((e) => [e.current_price, e.currency_code, e.currency_source]), [
    [14000, "USD", `craigslist offers.priceCurrency, page ${card.snapshot_id}`],
    [14000, null, null], [14000, null, null], [undefined, undefined, undefined],
  ]);
});

Deno.test("landCardTwin: a likely cross-post lands as an unresolved listing observation naming its twins, no vehicle", async () => {
  const TWIN = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  assertEquals(validCard(URL_, { ...card, twins: [TWIN, TWIN] })?.twins, [TWIN]);
  assertEquals(validCard(URL_, { ...card, twins: ["not-a-uuid"] }), null);
  assertEquals(validCard(URL_, { ...card, twins: [] })?.twins, undefined);
  const obs: any[] = [];
  const got = await landCardTwin({ supabase: {}, writeObservation: (async (_sb: unknown, input: any) => {
    obs.push(input); return { observationId: "o1", duplicate: false, errors: [] };
  }) as any }, { listingUrl: URL_, card: validCard(URL_, { ...card, twins: [TWIN] })!, year: 1965, make: "Chevrolet", model: "El Camino",
    price: 14000, imageUrls: ["https://images.craigslist.org/x_600x450.jpg"] });
  assertEquals([got.observation, got.observation_id], ["written", "o1"]);
  assertEquals([obs[0].vehicleId, obs[0].unresolved, obs[0].observationKind, obs[0].observedAt], [null, true, "listing", "2026-12-03T18:00:00.000Z"]);
  assertEquals([obs[0].fields.unresolved_reason, obs[0].fields.twin_vehicle_ids, obs[0].fields.asking_price, obs[0].fields.place_region],
    ["cross_post_candidate", TWIN, 14000, "CA"]);
  assertEquals(obs[0].rawData.twin_vehicle_ids, [TWIN]);
});
