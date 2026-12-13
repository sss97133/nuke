import { proveCabRepeat, resolveCabMatch, verifyRepeatSeller } from "./repeatSale.ts";
import { sellerTypeRow } from "../_shared/sellerType.ts";
import type { CabDepth } from "./cabPage.ts";

const lot = "Ab12Cd34";
const url = "https://carsandbids.com/auctions/" + lot + "/1993-ford-ranger-xlt";
const old = url.replace(lot, "Ef56Gh78");
const vin = "TESTABCD123456789";
const closed = "2024-01-02T18:12:34Z";
const fetched = "2026-07-08T11:23:00Z";
const digest = "7e".repeat(32);
const html = `<a href="${url}#" class="auctions-toggle nav-link"></a><h1>1993 Ford Ranger XLT</h1>
  <dt>VIN</dt><dd>${vin}</dd><dt>Make</dt><dd><a>Ford</a></dd>
  <dt>Model</dt><dd><a>Ranger</a><button>Watch</button></dd><dt>Seller Type</dt><dd>Private Party</dd>`;
const capture = () => ({
  url, lot, vehicleId: "owner", vin, year: 1993, make: "Ford", model: "Ranger XLT", sellerType: "private",
  depth: {
    outcome: "sold", endedAt: "2026-07-05T19:21:00Z", amount: 19000, bidCount: 1, commentCount: 1,
    comments: [{ id: "b", bidAmount: 19000, postedAt: "2026-07-05T19:20:00Z" },
      { id: "c", bidAmount: null, postedAt: "2026-07-05T19:19:00Z" }],
    seller: { name: "fixture", profileUrl: "https://carsandbids.com/user/fixture" }, photos: ["image"], photoCountClaimed: 1,
  } as CabDepth,
  snapshot: { id: "archive", listing_url: url, platform: "carsandbids", http_status: 200, fetch_method: "firecrawl",
    html, fetched_at: fetched, html_sha256: digest },
  expectedSnapshot: "archive", digest,
});

const owner = { id: "owner", year: 1993, make: "Ford", model: "Ranger", vin,
  listing_url: old, discovery_url: old.toLowerCase(), is_public: true, status: "active", listing_kind: "vehicle",
  sale_date: closed.slice(0, 10), sale_price: 16000, sale_status: "sold" };
const prior = { vehicle_id: "owner", source_url: old, source_listing_id: "Ef56Gh78" };
const event = { ...prior, id: "previous", source_platform: "cars_and_bids", event_type: "auction", event_status: "sold", final_price: 16000, ended_at: closed };
const auction = { ...prior, id: "lot", source: "cars_and_bids", outcome: "sold", winning_bid: 16000, auction_end_date: closed };
type Tables = Record<string, Record<string, unknown>[]>;

function reader(changes: Tables = {}, fail = "") {
  const rows: Tables = { vehicles: [owner], vehicle_events: [event], auction_events: [auction], ...changes };
  return { from(name: string) {
    let found = rows[name] ?? [];
    const q = {
      select() { return q; },
      eq(key: string, value: unknown) { found = found.filter(row => row[key] === value); return q; },
      is(key: string, value: unknown) { found = found.filter(row => (row[key] ?? null) === value); return q; },
      in(key: string, values: unknown[]) { found = found.filter(row => values.includes(row[key])); return q; },
      or() { found = found.filter(row => row.linked_by_user_id != null || row.user_confirmed === true); return q; },
      ilike(key: string, pattern: string) {
        found = found.filter(row => String(row[key]).toLowerCase().includes(pattern.slice(1, -1).toLowerCase()));
        return q;
      },
      limit(size: number) { return { data: found.slice(0, size), error: fail === name ? { message: "offline" } : null }; },
    };
    return q;
  } };
}
async function refuses(promise: Promise<unknown>) {
  try { await promise; } catch (e) { if (e instanceof Error && e.message.includes("C&B")) return; throw e; }
  throw Error("unsafe admission");
}

Deno.test("VIN alone takes the guarded path even with an explicit parent; a matching discovery keeps the original path", async () => {
  for (const supplied of [null, "owner"]) {
    const match = await resolveCabMatch(reader(), url, vin, supplied);
    if (!match.vinOnly || match.vehicleId !== "owner") throw Error("unsafe vehicle projection");
    if ((await resolveCabMatch(reader(), old, vin, supplied)).vinOnly) throw Error("lost bound auction");
  }
  if ((await resolveCabMatch(reader({ vehicles: [] }), url, vin, null)).vehicleId) throw Error("invented owner");
  await refuses(resolveCabMatch(reader(), url, vin, "other"));
  await refuses(resolveCabMatch(reader({ vehicles: [{ ...owner, vin: vin.toLowerCase() }] }), url, vin, null));
  await refuses(resolveCabMatch(reader({ vehicles: [owner, { ...owner, id: "second" }] }), url, vin, null));
  await refuses(resolveCabMatch(reader({ vehicles: [owner, { id: "shell", discovery_url: url }] }), url, vin, null));
  await refuses(resolveCabMatch(reader({}, "vehicles"), url, vin, null));
});

