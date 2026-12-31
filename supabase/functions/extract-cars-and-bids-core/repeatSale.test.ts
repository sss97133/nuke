import { sha256Hex } from "../_shared/batAuctionRecord.ts";
import { inspectRepeatThread, proveCabRepeat, proveCabSeed, retainCabSeed, resolveCabMatch, verifyRepeatSeller } from "./repeatSale.ts";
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
    // Apply filters before the projection, as PostgREST does. Unselected
    // columns must never be available to the evidence checks.
    let fields: string[] = [];
    const project = (row: Record<string, unknown>) => Object.fromEntries(fields.map(key => [key, row[key] ?? null]));
    const q = {
      select(columns: string) { fields = columns.split(",").map(key => key.trim()); return q; },
      eq(key: string, value: unknown) { found = found.filter(row => row[key] === value); return q; },
      is(key: string, value: unknown) { found = found.filter(row => (row[key] ?? null) === value); return q; },
      in(key: string, values: unknown[]) { found = found.filter(row => values.includes(row[key])); return q; },
      or() { found = found.filter(row => row.linked_by_user_id != null || row.user_confirmed === true); return q; },
      ilike(key: string, pattern: string) {
        found = found.filter(row => String(row[key]).toLowerCase().includes(pattern.slice(1, -1).toLowerCase()));
        return q;
      },
      order() { return q; },
      range(start: number, end: number) { return { data: found.slice(start, end + 1).map(project) }; },
      limit(size: number) { return { data: found.slice(0, size).map(project), error: fail === name ? { message: "offline" } : null }; },
      maybeSingle() { return { data: found.map(project)[0] ?? null, error: fail === name ? { message: "offline" } : null }; },
    };
    return q;
  }, rpc: (_fn: string, args: { p_vehicle_id: string }) => ({ data: args.p_vehicle_id === "alias" ? "owner" : null, error: null }) };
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

Deno.test("a merged vehicle answers with its keeper; a deleted one is never the match, and is named when nothing live has the lot", async () => {
  const same = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw Error(JSON.stringify(a)); };
  const alias = { ...owner, id: "alias", status: "merged", merged_into_vehicle_id: "owner", vin: null, listing_url: url, discovery_url: url };
  const gone = { ...owner, id: "gone", status: "inactive", deleted_at: closed, vin: null, listing_url: url, discovery_url: url };
  same(await resolveCabMatch(reader({ vehicles: [owner, alias] }), url, vin, "alias"), { vehicleId: "owner", vinOnly: false, deleted: null });
  same(await resolveCabMatch(reader({ vehicles: [owner, { ...alias, deleted_at: closed }] }), url, null, null), { vehicleId: "owner", vinOnly: false, deleted: null });
  same(await resolveCabMatch(reader({ vehicles: [owner, gone] }), url, vin, "gone"), { vehicleId: "owner", vinOnly: true, deleted: null });
  for (const supplied of [null, "gone"]) same(await resolveCabMatch(reader({ vehicles: [gone] }), url, vin, supplied), { vehicleId: null, vinOnly: false, deleted: "gone" });
  same(await resolveCabMatch(reader({ vehicles: [{ ...gone, discovery_url: old, vin }] }), url, vin, null), { vehicleId: null, vinOnly: false, deleted: null });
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

Deno.test("a resumed sale requires its exact retained observation, seller, event and optional downstream lot", async () => {
  const x = capture();
  const observation = { id: "obs", vehicle_id: owner.id, kind: "listing", source_url: url, source_identifier: lot,
    extraction_method: "dom_parse", observed_at: fetched, is_superseded: false };
  const metadata = { seller_id: "private", seller_name: "fixture", auction_observation_id: "obs",
    repeat_snapshot_id: x.snapshot.id, html_sha256: digest };
  const current = { ...event, id: "new", source_url: url, source_listing_id: lot, ended_at: x.depth.endedAt,
    sold_at: x.depth.endedAt, final_price: 19000, bid_count: 1, comment_count: 1, seller_identifier: "fixture",
    seller_external_identity_id: "seller", metadata, extraction_method: "dom_parse",
    extraction_source: "carsandbids_snapshot", extractor_version: "extract-cars-and-bids-core:3" };
  const currentLot = { ...auction, id: "newLot", source_url: url, source_listing_id: lot, auction_end_date: x.depth.endedAt,
    seller_name: "fixture", seller_type: "private", winning_bid: 19000, high_bid: 19000, total_bids: 1,
    raw_data: { repeat_event_id: current.id, snapshot_fetched_at: fetched } };
  const tables = { vehicle_events: [current, event], vehicle_observations: [observation] };
  const first = await proveCabRepeat(reader(tables), x);
  if (first.eventId !== "new" || first.auctionId || first.existingReceipt !== "obs") throw Error("wrong event checkpoint");
  const second = await proveCabRepeat(reader({ ...tables, auction_events: [auction, currentLot] }), x);
  if (second.auctionId !== "newLot" || second.sellerId !== "seller") throw Error("wrong lot checkpoint");

  // An exact retry keeps both source captures, even when the first event
  // has an explicitly attributed duplicate. Do not silently drop either.
  const paired = await anchoredFixture();
  const earlier = { ...paired.tables, vehicle_events: [paired.primary, paired.duplicate] };
  const { anchor } = await proveCabRepeat(reader(earlier), paired.input);
  const resumed = (receipt: unknown) => reader({ ...earlier, vehicle_observations: [observation],
    vehicle_events: [...earlier.vehicle_events, { ...current, metadata: { ...metadata, repeat_anchor: receipt } }],
    auction_events: [paired.sale, currentLot] });
  const retained = await proveCabRepeat(resumed(anchor), paired.input);
  if (retained.auctionId !== "newLot" || retained.anchor?.duplicate_event_id !== "shadow") throw Error("missing original anchor");
  await refuses(proveCabRepeat(resumed(undefined), paired.input));
  await refuses(proveCabRepeat(resumed({ ...anchor, snapshot_id: "elsewhere" }), paired.input));
  await refuses(proveCabRepeat(resumed({ ...anchor, event_id: "another" }), paired.input));

  const sameCapture = "2026-07-08T07:23:00.001234-04:00";
  const exact = { ...x, snapshot: { ...x.snapshot, fetched_at: "2026-07-08T11:23:00.001234+00:00" } };
  const equivalent = {
    ...tables, vehicle_observations: [{ ...observation, observed_at: sameCapture }],
    auction_events: [auction, { ...currentLot, auction_end_date: "2026-07-05T19:21:00.000+00:00",
      raw_data: { ...currentLot.raw_data, snapshot_fetched_at: sameCapture } }],
  };
  if ((await proveCabRepeat(reader(equivalent), exact)).auctionId !== "newLot") throw Error("lost exact microseconds");
  await refuses(proveCabRepeat(reader(equivalent), { ...exact,
    snapshot: { ...exact.snapshot, fetched_at: sameCapture.replace("1234", "1235") } }));
  for (const patch of [
    { metadata: null }, { metadata: { ...metadata, html_sha256: "00" } }, { metadata: { ...metadata, repeat_snapshot_id: "other" } },
    { source_listing_id: lot.toLowerCase() }, { final_price: 1 }, { duplicate_of_event_id: "older" }, { bid_count: 2 },
    { ended_at: "2026-07-05T19:21:00.000123Z" }, { seller_identifier: "other" },
    { extraction_source: "other" }, { extraction_method: null }, { extractor_version: "other" },
  ]) await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [event, { ...current, ...patch }] }), x));
  for (const patch of [{ raw_data: {} }, { duplicate_of: "other" }, { high_bid: 2 }, { seller_type: "dealer" },
    { raw_data: { ...currentLot.raw_data, snapshot_fetched_at: fetched.replace("Z", ".000001Z") } },
    { raw_data: { ...currentLot.raw_data, snapshot_fetched_at: null } }]) {
    await refuses(proveCabRepeat(reader({ ...tables, auction_events: [auction, { ...currentLot, ...patch }] }), x));
  }
  for (const change of [
    { vehicle_events: [event, current, { ...current, id: "third" }] },
    { vehicle_events: [event, current, { ...current, id: "third", vehicle_id: "other" }] },
    { vehicle_observations: [] }, { vehicle_observations: [{ ...observation, id: "other" }] },
    { record_quarantine: [{ tbl: "vehicle_events", row_id: current.id }] },
    { vehicle_events: [event], auction_events: [auction, currentLot] },
  ] as Tables[]) await refuses(proveCabRepeat(reader({ ...tables, ...change }), x));
  const signal = sellerTypeRow({ eventId: "new", value: "private", basis: "declared", method: "cab_seller_type_label",
    field: "Seller Type", text: "Seller Type: Private Party" });
  if (await verifyRepeatSeller(reader(), signal, "if-present")) throw Error("false receipt");
  if (!await verifyRepeatSeller(reader({ lot_quality_signal: [{ ...signal }] }), signal, "if-present")) throw Error("lost seller");
  await refuses(verifyRepeatSeller(reader(), signal, "required"));
  await refuses(verifyRepeatSeller(reader({ lot_quality_signal: [{ ...signal, value: "dealer" }] }), signal, "if-present"));
});

