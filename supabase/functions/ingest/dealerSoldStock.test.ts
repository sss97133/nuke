/** GMTV Garage through the real capture and landing code: sold, still for sale, and a page that establishes neither. */
import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";
import { landDealerCapture, prepareDealerCapture } from "./dealer.ts";
import { page, url } from "../_shared/motorsParser.test.ts";

const CURRENT = "https://www.gmtvgarage.com/inventory/?listing_status=active";
const sha = async (v: string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(v)))].map(b => b.toString(16).padStart(2, "0")).join("");

async function world(html: string, inventory: string | null, priorEvent: any = null) {
  const hash = await sha(html), fetchedAt = new Date(Date.now() - 1000).toISOString();
  const fetched: string[] = [], writes: { path: string; method: string; body: any; query: string }[] = [];
  let observation: any, event = priorEvent;
  const db = createClient("https://fixture.invalid", "synthetic-service-key", { auth: { persistSession: false, autoRefreshToken: false }, global: { fetch: async (input, init = {}) => {
    const u = new URL(String(input)), method = init.method ?? "GET", body = init.body ? JSON.parse(String(init.body)) : null, path = u.pathname.split("/").pop()!;
    if (method !== "GET") writes.push({ path, method, body, query: decodeURIComponent(u.search) });
    switch (path) {
      case "extraction_runs": return Response.json(method === "GET" ? [] : { id: "visit" });
      case "listing_feeds": return Response.json({ enabled: true, poll_interval_minutes: 360 });
      case "platform_config": return Response.json(null);
      case "observation_sources": assertEquals(u.searchParams.get("slug"), "eq.gmtv-garage"); return Response.json({ id: "source", species: "dealer", supported_observations: ["listing"] });
      // The archive keys pages without the closing slash.
      case "listing_page_snapshots": return Response.json({ id: "snapshot", platform: "gmtv_garage", listing_url: url, fetched_at: fetchedAt, html_sha256: hash, success: true, http_status: 200 });
      case "ingest-observation": observation = { id: "observation", vehicle_id: body.vehicle_id, source_id: "source", source_url: body.source_url, raw_source_ref: body.raw_source_ref }; return Response.json({ success: true, observation_id: "observation" });
      case "vehicle_observations": return Response.json(observation);
      case "vehicle_events": if (method === "GET") return Response.json(event ? [event] : []); event = { ...event, ...body, id: "event" }; return Response.json([{ id: "event" }]);
      case "vehicles": return Response.json([{ id: "vehicle" }]);
    }
    throw Error("unexpected request: " + u.pathname);
  } } });
  const capture = () => prepareDealerCapture(db, url, async (address: string, options: any) => {
    fetched.push(address);
    assertEquals([options.useFirecrawl, options.firecrawlOnBlock, options.directFetchOptions.publicOnly], [false, false, true]);
    const body = address === CURRENT ? inventory : address === url + "/" ? html : null;
    return { html: body, markdown: null, snapshotId: address === CURRENT ? "inventory" : "snapshot", cached: false, source: "direct", url: address, platform: "gmtv_garage", statusCode: body ? 200 : 503, error: body ? null : "HTTP 503", costCents: 0 } as any;
  });
  const of = (path: string) => writes.filter(w => w.path === path);
  return { db, capture, fetched, writes, of };
}

Deno.test("a sold car lands as sold, with no date or price made up, and only its own listing comes off sale", async () => {
  const w = await world(page(), null);
  const receipt = await landDealerCapture(w.db, await w.capture(), "vehicle");
  assertEquals(w.fetched, [url + "/"]); // the badge settles it; the current inventory is not asked
  assertEquals(receipt.availability, "sold");
  const sent = w.of("ingest-observation")[0].body;
  assertEquals([sent.source_slug, sent.extraction_method, sent.source_url], ["gmtv-garage", "dealer_motors_v1", url]);
  assertEquals([sent.structured_data.asking_price, sent.structured_data.source_price_text, sent.structured_data.vin], [null, "$38,000", "1H57H41699763"]);
  const event = w.of("vehicle_events")[0].body;
  assertEquals([event.source_platform, event.event_type, event.event_status], ["GMTV Garage", "listing", "sold"]);
  assertEquals(["sold_at", "ended_at", "final_price", "current_price"].filter(k => k in event), []);
  assertEquals([event.metadata.sale_date_status, event.metadata.sale_price_status], ["not_stated", "not_stated"]);
  const vehicle = w.of("vehicles")[0];
  assertEquals(vehicle.body, { is_for_sale: false });
  // The vehicle row holds the address without www; only a row this listing put up is touched.
  assertEquals(new URLSearchParams(vehicle.query).get("listing_url"), `in.(${url},${url.replace("//www.", "//")})`);
});

Deno.test("a car on the dealer's current inventory lands as an active listing, and one that sells later turns sold", async () => {
  const w = await world(page({ sold: false, price: null }), `<a href="${url}/">1974 Chevrolet Monte Carlo</a>`);
  const capture = await w.capture();
  assertEquals(w.fetched, [url + "/", CURRENT]);
  assertEquals([capture.fields.availability, capture.fields.availability_basis], ["for_sale", "current_inventory:inventory"]);
  await landDealerCapture(w.db, capture, "vehicle");
  assertEquals([w.of("vehicle_events")[0].body.event_status, w.of("vehicles")[0].body.is_for_sale], ["active", true]);
  const later = await world(page(), null, { id: "event", metadata: {}, sold_at: null, ended_at: null });
  await landDealerCapture(later.db, await later.capture(), "vehicle");
  assertEquals([later.of("vehicle_events")[0].method, later.of("vehicle_events")[0].body.event_status], ["PATCH", "sold"]);
});

Deno.test("an inventory page that links its cars by path alone still counts", async () => {
  const w = await world(page({ sold: false }), `<a href="${new URL(url).pathname}">1974 Chevrolet Monte Carlo</a>`);
  assertEquals((await w.capture()).fields.availability, "for_sale");
});

Deno.test("no badge and not on the current inventory, or an inventory that cannot be read, writes nothing", async () => {
  const unlisted = await world(page({ sold: false }), `<a href="${url}-2/">another car</a>`);
  await assertRejects(unlisted.capture, Error, "dealer_sale_status_not_established");
  const down = await world(page({ sold: false }), null);
  await assertRejects(down.capture, Error, "dealer_current_inventory_unavailable");
  assertEquals([...unlisted.writes, ...down.writes], []);
});