Deno.test("a second sold lot needs a complete, verified post-close page and its declared seller", async () => {
  const input = capture();
  const proof = await proveCabRepeat(reader(), input);
  if (proof.declared !== "Private Party" || proof.existingReceipt) throw Error("bad admission");
  const bat = "https://bringatrailer.com/listing/1993-ford-ranger/";
  await proveCabRepeat(reader({
    vehicles: [{ ...owner, listing_url: bat, discovery_url: bat }],
    vehicle_events: [{ ...event, source_url: bat, source_platform: "bat" }],
    auction_events: [{ ...auction, source_url: bat, source: "bat" }],
  }), input);
  for (const patch of [
    { expectedSnapshot: "other" }, { digest: "ab".repeat(32) }, { lot: lot.toLowerCase() }, { sellerType: "dealer" },
    { year: 1992 }, { model: "Explorer" }, { make: "Lincoln" }, { vin: "TESTABCD123456788" },
  ]) await refuses(proveCabRepeat(reader(), { ...input, ...patch }));
  for (const patch of [
    { listing_url: url.toLowerCase() }, { fetched_at: "2026-07-05T19:40:00Z" }, { fetched_at: closed }, { platform: "other" }, { http_status: 404 },
    { html: html.replace("Private Party", "unknown") }, { html: html.replace(url, old) + url },
    { html: html.replace(vin, "other") + vin }, { html: html + "<dt>Model</dt><dd>Explorer</dd>" },
  ]) await refuses(proveCabRepeat(reader(), { ...input, snapshot: { ...input.snapshot, ...patch } }));
  for (const patch of [
    { seller: null }, { outcome: "reserve_not_met" as const }, { endedAt: closed }, { bidCount: 2 },
    { photoCountClaimed: 2 }, { commentCount: 2 }, { amount: 21000 },
  ]) await refuses(proveCabRepeat(reader(), { ...input, depth: { ...input.depth, ...patch } }));
});

Deno.test("owners, incomplete prior results, held URLs, duplicate events and unreadable guards stop the intake", async () => {
  const prospect = { vehicle_id: "other", source_url: url, source_listing_id: lot };
  for (const changed of [
    { ...owner, auction_outcome: "active" }, { ...owner, model: "Explorer" }, { ...owner, listing_url: url }, { ...owner, sale_date: null },
    { ...owner, owner_id: "private" }, { ...owner, is_public: false }, { ...owner, merged_into_vehicle_id: "other" },
    { ...owner, sold_price: 100 }, { ...owner, sale_status: "active" }, { ...owner, sale_price: 3 },
  ]) await refuses(proveCabRepeat(reader({ vehicles: [changed] }), capture()));
  for (const changed of [
    { vehicles: [owner, { id: "other", listing_url: url.toLowerCase() + "/" }] },
    { vehicle_events: [event, { ...event, ...prospect }] }, { auction_events: [auction, { ...auction, ...prospect }] },
    { vehicle_events: [event, { ...event, source_url: url }] }, { vehicle_events: [{ ...event, identity_check: "mismatch" }] },
    { vehicle_events: [{ ...event, source_suspect: ["vehicle_id"] }] }, { vehicle_events: [{ ...event, ended_at: fetched }] },
    { auction_events: [{ ...auction, winning_bid: 99 }] }, { auction_events: [{ ...auction, duplicate_of: "old" }] },
    { deal_jackets: [{ vehicle_id: "owner" }] },
    { organization_vehicles: [{ vehicle_id: "owner", user_confirmed: true }] },
    { record_quarantine: [{ tbl: "vehicles", row_id: "owner" }] }, { vehicle_contributors: [{ vehicle_id: "owner" }] },
    { ownership_verifications: [{ vehicle_id: "owner" }] }, { vehicle_user_permissions: [{ vehicle_id: "owner", is_active: true }] },
    { vehicle_observations: [{ kind: "listing", source_identifier: lot, vehicle_id: "other" }] },
  ] as Tables[]) await refuses(proveCabRepeat(reader(changed), capture()));
  for (const table of ["record_quarantine", "auction_events", "vehicle_events", "vehicle_observations"]) {
    await refuses(proveCabRepeat(reader({}, table), capture()));
  }
});

Deno.test("seller signal must be declared, accepted and read back against the new event", async () => {
  const row = sellerTypeRow({ eventId: "new", basis: "declared", method: "cab_seller_type_label",
    value: "private", field: "Seller Type", text: "Seller Type: Private Party" });
  const saved = { ...row };
  await verifyRepeatSeller(reader({ lot_quality_signal: [saved] }), row, 1);
  await refuses(verifyRepeatSeller(reader({ lot_quality_signal: [saved] }), row, 0));
  for (const patch of [{ event_id: "previous" }, { value: "dealer" }, { evidence: { ...row.evidence, basis: "inferred" } }]) {
    await refuses(verifyRepeatSeller(reader({ lot_quality_signal: [{ ...saved, ...patch }] }), row, 1));
  }
  await refuses(verifyRepeatSeller(reader({ lot_quality_signal: [saved],
    record_quarantine: [{ tbl: "vehicle_events", row_id: "new" }] }), row, 1));
});