Deno.test("resume only missing native posts and hold conflicting or unlinked bid testimony", async () => {
  const bid = { id: "comment", vehicle_id: owner.id, auction_event_id: "lot2", platform: "cars_and_bids",
    source_comment_id: "b", bid_amount: 19000 };
  const msg = { ...bid, id: "text", source_comment_id: "c", bid_amount: null };
  const linked = { ...bid, auction_comment_id: bid.id };
  const check = (comments: Tables[string], bids: Tables[string] = [linked]) =>
    inspectRepeatThread(reader({ auction_comments: comments, external_auction_bids: bids }), owner.id, "lot2", capture().depth);
  if (await check([]) || await check([bid])) throw Error("incomplete discussion counted");
  const done = await check([bid, msg]);
  if (done?.bids_landed !== 1 || done.comments_landed !== 1) throw Error("missing complete receipt");
  await refuses(check([bid], []));
  await refuses(check([bid, bid]));
  await refuses(check([{ ...bid, auction_event_id: "older" }]));
  await refuses(check([{ ...bid, bid_amount: 19001 }]));
});

Deno.test("an earlier pinned unsold lot cannot turn a later unsold BaT appearance into a sale", async () => {
  const x = capture();
  x.depth.outcome = "reserve_not_met";
  const input = { ...x, pinnedUnsold: true };
  const page = "https://bringatrailer.com/listing/1993-ford-ranger-xlt";
  const end = "2026-07-07T10:00:00Z";
  const v = { ...owner, model: "Ranger XLT", listing_url: page, discovery_url: page,
    sale_date: null, sale_price: null, sale_status: "ended", auction_outcome: "reserve_not_met",
    auction_status: "ended", high_bid: 17000 };
  const e = { ...event, source_platform: "bat", source_listing_id: page.slice(8), source_url: page,
    event_status: "ended", final_price: null, current_price: 17000, bid_count: 7, ended_at: end };
  const a = { ...auction, source: "bat", source_listing_id: null, source_url: page, outcome: "reserve_not_met",
    winning_bid: null, high_bid: 17000, total_bids: 7, auction_end_date: end };
  const db = (tables: Tables = {}) => reader({ vehicles: [v], vehicle_events: [e], auction_events: [a], ...tables });
  const result = await proveCabRepeat(db(), input);
  if (result.eventId || result.auctionId || result.existingReceipt) throw Error("adopted the later event");
  await refuses(proveCabRepeat(db(), x));
  for (const change of [{ auction_end_date: closed }, { sale_price: 1 }, { sale_date: "2026-07-07" }, { model: "Ranger" }, { owner_id: "claimed" }]) {
    await refuses(proveCabRepeat(db({ vehicles: [{ ...v, ...change }] }), input));
  }
  for (const change of [{ event_status: "sold" }, { metadata: { post_auction_sale: true } }, { sold_at: end }, { current_price: 18900 }, { price_basis_conflict: true },
    { duplicate_of_event_id: "other" }, { source_listing_id: "other" }, { identity_check: "mismatch" }]) {
    await refuses(proveCabRepeat(db({ vehicle_events: [{ ...e, ...change }] }), input));
  }
  for (const change of [{ total_bids: 8 }, { source_listing_id: "other" }, { winning_bid: 17000 }, { outcome: "sold" }]) {
    await refuses(proveCabRepeat(db({ auction_events: [{ ...a, ...change }] }), input));
  }
  await refuses(proveCabRepeat(db({ vehicle_events: [{ ...e, ended_at: closed }],
    auction_events: [{ ...a, auction_end_date: closed }] }), input));
  await refuses(proveCabRepeat(db({ vehicle_events: [e, event] }), input));
});

const seed = () => {
  const x = { ...capture(), eventId: "seed" };
  x.depth.buyer = { name: "winner", profileUrl: null };
  x.depth.comments.push({ ...x.depth.comments[0], id: "early", bidAmount: 12000 });
  x.depth.bidCount = 2;
  const title = "1993 Ford Ranger XLT";
  const v = { id: x.vehicleId, year: x.year, make: x.make, model: x.model, listing_title: title,
    listing_url: url, discovery_source: "carsandbids", is_public: true, status: "active", listing_kind: "vehicle",
    high_bid: 12000, auction_end_date: "2026-07-05T19:19:00Z", sale_status: "not_sold", auction_status: "ended" };
  const e = { id: x.eventId, vehicle_id: v.id, source_platform: "cars_and_bids", source_url: url, source_listing_id: lot,
    event_type: "auction", event_status: "active", metadata: { title }, extraction_source: "extract-cars-and-bids-core",
    extractor_version: "cab-core-backfill:1.0", extraction_method: "vehicles_backfill", current_price: "12000" };
  const tables = { vehicles: [v], vehicle_events: [e], auction_events: [] };
  return { x, v, e, tables };
};

Deno.test("backfill close needs its exact open event, native page, prior bid and independently confirmed hammer", async () => {
  const { x, tables } = seed();
  const proof = await proveCabSeed(reader(tables), x);
  if (proof.vin !== vin || proof.eventId !== "seed" || proof.high !== 12000 || proof.existingReceipt) throw Error("wrong seed");
  const short = { ...x, snapshot: { ...x.snapshot, html: html.replace(vin, "AB-1234567") } };
  if ((await proveCabSeed(reader(tables), short)).vin) throw Error("chassis label promoted");
  x.depth.buyer = null;
  await refuses(proveCabSeed(reader(tables), x));
  x.depth.outcome = "reserve_not_met";
  x.depth.postAuctionSale = { kind: "post_auction_sale", price: 22000, occurred_at: null };
  await proveCabSeed(reader(tables), x);
  for (const edit of [{ digest: "99".repeat(32) }, { expectedSnapshot: "other" }, { eventId: "other" },
    { lot: lot.toLowerCase() }, { make: "Not Ford" }, { vin: vin.replace("T", "A") },
    { snapshot: { ...x.snapshot, html: html.replace("<h1>1993", "<h1>1994") } },
    { snapshot: { ...x.snapshot, html: html + "<dt>VIN</dt><dd>" + vin + "</dd>" } },
    { snapshot: { ...x.snapshot, fetched_at: "2026-07-05T19:21:10Z" } }]) {
    await refuses(proveCabSeed(reader(tables), { ...x, ...edit }));
  }
  for (const change of [{ bidCount: 3 }, { amount: 22000 }, { outcome: "cancelled" as const },
    { comments: [x.depth.comments[0], x.depth.comments[0]] }]) {
    await refuses(proveCabSeed(reader(tables), { ...x, depth: { ...x.depth, ...change } }));
  }
});

Deno.test("a yearless manufacturer concept closes only on its blank named seed and retains donor evidence separately", async () => {
  const { x, v, e } = seed();
  const title = "Ford Ranger Roadster Concept";
  const page = html.replace("1993 Ford Ranger XLT", title) + "<dt>Title Status</dt><dd>Bill of Sale</dd>";
  const sections = [
    { key: "ownership_history", heading: "Ownership History", text: "Built using a 1993 Ford Ranger donor vehicle." },
    { key: "highlights", heading: "Highlights", text: "This is a non-registerable manufacturer prototype." },
    { key: "seller_notes", heading: "Seller Notes", text: "A manufacturer concept prototype sold strictly on a Bill of Sale." },
  ];
  const input = { ...x, year: null, model: "Ranger", snapshot: { ...x.snapshot, html: page }, depth: { ...x.depth, sections } };
  const blank = { ...v, listing_title: title, year: null, make: null, model: null };
  const original = { ...e, metadata: { title } };
  const tables = { vehicles: [blank], vehicle_events: [original], auction_events: [] };
  const saved = await proveCabSeed(reader(tables), input);
  if (saved.vin !== null || saved.prototype?.listing_vin !== vin || saved.prototype.donor_year !== 1993 ||
      saved.input.year !== null) throw Error("missing donor distinction");
  for (const change of [{ year: 1993 }, { model: "Ranger" }, { make: "Ford" }, { vin }, { listing_title: "" }]) {
    await refuses(proveCabSeed(reader({ ...tables, vehicles: [{ ...blank, ...change }] }), input));
  }
  for (const changed of [page.replace("Bill of Sale", "Clean"), page.replace("Roadster Concept", "XLT"),
    page.replace(">Ford<", ">Jeep<"), page.replace("Ranger</a>", "Other</a>"), page.replace(vin, "123456"),
    page + "<dt>Year</dt><dd>1993</dd>", page + "<h1>Another listing</h1>"]) {
    await refuses(proveCabSeed(reader(tables), { ...input, snapshot: { ...input.snapshot, html: changed } }));
  }
  for (const changed of [sections.slice(1), sections.slice(0, 2), [sections[0], sections[2]],
    [...sections, sections[0]], [{ ...sections[0], text: "Built using a 1994 Ford Bronco donor vehicle" }, ...sections.slice(1)]]) {
    await refuses(proveCabSeed(reader(tables), { ...input, depth: { ...input.depth, sections: changed } }));
  }
  await refuses(proveCabSeed(reader(tables), { ...input, year: 1993 }));
  await refuses(proveCabSeed(reader({ ...tables, vehicle_events: [e] }), input));
});

Deno.test("ambiguous, owned, settled, stale or competing backfill records fail closed", async () => {
  const { x, v, e, tables } = seed();
  for (const patch of [{ vin }, { listing_url: old }, { sale_price: 12000 }, { high_bid: 11000 }, { uploaded_by: "user" },
    { owner_id: "user" }, { sale_status: "sold" }, { discovery_url: old }, { is_public: false }, { auction_outcome: "sold" },
    { image_count: 7 }, { auction_end_date: closed }, { model: "Ranger" }, { merged_into_vehicle_id: "other" }]) {
    await refuses(proveCabSeed(reader({ ...tables, vehicles: [{ ...v, ...patch }] }), x));
  }
  for (const patch of [{ event_status: "sold" }, { current_price: "10000" }, { source_listing_id: "other" },
    { source_url: old }, { extractor_version: "new" }, { final_price: 9000 }, { price_basis_conflict: true }]) {
    await refuses(proveCabSeed(reader({ ...tables, vehicle_events: [{ ...e, ...patch }] }), x));
  }
  const obs = { id: "prior", vehicle_id: v.id, observed_at: fetched, source_url: url, source_identifier: lot,
    kind: "listing", extraction_method: "dom_parse" };
  const prior = await proveCabSeed(reader({ ...tables, vehicle_observations: [obs] }), x);
  if (prior.existingReceipt !== obs.id) throw Error("wrong receipt");
  const conflicts: Tables[] = [{ vehicles: [v, { ...v, id: "other", listing_url: url + "/" }] },
    { vehicle_events: [e, { ...e, id: "other", vehicle_id: "other" }] },
    { auction_events: [{ vehicle_id: "other", source_url: url }] }, { vehicle_user_permissions: [{ vehicle_id: v.id, is_active: true }] },
    { record_quarantine: [{ tbl: "vehicle_events", row_id: e.id }] }, { vehicle_observations: [{ ...obs, is_superseded: true }] }];
  for (const changes of conflicts) await refuses(proveCabSeed(reader({ ...tables, ...changes }), x));
  await refuses(proveCabSeed(reader(tables, "vehicles"), x));
});

Deno.test("resume a pinned backfill after clock, event, or auction only through the preserved original episode", async () => {
  const { x, e, tables, v } = seed();
  const proof = await proveCabSeed(reader(tables), x);
  const observation = { id: "receipt", vehicle_id: v.id, observed_at: fetched, source_url: url, source_identifier: lot,
    kind: "listing", extraction_method: "dom_parse" };
  const mid = { ...e, id: "replacement", ended_at: x.depth.endedAt,
    metadata: { ...e.metadata, clock_locked_by_supersession: { fields: ["ended_at"], superseded_row_id: "history" } } };
  const rows: Tables = { ...tables, vehicle_observations: [observation] };
  const db = { from: (table: string) => reader(rows).from(table), rpc: (writer: string, arg: any) => {
    if (writer !== "supersede_vehicle_event_episode" || arg.p_event_id !== e.id ||
        arg.p_corrections.ended_at.expected !== null || arg.p_corrections.ended_at.value !== mid.ended_at ||
        arg.p_source.observation_id !== observation.id) throw Error("wrong supersession");
    rows.vehicle_events = [mid];
    rows.superseded_rows = [{ id: "history", source_table: "vehicle_events", row_id: e.id, row_data: e,
      source: { ...arg.p_source, writer, replacement_event_id: mid.id } }];
    return { data: { status: "superseded", replacement_event_id: mid.id, superseded_row_id: "history" } };
  } };
  const pinned = await retainCabSeed(db, proof, observation.id);
  if (!pinned.replaced || pinned.closed || pinned.eventId !== mid.id) throw Error("wrong intermediate episode");
  const noWrite = { ...db, rpc: () => { throw Error("repeated supersession"); } };
  rows.vehicles = [{ ...v, image_count: 7 }];
  await retainCabSeed(noWrite, await proveCabSeed(db, x), observation.id);
  await refuses(retainCabSeed(noWrite, pinned, "foreign"));
  const projected = { ...mid, event_status: "sold", sold_at: mid.ended_at, current_price: 19000, final_price: 19000,
    extraction_source: "carsandbids_snapshot", bid_count: 2, metadata: { ...mid.metadata, auction_observation_id: observation.id,
      seed_snapshot_id: x.snapshot.id, html_sha256: digest } };
  rows.vehicle_events = [projected];
  if (!(await proveCabSeed(db, x)).closed) throw Error("missing projected episode");
  const written = { id: "auction", vehicle_id: v.id, source_url: url, source_listing_id: lot, source: "cars_and_bids",
    outcome: "sold", auction_end_date: mid.ended_at, total_bids: 2, high_bid: 19000, winning_bid: 19000,
    raw_data: { seed_event_id: mid.id, seed_snapshot_id: x.snapshot.id } };
  rows.auction_events = [written];
  if ((await proveCabSeed(db, x)).auctionId !== written.id) throw Error("missing auction");
  const history = rows.superseded_rows[0];
  const invalid: Tables[] = [{ superseded_rows: [] }, { superseded_rows: [{ ...history, restored_at: "today" }] },
    { superseded_rows: [{ ...history, row_data: { ...e, current_price: 13000 } }] },
    { vehicle_events: [{ ...projected, current_price: 20000 }] }, { vehicle_observations: [] },
    { auction_events: [{ ...written, raw_data: {} }] }, { auction_events: [{ ...written, total_bids: 4 }] }];
  for (const change of invalid) {
    await refuses(proveCabSeed(reader({ ...rows, ...change }), x));
  }
});

// A retained second source may explain an apparent title/spec mismatch.
// The stored primary sale and both native VIN specifications must agree.
async function anchoredFixture(change: Record<string, unknown> = {}) {
  const title = "1993 Ford Ranger XLT";
  const listing = { year: 1993, make: "Ford", model: "T6 Ranger", vin, title };
  const id = prior.source_listing_id;
  const detail = { id, auction_id: id, status: "sold", listing,
    stats: { auction_end: closed, sale_amount: 16000, current_bid: { amount: 16000 } }, ...change };
  const frame = '<!-- cab-v2-api-json:' + id + ' class="bid-bar ended" -->\n<script id="cab-v2-json" type="application/json">' +
    JSON.stringify({ detail }) + "</script>";
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(frame)));
  const sha = Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
  const first = { id: "anchor", listing_url: old, metadata: { auction_id: id, extractor: "cab-api-sync:v2" },
    html: frame, html_sha256: sha, platform: "carsandbids", fetch_method: "cab_v2_api", http_status: 200,
    fetched_at: "2025-01-03T11:00:00Z", success: true };
  const input = { ...capture(), priorPin: { id: first.id, digest: sha },
    snapshot: { ...capture().snapshot, html: html.replace(">Ranger<", ">T6 Ranger<") } };
  const primary = { ...event, current_price: 16000, sold_at: closed };
  const car = { ...owner, model: listing.model, listing_title: title + " — 4x4", auction_end_date: closed, discovery_url: null };
  const sale = { ...auction, high_bid: 16000 };
  const duplicate = { ...event, id: "shadow", duplicate_of_event_id: primary.id,
    sale_truth_role: "duplicate", ended_at: null, sold_at: "2024-01-02T18:12:00Z", source_listing_id: null };
  const tables = { vehicles: [car], vehicle_events: [primary], auction_events: [sale], listing_page_snapshots: [first] };
  return { input, tables, first, car, primary, duplicate, sale, listing, detail };
}

Deno.test("matching pairs of exact auction titles and specifications can account for a generation omitted by the seller", async () => {
  const { input, tables, first, listing, car, detail } = await anchoredFixture();
  const proof = await proveCabRepeat(reader(tables), input);
  if (proof.anchor?.snapshot_id !== first.id || proof.anchor.html_sha256 !== first.html_sha256 ||
      proof.anchor.event_id !== event.id || proof.anchor.auction_id !== auction.id) throw Error("missing paired intake receipt");
  await refuses(proveCabRepeat(reader(tables), { ...input, priorPin: undefined }));
  await refuses(proveCabRepeat(reader(tables), { ...input, pinnedUnsold: true }));
  await refuses(proveCabRepeat(reader(tables), { ...input, priorPin: { ...input.priorPin, digest } }));
  for (const html of [input.snapshot.html + "<h1>Another listing</h1>",
    input.snapshot.html.replace("Ranger XLT", "Ranger XL"), input.snapshot.html.replace("T6 Ranger", "Ranger")]) {
    await refuses(proveCabRepeat(reader(tables), { ...input, snapshot: { ...input.snapshot, html } }));
  }
  for (const bad of [{ html: first.html + " " }, { success: false }, { listing_url: old.toLowerCase() }, { metadata: null },
    { fetched_at: fetched }, { fetched_at: closed }, { fetch_method: "firecrawl" }]) {
    await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...first, ...bad }] }), input));
  }
  for (const bad of [{ discovery_url: url }, { owner_shop_id: "protected" }, { listing_title: "1993 Ford Ranger" },
    { auction_end_date: fetched }, { high_bid: 5 }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicles: [{ ...car, ...bad }] }), input));
  }
  for (const bad of [{ id: lot }, { auction_id: lot }, { status: "reserve_not_met" }, { stats: { ...detail.stats, sale_amount: 7 } },
    { stats: { ...detail.stats, auction_end: closed.replace("34Z", "34.000001Z") } },
    { stats: { ...detail.stats, current_bid: { amount: 7 } } },
    ...[{ model: "Ranger" }, { vin: vin.toLowerCase() }, { title: "1993 Ford Ranger" }, { year: 1992 }, { make: "Other" }]
      .map(change => ({ listing: { ...listing, ...change } }))]) {
    const badPair = await anchoredFixture(bad);
    await refuses(proveCabRepeat(reader(badPair.tables), badPair.input));
  }
});

Deno.test("only the attributed minute-resolution duplicate of the corroborated primary can be set aside", async () => {
  const { input, tables, duplicate, primary } = await anchoredFixture();
  const rows = { ...tables, vehicle_events: [duplicate, primary] };
  const proof = await proveCabRepeat(reader(rows), input);
  if (proof.anchor?.duplicate_event_id !== duplicate.id) throw Error("missing duplicate receipt");
  for (const bad of [{ source_url: "another" }, { source_listing_id: "another" }, { sale_truth_role: "primary" },
    { duplicate_of_event_id: null }, { duplicate_of_event_id: "another" }, { sold_at: closed }, { final_price: 100 },
    { source_suspect: ["amount"] }, { identity_check: "mismatch" }, { price_basis_conflict: true }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [{ ...duplicate, ...bad }, primary] }), input));
  }
  await refuses(proveCabRepeat(reader({ ...rows, vehicle_events: [...rows.vehicle_events, { ...duplicate, id: "third" }] }), input));
  await refuses(proveCabRepeat(reader({ ...rows, record_quarantine: [{ tbl: "vehicle_events", row_id: duplicate.id }] }), input));
});

async function directCounterpart(sold = false) {
  const title = "1993 Ford Ranger XLT";
  const bat = "https://bringatrailer.com/listing/1993-ford-ranger";
  const stamp = Date.parse(closed) / 1000;
  const time = new Date((stamp + Number(sold)) * 1000).toISOString();
  const result = sold ? "Sold for $16,000 to one" : "Reserve not met, bid to $16,000";
  const comments = JSON.stringify({ comments: [{ type: "bat-bid", bidAmount: 16000, timestamp: stamp - 5 },
    { type: "bat-bid-reserve", content: result, timestamp: stamp + 1 }] });
  const firstHtml = '<link rel="canonical" href="' + bat + '/" /><link rel="shortlink" href="https://bringatrailer.com/?p=112">' +
    '<h1 class="post-title listing-post-title">' + title + '</h1><h1 class="modal-title">Confirm your bid</h1>' +
    '<div class="listing-available-info"><span data-listing-currently="112"></span><span class="date-localize" data-timestamp="' + stamp + '"></span></div>' +
    '<div class="essentials"><strong>Listing Details</strong><ul><li>Chassis: <a>' + vin +
    '</a></li></ul><div><strong>Lot</strong> #421</div></div><script>' + comments + '</script>';
  const hash = await sha256Hex(firstHtml);
  const x = { ...capture(), counterpartPin: { id: "another", digest: hash }, sellerType: "dealer",
    snapshot: { ...capture().snapshot, html: html.replace(">Ranger<", ">T6 Ranger<").replace("Private Party", "Dealer ($160 Dealer Fee)") } };
  const page = { id: "another", html: firstHtml, html_sha256: hash, platform: "bat", fetch_method: "direct", http_status: 200,
    listing_url: bat + "/", success: true, fetched_at: "2024-01-03T02:11:44Z",
    metadata: { mode: "free", extractor: "extract-auction-comments", vehicle_id: owner.id, auction_event_id: auction.id } };
  const v = { ...owner, model: "Ranger XLT", listing_title: title, listing_url: bat, discovery_url: bat,
    high_bid: 16000, auction_end_date: sold ? "2024-01-02" : "2024-01-03",
    sale_price: sold ? 16000 : null, sale_date: sold ? "2024-01-02" : null,
    auction_status: sold ? null : "ended", auction_outcome: sold ? "sold" : "reserve_not_met", sale_status: sold ? "sold" : "ended" };
  const e = { ...event, current_price: 16000, source_platform: "bat", source_listing_id: bat.slice(8), source_url: bat,
    event_status: sold ? "sold" : "ended", sale_outcome: sold ? "sold" : "bid_to", bid_count: 1, ended_at: time,
    sold_at: sold ? time : null, final_price: sold ? 16000 : null };
  const a = { ...auction, source: "bat", source_url: bat, lot_number: "421", source_listing_id: "421", auction_end_date: time,
    outcome: sold ? "sold" : "reserve_not_met", total_bids: 1, high_bid: 16000, winning_bid: sold ? 16000 : null };
  return { x, page, v, e, a, tables: { listing_page_snapshots: [page], vehicles: [v], vehicle_events: [e], auction_events: [a] } };
}

Deno.test("accept separate native IDs only with both pinned pages and both matching outcomes", async () => {
  for (const sold of [false, true]) {
    const { x, tables, page, v, e, a } = await directCounterpart(sold);
    const checked = await proveCabRepeat(reader(tables), x);
    if (checked.anchor?.listing_id !== a.source_listing_id || checked.anchor.event_id !== e.id ||
      checked.anchor.snapshot_id !== page.id || checked.declared !== "Dealer ($160 Dealer Fee)" ||
      checked.counterpartGallery !== null) throw Error("missing cross-venue evidence");
    await refuses(proveCabRepeat(reader(tables), { ...x, counterpartPin: undefined }));
    await refuses(proveCabRepeat(reader(tables), { ...x, priorPin: x.counterpartPin }));
    for (const change of [{ model: "other" }, { listing_title: "other" }, { created_by_user_id: "user" },
      { auction_end_date: "2024-01-05" }, { sale_price: 5500 }, { high_bid: 15500 }]) {
      await refuses(proveCabRepeat(reader({ ...tables, vehicles: [{ ...v, ...change }] }), x));
    }
    for (const change of [{ source_url: "other" }, { identity_check: "mismatch" }, { bid_count: 2 },
      { ended_at: closed.replace("34Z", "34.000001Z") }, { currency_code: "CAD" }, { metadata: { withdrawn_at: closed } }]) {
      await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [{ ...e, ...change }] }), x));
    }
    for (const change of [{ source_listing_id: "other" }, { lot_number: "420" }, { total_bids: 2 },
      { price_basis_conflict: true }, { winning_bid: 5500 }, { raw_data: { post_auction_sale: {} } }]) {
      await refuses(proveCabRepeat(reader({ ...tables, auction_events: [{ ...a, ...change }] }), x));
    }
    for (const change of [{ html: page.html + " " }, { success: false }, { listing_url: "elsewhere" },
      { fetched_at: fetched }, { fetch_method: "cache" }, { metadata: { ...page.metadata, vehicle_id: "different" } },
      { metadata: { ...page.metadata, vehicle_matched: "false" } }, { metadata: { ...page.metadata, vehicle_matched: false } }, { metadata: { ...page.metadata, auction_event_id: "zz" } }]) {
      await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, ...change }] }), x));
    }
    for (const body of [page.html.replace(vin, "TESTABCD223456789"), page.html.replace("1993 Ford", "1994 Ford"),
      page.html.replace("#421", "#420"), page.html.replace("canonical", "alternate"), page.html.replace("$16,000", "$16,001"),
      page.html.replace("date-localize", "placeholder"), page.html.replace("bat-bid-reserve", "unrelated")]) {
      const hash = await sha256Hex(body);
      await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, html: body, html_sha256: hash }] }),
        { ...x, counterpartPin: { ...x.counterpartPin, digest: hash } }));
    }
    for (const body of [x.snapshot.html.replace("T6 Ranger", "T6 Bronco"), x.snapshot.html.replace("$160", "$-1"),
      x.snapshot.html.replace(vin, vin.toLowerCase()), x.snapshot.html.replace("XLT", "XLS")]) {
      await refuses(proveCabRepeat(reader(tables), { ...x, snapshot: { ...x.snapshot, html: body } }));
    }
  }
});

Deno.test("a supported transmission suffix can be reconciled, an arbitrary extra title cannot", async () => {
  const { x, page, tables, v } = await directCounterpart(true);
  const name = "22k-Mile " + v.listing_title + " 6-Speed";
  const vehicle = { ...v, model: "Ranger XLT 6-Speed", listing_title: name };
  const body = page.html.replace(v.listing_title, name);
  const hash = await sha256Hex(body);
  const db = reader({ ...tables, vehicles: [vehicle], listing_page_snapshots: [{ ...page, html: body, html_sha256: hash }] });
  const input = { ...x, counterpartPin: { ...x.counterpartPin, digest: hash } };
  await refuses(proveCabRepeat(db, input));
  for (const speed of [5, 6]) {
    const req = proveCabRepeat(db, { ...input, snapshot: { ...x.snapshot,
      html: x.snapshot.html + "<dt>Transmission</dt><dd>Manual (" + speed + "-Speed)</dd>" } });
    if (speed === 5) await refuses(req); else await req;
  }
});

Deno.test("an earlier sale remains distinct from the later reserve miss on the same VIN", async () => {
  const at = "2026-07-07T18:14:00Z";
  const body = html.replaceAll(url, old) + '<dd class="seller"><a class="user" href="https://carsandbids.com/user/sam">sam</a></dd>' +
    '<div class="auction-bidbar"><div class="bid-bar ended"><ul class="bid-stats"><li>Reserve not met, bid to <span class="bid-value">$9,000</span></li>' +
    '<li class="num-bids"><span class="value">1</span></li><li class="time-ended">7/7/26</li></ul></div></div>' +
    '<p class="end-time">Ended July 7th at 2:14 PM EDT</p><div class="gallery-preview">' +
    '<img src="https://media.carsandbids.com/cdn-cgi/image/width=542,quality=70/h/photos/a/b.jpg?t=1"></div>All Photos (1)';
  const hash = await sha256Hex(body);
  const x = { ...capture(), counterpartPin: { id: "later", digest: hash } };
  const page = { id: "later", listing_url: old + "/", metadata: {}, fetch_method: "firecrawl", platform: "carsandbids",
    success: true, http_status: 200, fetched_at: fetched, html: body, html_sha256: hash };
  const v = { ...owner, model: x.model, listing_title: "1993 Ford Ranger XLT", sale_status: "not_sold",
    high_bid: 9000, sale_date: null, sale_price: null, auction_status: "ended", auction_outcome: "reserve_not_met", auction_end_date: at };
  const e = { ...event, ended_at: at, event_status: "ended", current_price: 9000, bid_count: 1, final_price: null,
    seller_identifier: "sam", extraction_source: "carsandbids_snapshot", extraction_method: "dom_parse",
    extractor_version: "extract-cars-and-bids-core:3" };
  const a = { ...auction, lot_number: prior.source_listing_id, outcome: "reserve_not_met", high_bid: 9000, winning_bid: null,
    total_bids: 1, seller_name: "sam", auction_end_date: at };
  const tables = { vehicles: [v], vehicle_events: [e], auction_events: [a], listing_page_snapshots: [page] };
  const proof = await proveCabRepeat(reader(tables), x);
  if (proof.anchor?.snapshot_id !== "later" || proof.counterpartGallery?.photos.length !== 1) throw Error("missing later sale evidence");
  for (const patch of [{ seller_identifier: "other" }, { event_status: "sold" }, { ended_at: closed }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [{ ...e, ...patch }] }), x));
  }
  for (const other of [body.replace(vin, "unknown"), body.replace("Reserve not met, bid to", "Sold for"),
    body.replace("$9,000", "$9,100"), body.replace("All Photos (1)", "All Photos (2)")]) {
    const sha = await sha256Hex(other);
    await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, html_sha256: sha, html: other }] }),
      { ...x, counterpartPin: { id: page.id, digest: sha } }));
  }
});

Deno.test("an earlier reserve miss needs the seller's direct citation, both labelled serials and identical galleries", async () => {
  const serial = "AB1234CD56789";
  const renamed = (s: string) => s.replaceAll("1993", "1979").replaceAll(vin, serial);
  const then = renamed(old);
  const title = "1979 Ford Ranger XLT";
  const at = "2026-02-11T19:14:00Z";
  const captured = "2026-03-10T09:00:00Z";
  const gallery = "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=70/h/photos/a/b.jpg";
  const original = renamed(html).replaceAll(renamed(url), then) +
    '<dd class="seller"><a class="user" href="https://carsandbids.com/user/fixture">fixture</a></dd>' +
    '<div class="auction-bidbar"><div class="bid-bar ended"><ul class="bid-stats"><li>Reserve not met, bid to <span class="bid-value">$9,000</span></li>' +
    '<li class="num-bids"><span class="value">1</span></li><li class="num-comments"><span class="value">0</span></li>' +
    '<li class="time-ended">2/11/26</li></ul></div></div><p class="end-time">Ended February 11th at 2:14 PM EST</p>' +
    '<div class="gallery-preview"><img src="' + gallery + '"></div>All Photos (1)' +
    '<div class="cnb-details-comments"><ul><li data-id="b1" id="comment-b1" class="comment ">' +
    '<div class="username"><a class="user" href="https://carsandbids.com/user/amy">amy</a>' +
    '<span class="time" title="February 11, 2026 @ 2:13 PM"></span></div>' +
    '<div class="placed-bid"><span class="bid-value">$9,000</span></div></li></ul></div>';
  const cited = renamed(html) + '<div class="detail-section detail-seller_notes"><h4>Seller Notes</h4><div class="detail-body"><ul>' +
    '<li>This Ranger was offered on Cars &amp; Bids in February 2026, with the prior listing shown ' +
    '<a rel="noopener noreferrer nofollow" class="ext-link" href="' + then + '" target="_blank">here</a>.</li></ul></div></div>';
  const frame = capture(), hash = await sha256Hex(original);
  const x = { ...frame, url: renamed(url), vin: serial, year: 1979, counterpartPin: { id: "cited", digest: hash },
    depth: { ...frame.depth, photos: [gallery] }, snapshot: { ...frame.snapshot, html: cited, listing_url: renamed(url) } };
  const page = { id: "cited", listing_url: then + "/", metadata: {}, fetch_method: "firecrawl", platform: "carsandbids",
    success: true, http_status: 200, fetched_at: captured, html: original, html_sha256: hash };
  const v = { ...owner, vin: serial, year: 1979, listing_url: then, discovery_url: then.toLowerCase(), is_for_sale: false,
    listing_title: title + " — Pickup", sale_status: "not_sold", high_bid: 9000, sale_date: null, sale_price: null,
    auction_status: "ended", auction_outcome: "reserve_not_met", auction_end_date: at };
  const e = { ...event, ended_at: at, event_status: "reserve_not_met", current_price: 9000, bid_count: 1, comment_count: 0,
    final_price: null, seller_identifier: "fixture", seller_external_identity_id: "seller", currency_code: "USD",
    extraction_source: "carsandbids_api", extraction_method: "api_v2_json", extractor_version: "cab-api-v2:1.1",
    sale_outcome: "bid_to", source_url: then, metadata: { title } };
  const a = { ...auction, lot_number: prior.source_listing_id, outcome: "reserve_not_met", high_bid: 9000, winning_bid: null,
    total_bids: 1, seller_name: "fixture", seller_type: "private", currency_code: "USD", auction_end_date: at, source_url: then };
  const tables = { vehicles: [v], vehicle_events: [e], auction_events: [a], listing_page_snapshots: [page] };
  const proof = await proveCabRepeat(reader(tables), x);
  if (!proof.counterpartGallery?.citedSerial || proof.anchor?.event_id !== e.id) throw Error("lost citation");
  for (const bad of [cited.replace(then, url), cited.replace("seller_notes", "comments"), cited.replace("February", "January"),
    cited.replace(serial, "OTHER00011122"), cited.replace("1979 Ford", "1981 Ford")]) {
    await refuses(proveCabRepeat(reader(tables), { ...x, snapshot: { ...x.snapshot, html: bad } }));
  }
  await refuses(proveCabRepeat(reader(tables), { ...x, counterpartPin: undefined }));
  await refuses(proveCabRepeat(reader(tables), { ...x, depth: { ...x.depth, photos: ["other"] } }));
  for (const patch of [{ seller_identifier: "other" }, { identity_check: "mismatch" }, { currency_code: "GBP" }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [{ ...e, ...patch }] }), x));
  }
  for (const bad of [original.replace(serial, "OTHER00011122"), original.replace("9,000", "8,000")]) {
    const sha = await sha256Hex(bad);
    await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, html: bad, html_sha256: sha }] }),
      { ...x, counterpartPin: { id: page.id, digest: sha } }));
  }
});

async function retainedOffer(ended = false) {
  const serial = "1TESTCAD1PA759341";
  const car = { year: 1993, make: "Ford", model: "Ranger", vin: serial };
  const id = ended ? "123456789512" : "123456789514";
  const pageId = "12340000-1234-1234-1234-" + id;
  const source = "https://www.ebay.com/itm/" + id;
  const start = ended ? "2026-03-01T10:00:00Z" : "2026-07-06T15:15:00Z";
  const end = ended ? "2026-03-31T12:00:00Z" : "2026-08-03T11:00:00Z";
  const at = ended ? "2026-03-02T00:00:00Z" : "2026-07-07T08:15:00Z";
  const amount = ended ? 24000 : 23000;
  const options = ["FIXED_PRICE", "BEST_OFFER"];
  const native = {
    itemId: "v1|" + id + "|0", legacyItemId: id, title: "1993 Ford Ranger XLT",
    itemWebUrl: "https://api.ebay.com/itm/1993-Ford-Ranger-XLT-/" + id,
    listingMarketplaceId: "EBAY_MOTORS_US", buyingOptions: options, itemCreationDate: start, itemEndDate: end,
    localizedAspects: [{ name: "VIN (Vehicle Identification Number)", value: serial }, { name: "Make", value: "Ford" },
      { name: "Year", value: "1993" }, { name: "Model", value: "Ranger" }],
    price: { currency: "USD", value: amount + ".00" },
  };
  const body = JSON.stringify(native);
  const pin = { snapshot_id: pageId, html_sha256: await sha256Hex(body) };
  const page = { id: pageId, success: true, http_status: 200, platform: "ebay_motors", fetch_method: "ebay_browse_getItem",
    metadata: { caller: "extract-ebay-motors", api: "buy/browse/v1/item", marketplace: "EBAY_MOTORS_US" },
    listing_url: source, fetched_at: at, html: body, html_sha256: pin.html_sha256 };
  const common = { vehicle_id: "owner", source_url: source };
  const raw = { snapshot_id: pageId, title: native.title, item_id: native.itemId, listing_vin: { vin: serial, modern: true },
    price: { kind: "buy_it_now", amount, currency: "USD" }, listing_posted_at: start, listing_ends_at: end };
  const obs = { ...common, id: "read" + id, observed_at: at, is_superseded: false, kind: "listing", source_identifier: id,
    extraction_method: "ebay_browse_api_v1", structured_data: car, extraction_metadata: { raw } };
  const e = { ...common, id: "event" + id, source_listing_id: id, source_platform: "ebay_motors", event_type: "listing",
    event_status: ended ? "ended" : "active", current_price: amount, currency_code: "USD", ended_at: ended ? end : null,
    metadata: { observation_id: obs.id, snapshot_id: pageId, price_kind: "buy_it_now", buying_options: options, currency: "USD",
      item_id: native.itemId, listing_vin: serial, listing_posted_at: start, listing_ends_at: end } };
  const v = { ...car, id: "owner", status: "discovered", listing_kind: "vehicle", is_public: true, is_for_sale: false,
    sale_status: "available", asking_price: amount, listing_url: source.replace("www.", "") };
  const frame = capture();
  const x = { ...frame, vin: serial, snapshot: { ...frame.snapshot, html: html.replace(vin, serial) },
    depth: { ...frame.depth, outcome: "reserve_not_met" as const }, pinnedUnsold: true, classifieds: [pin] };
  const tables = { vehicles: [v], vehicle_events: [e], auction_events: [], listing_page_snapshots: [page], vehicle_observations: [obs] };
  return { pin, e, page, v, obs, x, tables, native };
}

Deno.test("a retained reserve miss can sit beside one or two independently corroborated fixed asks", async () => {
  const { pin, e, page, obs, x, tables } = await retainedOffer();
  const before = await retainedOffer(true);
  const single = await proveCabRepeat(reader(tables), x);
  if (single.anchor || single.classifiedAnchors?.[0].event_id !== e.id) throw Error("missing fixed ask");
  const pair = { ...x, classifieds: [pin, before.pin] };
  const both = { vehicles: [before.v], vehicle_events: [e, before.e], auction_events: [],
    listing_page_snapshots: [page, before.page], vehicle_observations: [before.obs, obs] };
  const proof = await proveCabRepeat(reader(both), pair);
  if (proof.classifiedAnchors?.length !== 2 || proof.classifiedAnchors[0].observation_id !== before.obs.id ||
      proof.classifiedAnchors[1].snapshot_id !== page.id || proof.auctionId) throw Error("lost separate ads");
  await refuses(proveCabRepeat(reader(tables), { ...x, classifieds: undefined }));
  await refuses(proveCabRepeat(reader(tables), { ...x, pinnedUnsold: false }));
  await refuses(proveCabRepeat(reader(tables), { ...x, depth: { ...x.depth, outcome: "sold" } }));
  await refuses(proveCabRepeat(reader(both), x));
  await refuses(proveCabRepeat(reader(both), { ...x, classifieds: [pin, pin] }));
  await refuses(proveCabRepeat(reader({ ...both, auction_events: [auction] }), pair));
  await refuses(proveCabRepeat(reader({ ...both, vehicle_observations: [obs] }), pair));
  await refuses(proveCabRepeat(reader({ ...both, vehicle_events: [e, { ...before.e, event_status: "active" }] }), pair));
  await refuses(proveCabRepeat(reader({ ...both, vehicle_events: [e, before.e, event] }), pair));
});

Deno.test("the ad must be the same car and fixed ask in every witness, with no transfer or existing claim", async () => {
  const { pin, e, page, obs, v, x, tables, native } = await retainedOffer();
  for (const patch of [{ owner_shop_id: "shop" }, { created_by_user_id: "owner" }, { sale_price: 1 },
    { is_for_sale: true }, { asking_price: 22999 }, { model: "Escort" }, { high_bid: 10 }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicles: [{ ...v, ...patch }] }), x));
  }
  for (const patch of [{ currency_code: "CAD" }, { sold_at: closed }, { high_bid: 10 }, { duplicate_of_event_id: "other" },
    { event_type: "auction" }, { current_price: 25000 }, { metadata: { ...e.metadata, withdrawn_at: closed } }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicle_events: [{ ...e, ...patch }] }), x));
  }
  for (const patch of [{ is_superseded: true }, { observed_at: closed }, { vehicle_id: "elsewhere" },
    { structured_data: { ...obs.structured_data, vin } }, { extraction_metadata: {} }]) {
    await refuses(proveCabRepeat(reader({ ...tables, vehicle_observations: [{ ...obs, ...patch }] }), x));
  }
  for (const patch of [{ success: false }, { fetch_method: "direct" }, { html: page.html + " " },
    { listing_url: old }, { metadata: { ...page.metadata, redacted: true } }]) {
    await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, ...patch }] }), x));
  }
  for (const patch of [{ price: { currency: "CAD", value: "23000.00" } }, { itemId: "other" },
    { localizedAspects: native.localizedAspects.slice(1) }, { localizedAspects: [...native.localizedAspects, { name: "VIN", value: vin }] },
    { localizedAspects: [...native.localizedAspects, { name: "Model (as advertised)", value: "Escort" }] },
    { localizedAspects: [...native.localizedAspects, { name: "Vehicle Identification Number", value: vin }] },
    { localizedAspects: [...native.localizedAspects, { name: 7 }] },
    { itemWebUrl: native.itemWebUrl.replace("api.ebay.com", "elsewhere.example") }, { itemWebUrl: 12 },
    { price: { ...native.price, convertedFromValue: "24000" } }, { price: { ...native.price, value: "23e3" } },
    { buyingOptions: ["AUCTION"] }, { itemCreationDate: closed }, { currentBidPrice: { value: "50" } }]) {
    const body = JSON.stringify({ ...native, ...patch });
    const sha = await sha256Hex(body);
    await refuses(proveCabRepeat(reader({ ...tables, listing_page_snapshots: [{ ...page, html: body, html_sha256: sha }] }),
      { ...x, classifieds: [{ ...pin, html_sha256: sha }] }));
  }
});
