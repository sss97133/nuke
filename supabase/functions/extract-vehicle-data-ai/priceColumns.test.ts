// Run: deno test supabase/functions/extract-vehicle-data-ai/priceColumns.test.ts
// No source text is read. The vehicle write is tested through a stubbed client that records what it is asked
// to write and can answer with an error, with no row, or by throwing.
import { listingPriceColumns } from "./priceColumns.ts";
import { insertRefusal } from "./insertRefusal.ts";
import { writeVehicle, isOtherListing, LISTING_FIELDS } from "./vehicleWrite.ts";
import { htmlToText, pageTableVin } from "./pageFacts.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
  }
}
function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

// ---- the price rule ---------------------------------------------------------------------------------------

Deno.test("a price on the page goes to asking_price and never to sale_price", () => {
  equal(listingPriceColumns({ price: 27500 }), { asking_price: 27500, sale_price: null });
});

Deno.test("a sold_price the model reads off the page is ignored, with or without an ask beside it", () => {
  equal(listingPriceColumns({ price: 30000, sold_price: 28500 }), { asking_price: 30000, sale_price: null });
  equal(listingPriceColumns({ price: null, sold_price: 28500 }), { asking_price: null, sale_price: null });
});

Deno.test("only a finite number above zero is a price: zero, negatives, NaN and Infinity become null", () => {
  for (const value of [0, -1, -28500, NaN, Infinity, -Infinity]) {
    equal(listingPriceColumns({ price: value }), { asking_price: null, sale_price: null });
  }
});

Deno.test("a string price is rejected to null, never parsed", () => {
  for (const value of ["28,500", "28500", "$28,500", "28500.00", ""]) {
    equal(listingPriceColumns({ price: value }), { asking_price: null, sale_price: null });
  }
});

Deno.test("anything that is not a number is null: null, undefined, booleans, objects, arrays", () => {
  for (const value of [null, undefined, true, false, {}, [], [28500]]) {
    equal(listingPriceColumns({ price: value }), { asking_price: null, sale_price: null });
  }
  equal(listingPriceColumns({}), { asking_price: null, sale_price: null });
});

// ---- the refusal body -------------------------------------------------------------------------------------

// The guard's real refusal: SQLSTATE 23514 from guard_vehicle_sale_price (migration 20260927170000).
const GUARD_REFUSAL = {
  code: "23514",
  message: "vehicles.sale_price = 28500 refused for 4a040922-a6c7-4c61-9341-918066aa44ca: no sold status (sale_status = 'available', auction_outcome = NULL)",
  details: "A price alone is a bid, an ask or an estimate, never a sale (vehicle_sale_basis, 2026-09-27).",
  hint: "Write a quote to asking_price and a bid to high_bid / winning_bid.",
};

Deno.test("the refusal body carries the database's own message, code and hint, the extraction, and no row details", () => {
  const extracted = { year: 1978, make: "Chevrolet", price: 28500 };
  const refusal = insertRefusal(GUARD_REFUSAL, extracted, "https://example.test/listing/1");
  equal(refusal.status, 422);
  equal(refusal.body.success, false);
  equal(refusal.body.vehicle_id, null);
  equal(refusal.body.error, `Vehicle insert refused: ${GUARD_REFUSAL.message}`);
  equal(refusal.body.error_code, "23514");
  equal(refusal.body.error_hint, GUARD_REFUSAL.hint);
  equal(refusal.body.data, extracted);
  equal(refusal.body.url, "https://example.test/listing/1");
  equal("error_details" in refusal.body, false); // Postgres puts the offending row values in details
});

Deno.test("an integrity refusal is a 422, a database fault is a 500, a missing message still says why", () => {
  equal(insertRefusal({ code: "23505", message: 'duplicate key value violates unique constraint "vehicles_vin_key"' }, {}, "u").status, 422);
  const fault = insertRefusal({ code: "57014", message: "canceling statement due to statement timeout" }, {}, "u");
  equal(fault.status, 500);
  equal(fault.body.error, "Vehicle insert refused: canceling statement due to statement timeout");
  const silent = insertRefusal({}, {}, "u");
  equal(silent.status, 500);
  equal(silent.body.error, "Vehicle insert refused: the database gave no message");
  equal(silent.body.error_code, null);
});

Deno.test("a refusal is never read as a non-vehicle page by process-import-queue, so it is retried and then failed, not skipped", () => {
  // process-import-queue marks a row skipped when the error contains any of these.
  const skipMarkers = ["No vehicle data found", "could not find real vehicle data", "Missing required fields"];
  const error = String(insertRefusal(GUARD_REFUSAL, {}, "u").body.error);
  for (const marker of skipMarkers) assert(!error.includes(marker), `refusal text contains the skip marker ${JSON.stringify(marker)}`);
});

// ---- the vehicle write, against a stubbed client ----------------------------------------------------------

type DbError = { message?: string; code?: string; details?: string; hint?: string };
type Reply = { data?: unknown; error?: DbError | null };
type Call = { table: string; op: "select" | "insert" | "update"; filters: Record<string, unknown>; payload?: Record<string, unknown> };
interface Script {
  byVin?: { id: string } | null;
  byUrl?: { id: string } | null;
  byListing?: { id: string } | null;
  /** import_queue row for this listing_url. */
  queueRow?: { vehicle_id: string | null } | null;
  /** Insert answers 23505 and the vehicle exists only for lookups made after it. */
  holderAfterRefusal?: { id: string };
  /** Insert answers 23505 on the VIN and this vehicle holds it for lookups made after it. */
  vinHolderAfterRefusal?: { id: string };
  row?: Record<string, unknown> | null;
  insert?: Reply;
  update?: Reply;
  throwOnInsert?: boolean;
  throwOnUpdate?: boolean;
  /** The vehicles VIN guard refuses any update that sets a VIN another vehicle holds. */
  refuseVinHeldByOther?: boolean;
}

function stubClient(script: Script) {
  const calls: Call[] = [];
  function reply(call: Call): Promise<Reply> {
    if (call.op === "insert") {
      if (script.vinHolderAfterRefusal) {
        script.byVin = script.vinHolderAfterRefusal;
        return Promise.resolve({ data: null, error: { code: "23505", message: 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"' } });
      }
      if (script.holderAfterRefusal) {
        script.byListing = script.holderAfterRefusal;
        return Promise.resolve({ data: null, error: { code: "23505", message: 'duplicate key value violates unique constraint "idx_vehicles_listing_url_unique"' } });
      }
      if (script.throwOnInsert) throw new Error("connection reset by peer");
      return Promise.resolve(script.insert ?? { data: { id: "new-vehicle" }, error: null });
    }
    if (call.table === "import_queue") return Promise.resolve({ data: script.queueRow ?? null, error: null });
    if (call.op === "update") {
      if (script.throwOnUpdate) throw new Error("connection reset by peer");
      if (script.refuseVinHeldByOther && call.payload && "vin" in call.payload) {
        return Promise.resolve({ error: { code: "23505", message: "VIN or chassis identifier 1GCEK14T5XZ123456 already exists on vehicle 7b35e4a9-2253-4d76-a2d4-4438630fb3a8" } });
      }
      return Promise.resolve(script.update ?? { error: null });
    }
    if ("vin" in call.filters) return Promise.resolve({ data: script.byVin ?? null, error: null });
    if ("discovery_url" in call.filters) return Promise.resolve({ data: script.byUrl ?? null, error: null });
    if ("listing_url" in call.filters) return Promise.resolve({ data: script.byListing ?? null, error: null });
    if ("id" in call.filters) return Promise.resolve({ data: script.row ?? null, error: null });
    throw new Error(`unexpected query ${JSON.stringify(call)}`);
  }
  const client = {
    from(table: string) {
      const call: Call = { table, op: "select", filters: {} };
      // deno-lint-ignore no-explicit-any
      const builder: any = {
        select() { return builder; },
        eq(column: string, value: unknown) { call.filters[column] = value; return builder; },
        is() { return builder; },
        limit() { return builder; },
        insert(payload: Record<string, unknown>) { call.op = "insert"; call.payload = payload; return builder; },
        update(payload: Record<string, unknown>) { call.op = "update"; call.payload = payload; return builder; },
        maybeSingle() { calls.push(call); return reply(call); },
        then(resolve: (value: Reply) => unknown, reject: (reason: unknown) => unknown) {
          calls.push(call);
          return reply(call).then(resolve, reject);
        },
      };
      return builder;
    },
  };
  return { client, calls };
}

function stubLog() {
  const lines = { log: [] as string[], error: [] as string[] };
  return { lines, log: { log: (m: string) => { lines.log.push(m); }, error: (m: string) => { lines.error.push(m); } } };
}

function extraction(overrides: Record<string, unknown> = {}) {
  return {
    year: 1978, make: "Chevrolet", model: "C10", vin: null, mileage: 61000, price: 28500, sold_price: 31000,
    description: "Clean truck", exterior_color: "Blue", ...overrides,
  };
}
const URL_1 = "https://example.test/listing/1";
const inserts = (calls: Call[]) => calls.filter((c) => c.op === "insert");
const updates = (calls: Call[]) => calls.filter((c) => c.op === "update");

Deno.test("a refused vehicle insert returns an error response with the database's message, never success with no vehicle", async () => {
  const { client, calls } = stubClient({ insert: { data: null, error: GUARD_REFUSAL } });
  const { lines, log } = stubLog();
  const normalized = extraction();
  const result = await writeVehicle(client, { normalized, url: URL_1, sourceSlug: "hemmings" }, log);
  assert(!result.ok, "a refused insert must not be ok");
  equal(result.status, 422);
  equal(result.body.success, false);
  equal(result.body.vehicle_id, null);
  equal(result.body.error, `Vehicle insert refused: ${GUARD_REFUSAL.message}`);
  equal(result.body.error_code, "23514");
  equal(result.body.url, URL_1);
  assert((result.body.data as { sold_price?: number }).sold_price === 31000, "the extraction, sold_price included, rides back to the caller");
  equal(inserts(calls).length, 1);
  equal(lines.error.length, 1); // the function_logs line
  assert(lines.error[0].startsWith("[extract-vehicle-data-ai] Vehicle insert failed: vehicles.sale_price = 28500 refused for"), "the log line names the refusal");
  equal(lines.log.length, 0);
});

Deno.test("an insert that returns no row and no error is an error response too", async () => {
  const { client } = stubClient({ insert: { data: null, error: null } });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(!result.ok, "no row must not be ok");
  equal(result.status, 500);
  equal(result.body.success, false);
  equal(result.body.vehicle_id, null);
  assert(String(result.body.error).includes("no row and no error"), "the error says what happened");
  equal(lines.error.length, 1);
});

Deno.test("a client that throws during the write is an error response, not success with no vehicle", async () => {
  const { client } = stubClient({ throwOnInsert: true });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(!result.ok, "a throw must not be ok");
  equal(result.status, 500);
  equal(result.body.success, false);
  assert(String(result.body.error).includes("connection reset by peer"), "the error carries the thrown message");
  equal(lines.error.length, 1);
});

Deno.test("a database fault on insert is a 500, an integrity refusal is a 422", async () => {
  const fault = await writeVehicle(
    stubClient({ insert: { data: null, error: { code: "57014", message: "canceling statement due to statement timeout" } } }).client,
    { normalized: extraction(), url: URL_1 }, stubLog().log,
  );
  assert(!fault.ok, "a fault must not be ok");
  equal(fault.status, 500);
  const duplicate = await writeVehicle(
    stubClient({ insert: { data: null, error: { code: "23505", message: "duplicate key value violates unique constraint" } } }).client,
    { normalized: extraction(), url: URL_1 }, stubLog().log,
  );
  assert(!duplicate.ok, "a duplicate must not be ok");
  equal(duplicate.status, 422);
});

Deno.test("a new vehicle is created with the ask in asking_price and sale_price null, even when the model read a sold_price", async () => {
  const { client, calls } = stubClient({ insert: { data: { id: "veh-1" }, error: null } });
  const { lines, log } = stubLog();
  const normalized = extraction();
  const result = await writeVehicle(client, { normalized, url: URL_1, source: null, sourceSlug: "craigslist" }, log);
  assert(result.ok, "the insert succeeded");
  equal(result.vehicleId, "veh-1");
  equal(result.action, "created");
  const payload = inserts(calls)[0].payload!;
  equal(payload.asking_price, 28500);
  equal(payload.sale_price, null);
  equal(payload.source, "craigslist");
  equal(payload.discovery_source, "craigslist");
  equal(payload.extractor_version, "extract-vehicle-data-ai:1.9");
  equal(normalized.sold_price, 31000); // still in the extraction, so the observation keeps it for a later sale writer
  equal(lines.log, ["[extract-vehicle-data-ai] Created vehicle: veh-1"]);
  equal(lines.error.length, 0);
});

Deno.test("a string price is rejected to null in the written row", async () => {
  const { client, calls } = stubClient({});
  await writeVehicle(client, { normalized: extraction({ price: "28,500" }), url: URL_1 }, stubLog().log);
  const payload = inserts(calls)[0].payload!;
  equal(payload.asking_price, null);
  equal(payload.sale_price, null);
});

Deno.test("gap fill fills NULL columns, including asking_price, and never sale_price", async () => {
  const existingRow = {
    id: "veh-9", year: 1978, make: "Chevrolet", model: "C10", mileage: null, color: null, description: "kept",
    asking_price: null, sale_price: null, entry_type: "owner_claim",
  };
  const { client, calls } = stubClient({ byUrl: { id: "veh-9" }, row: existingRow });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(result.ok, "the vehicle exists");
  equal(result.vehicleId, "veh-9");
  equal(result.action, "gap_filled");
  equal(result.gapFillError, null);
  equal(inserts(calls).length, 0);
  const patch = updates(calls)[0].payload!;
  equal(patch.asking_price, 28500);
  equal(patch.mileage, 61000);
  equal("sale_price" in patch, false);
  equal("description" in patch, false); // an existing value is never overwritten
  equal("entry_type" in patch, false);
  assert(lines.log.length === 1 && lines.log[0].startsWith("[extract-vehicle-data-ai] Gap-filled "), "success logs Gap-filled");
  equal(lines.error.length, 0);
});

Deno.test("a gap-fill UPDATE that fails is logged as a failure, not as Gap-filled, and the vehicle id still comes back", async () => {
  const { client } = stubClient({
    byUrl: { id: "veh-9" }, row: { id: "veh-9", mileage: null, asking_price: null },
    update: { error: { code: "57014", message: "canceling statement due to statement timeout" } },
  });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(result.ok, "the vehicle exists, so the write is still ok");
  equal(result.vehicleId, "veh-9");
  equal(result.gapFillError, "canceling statement due to statement timeout");
  equal(result.filled, []);
  equal(lines.error, ["[extract-vehicle-data-ai] Gap-fill failed for veh-9: canceling statement due to statement timeout"]);
  assert(!lines.log.some((line) => line.includes("Gap-filled")), "a failed update is never logged as Gap-filled");
});

Deno.test("a gap-fill UPDATE that throws is logged as a failure too", async () => {
  const { client } = stubClient({ byUrl: { id: "veh-9" }, row: { id: "veh-9", mileage: null }, throwOnUpdate: true });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(result.ok, "the vehicle exists");
  equal(result.gapFillError, "connection reset by peer");
  equal(lines.error.length, 1);
  assert(!lines.log.some((line) => line.includes("Gap-filled")), "a thrown update is never logged as Gap-filled");
});

Deno.test("1.7: a vehicle holding this listing URL is found before a VIN held by another source's vehicle", async () => {
  const byVin = stubClient({ byVin: { id: "veh-vin" }, byUrl: { id: "veh-url" }, row: { id: "veh-url" } });
  const first = await writeVehicle(byVin.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(first.ok, "found");
  equal(first.vehicleId, "veh-url");
  equal(inserts(byVin.calls).length, 0);
  const byUrl = stubClient({ byUrl: { id: "veh-url" }, row: { id: "veh-url" } });
  const second = await writeVehicle(byUrl.client, { normalized: extraction(), url: URL_1 }, stubLog().log);
  assert(second.ok, "found");
  equal(second.vehicleId, "veh-url");
});

Deno.test("a link title glued on behind the URL is never stored, and the address as given is still looked up", async () => {
  const glued = `${URL_1} "1978 Chevrolet C10 (Real Deal)"`;
  const created = stubClient({ insert: { data: { id: "veh-new" }, error: null } });
  const first = await writeVehicle(created.client, { normalized: extraction(), url: glued }, stubLog().log);
  assert(first.ok, "created");
  equal(inserts(created.calls)[0].payload!.listing_url, URL_1);
  equal(inserts(created.calls)[0].payload!.discovery_url, URL_1);
  const asked = created.calls.map((c) => c.filters.listing_url).filter(Boolean);
  equal([...new Set(asked)], [URL_1, glued]);
  const clean = stubClient({ insert: { data: { id: "veh-new" }, error: null } });
  await writeVehicle(clean.client, { normalized: extraction(), url: URL_1 }, stubLog().log);
  equal([...new Set(clean.calls.map((c) => c.filters.listing_url).filter(Boolean))], [URL_1]);
});

Deno.test("a car stored under a glued URL and found by its VIN is this listing, not another one", () => {
  equal(isOtherListing({ listing_url: `${URL_1} "1978 Chevrolet C10"` }, URL_1), false);
  equal(isOtherListing({ listing_url: `${URL_1}-other "1978 Chevrolet C10"` }, URL_1), true);
});

Deno.test("with nothing to fill there is no update call and the log says Gap-filled 0", async () => {
  const full = { id: "veh-9", year: 1978, make: "Chevrolet", model: "C10", mileage: 61000, color: "Blue", description: "kept", asking_price: 28500,
    listing_url: URL_1, source: "hemmings", discovery_source: "hemmings", profile_origin: "ai_extraction", extractor_version: "x" };
  const { client, calls } = stubClient({ byUrl: { id: "veh-9" }, row: full });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1, sourceSlug: "hemmings" }, log);
  assert(result.ok, "ok");
  equal(updates(calls).length, 0);
  equal(lines.log, ["[extract-vehicle-data-ai] Gap-filled 0 NULL fields on existing vehicle: veh-9"]);
});

// ---- amounts by kind, sold pages, duplicate listing_url ---------------------------------------------------

import { listingStateColumns, listingStateRefresh } from "./priceColumns.ts";

const resolved = (o: Record<string, unknown>) => ({ state: "for_sale", asking_price: null, current_bid: null, sold_price: null, ...o });

Deno.test("a live auction's bid goes to high_bid and never to asking_price", () => {
  equal(listingStateColumns(resolved({ state: "auction_live", current_bid: 326000 })),
    { asking_price: null, sale_price: null, high_bid: 326000, sale_status: "auction_live" });
});

Deno.test("a sold page lands sold; the sold price is written only when the page stated one", () => {
  equal(listingStateColumns(resolved({ state: "sold" })), { asking_price: null, sale_price: null, high_bid: null, sale_status: "sold" });
  equal(listingStateColumns(resolved({ state: "auction_ended_sold", sold_price: 405825 })),
    { asking_price: null, sale_price: 405825, high_bid: null, sale_status: "sold", auction_outcome: "sold" });
  // a sold price without a sold state is never written (the state check in resolveListing drops it; this is the second lock)
  equal(listingStateColumns(resolved({ state: "for_sale", sold_price: 9000 })).sale_price, null);
});

Deno.test("an ended auction with no sale is recorded as ended, with its last bid", () => {
  equal(listingStateColumns(resolved({ state: "auction_ended_unsold", current_bid: 90000 })),
    { asking_price: null, sale_price: null, high_bid: 90000, sale_status: "ended", auction_outcome: "ended" });
});

Deno.test("a new vehicle from a live auction is written with the bid in high_bid and no asking_price", async () => {
  const { client, calls } = stubClient({});
  const normalized = extraction({ price: null, sold_price: null, listing_prices: resolved({ state: "auction_live", current_bid: 326000 }) });
  const result = await writeVehicle(client, { normalized, url: URL_1 }, stubLog().log);
  assert(result.ok, "created");
  const p = inserts(calls)[0].payload!;
  equal(p.asking_price, null);
  equal(p.high_bid, 326000);
  equal(p.sale_status, "auction_live");
  equal(p.extractor_version, "extract-vehicle-data-ai:1.9");
});

Deno.test("a new vehicle from a sold page is written sold, with the stated sale price", async () => {
  const { client, calls } = stubClient({});
  const normalized = extraction({ price: null, listing_prices: resolved({ state: "auction_ended_sold", sold_price: 405825 }) });
  await writeVehicle(client, { normalized, url: URL_1 }, stubLog().log);
  const p = inserts(calls)[0].payload!;
  equal([p.sale_status, p.auction_outcome, p.sale_price, p.asking_price], ["sold", "sold", 405825, null]);
});

Deno.test("a duplicate listing_url resolves to the vehicle that holds it: no insert, no second vehicle", async () => {
  const { client, calls } = stubClient({ byListing: { id: "veh-held" }, row: { id: "veh-held", mileage: null, extractor_version: "bat:1" } });
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, stubLog().log);
  assert(result.ok, "resolved");
  equal(result.vehicleId, "veh-held");
  equal(inserts(calls).length, 0);
});

Deno.test("an insert the unique index refuses (23505) looks again and resolves to the holder", async () => {
  const { client, calls } = stubClient({ holderAfterRefusal: { id: "veh-raced" }, row: { id: "veh-raced", mileage: 1 } });
  const { lines, log } = stubLog();
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, log);
  assert(result.ok, "resolved, not refused");
  equal(result.vehicleId, "veh-raced");
  equal(inserts(calls).length, 1);
  assert(lines.log.some((m) => m.includes("resolved to existing vehicle veh-raced")), "says it resolved");
});

Deno.test("a 23505 with no holder found is still a refusal", async () => {
  const { client } = stubClient({ insert: { data: null, error: { code: "23505", message: "duplicate key" } } });
  const result = await writeVehicle(client, { normalized: extraction(), url: URL_1 }, stubLog().log);
  assert(!result.ok, "refused");
});

Deno.test("re-extraction corrects the bid this extractor once wrote as an asking price", async () => {
  const row = { id: "veh-bid", extractor_version: "extract-vehicle-data-ai:1.3", asking_price: "12500", high_bid: null, sale_status: "available", sale_price: null };
  const { client, calls } = stubClient({ byUrl: { id: "veh-bid" }, row });
  const normalized = extraction({ price: null, listing_prices: resolved({ state: "auction_live", current_bid: 12500 }) });
  await writeVehicle(client, { normalized, url: URL_1 }, stubLog().log);
  const patch = updates(calls)[0].payload!;
  equal(patch.asking_price, null);
  equal(patch.high_bid, 12500);
  equal(patch.sale_status, "auction_live");
  equal(patch.extractor_version, "extract-vehicle-data-ai:1.9");
});

Deno.test("another source's row is gap-filled and nothing more: its prices and status are not refreshed", () => {
  const row = { id: "v", extractor_version: "extract-bat-core:4", asking_price: 5000, sale_status: "available" };
  equal(listingStateRefresh(row, listingStateColumns(resolved({ state: "sold", sold_price: 1 })), "extract-vehicle-data-ai:1.4"), {});
});

Deno.test("a recorded sale is never rewritten by a re-extraction", () => {
  const row = { id: "v", extractor_version: "extract-vehicle-data-ai:1.4", sale_status: "sold", sale_price: 30000, asking_price: null };
  equal(listingStateRefresh(row, listingStateColumns(resolved({ state: "auction_ended_sold", sold_price: 99999 })), "extract-vehicle-data-ai:1.4"), {});
});

Deno.test("an unchanged listing refreshes nothing", () => {
  const row = { id: "v", extractor_version: "extract-vehicle-data-ai:1.4", asking_price: "24750", sale_status: "available" };
  equal(listingStateRefresh(row, listingStateColumns(resolved({ asking_price: 24750 })), "extract-vehicle-data-ai:1.4"), {});
});

Deno.test("a vehicle that sold since it was listed moves to sold with its stated price", () => {
  const row = { id: "v", extractor_version: "extract-vehicle-data-ai:1.4", asking_price: 24750, sale_status: "available", sale_price: null };
  equal(listingStateRefresh(row, listingStateColumns(resolved({ state: "sold", sold_price: 23000 })), "extract-vehicle-data-ai:1.4"),
    { sale_status: "sold", sale_price: 23000, extractor_version: "extract-vehicle-data-ai:1.4" });
});

Deno.test("1.5: a bid copied into the legacy price column is cleared when the row is re-run", async () => {
  const row = { id: "veh-bid", extractor_version: "extract-vehicle-data-ai:1.3", price: 12500, asking_price: null, high_bid: 12500, sale_status: "auction_live", sale_price: null };
  const { client, calls } = stubClient({ byUrl: { id: "veh-bid" }, row });
  const normalized = extraction({ price: 12500, listing_prices: resolved({ state: "auction_live", current_bid: 12500 }) });
  await writeVehicle(client, { normalized, url: URL_1 }, stubLog().log);
  const patch = updates(calls)[0].payload!;
  equal("price" in patch && patch.price === null, true);
  equal(patch.extractor_version, "extract-vehicle-data-ai:1.9");
});

Deno.test("1.5: the legacy price is left alone when it is not the bid, when the page states an ask, on a sale, or on another source's row", () => {
  const live = listingStateColumns(resolved({ state: "auction_live", current_bid: 800000 }));
  const base = { id: "v", extractor_version: "extract-vehicle-data-ai:1.3", asking_price: null, high_bid: 800000, sale_price: null };
  equal(listingStateRefresh({ ...base, price: 750000 }, live, "extract-vehicle-data-ai:1.9").price, undefined);
  equal(listingStateRefresh({ ...base, price: 800000, asking_price: 800000 }, live, "extract-vehicle-data-ai:1.9").price, undefined);
  equal(listingStateRefresh({ ...base, price: 800000, sale_status: "sold" }, live, "extract-vehicle-data-ai:1.9").price, undefined);
  equal(listingStateRefresh({ ...base, price: 800000, extractor_version: "extract-bat-core:4" }, live, "extract-vehicle-data-ai:1.9"), {});
  const ask = listingStateColumns(resolved({ asking_price: 800000 }));
  equal(listingStateRefresh({ ...base, price: 800000, high_bid: null }, ask, "extract-vehicle-data-ai:1.9").price, undefined);
  equal(listingStateRefresh({ ...base, price: 800000 }, live, "extract-vehicle-data-ai:1.9").price, null);
});

Deno.test("1.6: a 1.5 row holding an ACC auction's schema.org offer as its ask is cleared on re-run, and the bid lands in high_bid", async () => {
  const row = { id: "veh-acc", extractor_version: "extract-vehicle-data-ai:1.5", asking_price: 94000, high_bid: 35000, sale_status: "available", sale_price: null, price: null };
  const { client, calls } = stubClient({ byUrl: { id: "veh-acc" }, row });
  const normalized = extraction({ price: null, listing_prices: resolved({ state: "auction_live", current_bid: 35000 }) });
  await writeVehicle(client, { normalized, url: URL_1, auctionOfferNotAsk: 94000 }, stubLog().log);
  const patch = updates(calls)[0].payload!;
  equal("asking_price" in patch && patch.asking_price === null, true);
});

Deno.test("1.6: a stored ask that is not the auction's offer, or a page with no such offer, is left alone", () => {
  const live = listingStateColumns(resolved({ state: "auction_live", current_bid: 35000 }));
  const row = { id: "v", extractor_version: "extract-vehicle-data-ai:1.5", asking_price: 50000, high_bid: 35000, sale_status: "auction_live" };
  equal(listingStateRefresh(row, live, "extract-vehicle-data-ai:1.9", { storedAskIsAuctionOffer: false }), {});
  equal(listingStateRefresh(row, live, "extract-vehicle-data-ai:1.9"), {});
  equal(listingStateRefresh({ ...row, extractor_version: "extract-bat-core:4" }, live, "extract-vehicle-data-ai:1.9", { storedAskIsAuctionOffer: true }), {});
});

Deno.test("1.7: with no URL match, the VIN still finds the vehicle; with neither, a new vehicle is created", async () => {
  const byVin = stubClient({ byVin: { id: "veh-vin" }, row: { id: "veh-vin" } });
  const r = await writeVehicle(byVin.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(r.ok, "found");
  equal(r.vehicleId, "veh-vin");
  const none = stubClient({});
  const c = await writeVehicle(none.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(c.ok, "created");
  equal(inserts(none.calls).length, 1);
});

Deno.test("1.7: the queue row's vehicle_id names the vehicle when neither URL column matches", async () => {
  const q = stubClient({ queueRow: { vehicle_id: "veh-queued" }, byVin: { id: "veh-vin" }, row: { id: "veh-queued" } });
  const r = await writeVehicle(q.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(r.ok, "found");
  equal(r.vehicleId, "veh-queued");
  equal(inserts(q.calls).length, 0);
});

Deno.test("1.7: a listing_url match beats the VIN (the ACC lot whose VIN sits on an older eBay vehicle)", async () => {
  const l = stubClient({ byListing: { id: "veh-acc" }, byVin: { id: "veh-ebay" }, row: { id: "veh-acc" } });
  const r = await writeVehicle(l.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(r.ok, "found");
  equal(r.vehicleId, "veh-acc");
});

Deno.test("1.8: a gap-fill refused because another vehicle holds the VIN is written again without the VIN", async () => {
  const t = stubClient({
    byListing: { id: "veh-acc" },
    row: { id: "veh-acc", vin: null, extractor_version: "extract-vehicle-data-ai:1.5", asking_price: 47500, high_bid: null, sale_status: "available" },
    refuseVinHeldByOther: true,
  });
  const r = await writeVehicle(t.client, {
    normalized: extraction({ vin: "1GCEK14T5XZ123456", listing_prices: { state: "auction_live", asking_price: null, current_bid: 4250, sold_price: null } }),
    url: URL_1,
  }, stubLog().log);
  assert(r.ok, "ok");
  equal(r.vehicleId, "veh-acc");
  equal(r.gapFillError, null);
  const ups = updates(t.calls);
  equal(ups.length, 2);
  assert("vin" in (ups[0].payload ?? {}), "first update carries the VIN");
  assert(!("vin" in (ups[1].payload ?? {})), "retry drops the VIN");
  equal((ups[1].payload ?? {}).high_bid, 4250);
  assert((ups[1].payload ?? {}).asking_price !== 47500, "the stored auction offer is not kept as the ask");
  assert(!r.filled.includes("vin"), "vin not reported filled");
});

Deno.test("1.8: a gap-fill refused for another reason is not retried", async () => {
  const t = stubClient({
    byListing: { id: "veh-acc" },
    row: { id: "veh-acc", vin: null },
    update: { error: { code: "23514", message: "new row violates check constraint" } },
  });
  const r = await writeVehicle(t.client, { normalized: extraction({ vin: "1GCEK14T5XZ123456" }), url: URL_1 }, stubLog().log);
  assert(r.ok, "ok");
  equal(updates(t.calls).length, 1);
  assert(r.gapFillError !== null, "error reported");
});

Deno.test("1.8: isOtherListing: a row naming a different listing page is another listing; same page or no page is not", () => {
  equal(isOtherListing({ listing_url: "https://ebay.com/itm/1" }, URL_1), true);
  equal(isOtherListing({ listing_url: "https://ebay.com/itm/1", discovery_url: URL_1 + "/" }, URL_1), false);
  equal(isOtherListing({ listing_url: null, discovery_url: null }, URL_1), false);
  equal(isOtherListing(null, URL_1), false);
});

Deno.test("1.8: a VIN holder that is another listing gets spec fields only, never this page's listing fields", async () => {
  const t = stubClient({
    byVin: { id: "veh-ebay" },
    row: {
      id: "veh-ebay", listing_url: "https://ebay.com/itm/880208120617", discovery_url: null, vin: "1GCEK14T5XZ123456",
      extractor_version: "extract-vehicle-data-ai:1.6", asking_price: null, high_bid: null, price: null, sale_status: "available",
      discovery_source: null, drivetrain: null, engine_type: null, trim: null, listing_title: null, source: "ebay_motors",
    },
  });
  const r = await writeVehicle(t.client, {
    normalized: extraction({
      vin: "1GCEK14T5XZ123456", drivetrain: "RWD", engine: "350 V8", trim: "Silverado", price: null, sold_price: null,
      listing_prices: { state: "auction_live", asking_price: null, current_bid: 28000, sold_price: null },
    }),
    url: URL_1, source: "allcollectorcars", sourceSlug: "allcollectorcars",
  }, stubLog().log);
  assert(r.ok, "ok");
  equal(r.vehicleId, "veh-ebay");
  assert(r.ok && r.otherListing === true, "reported as another listing");
  const payload = updates(t.calls)[0]?.payload ?? {};
  equal(payload.drivetrain, "RWD");
  equal(payload.engine_type, "350 V8");
  for (const k of LISTING_FIELDS) assert(!(k in payload), k + " must not be written to another listing's vehicle");
  equal(inserts(t.calls).length, 0);
});

Deno.test("1.8: the refused-insert fallback to a VIN holder that is another listing also writes spec fields only", async () => {
  const t = stubClient({
    vinHolderAfterRefusal: { id: "veh-mecum" },
    row: { id: "veh-mecum", listing_url: "https://www.mecum.com/lots/1/x/", high_bid: null, asking_price: null, drivetrain: null, extractor_version: "extract-vehicle-data-ai:1.6" },
  });
  const r = await writeVehicle(t.client, {
    normalized: extraction({ vin: "1GCEK14T5XZ123456", drivetrain: "RWD", listing_prices: { state: "auction_live", asking_price: null, current_bid: 9250, sold_price: null } }),
    url: URL_1,
  }, stubLog().log);
  assert(r.ok, "ok");
  equal(r.vehicleId, "veh-mecum");
  equal(inserts(t.calls).length, 1);
  const payload = updates(t.calls)[0]?.payload ?? {};
  equal(payload.drivetrain, "RWD");
  for (const k of LISTING_FIELDS) assert(!(k in payload), k + " must not be written to another listing's vehicle");
});

// ---- 1.9 (2026-12-16) ------------------------------------------------------------------------------------------

Deno.test("1.9: pageTableVin reads the VIN row of an ACC spec table, whose label is only the vin.svg icon", () => {
  const fx = (n: string) => htmlToText(Deno.readTextFileSync(new URL("./fixtures/" + n, import.meta.url)));
  equal(pageTableVin(fx("acc-auction-el-camino.html")), "136809Z336324");
  equal(pageTableVin(fx("acc-sold-riviera.html")), "1G4AZ5744BE410997");
  equal(pageTableVin("vin: 50DA52957M\nPaint Color: Red"), "50DA52957M");
  equal(pageTableVin("Chassis No.: 963K-42586"), "963K42586");
  equal(pageTableVin("Paint Color: Red"), null);
  equal(pageTableVin("vin: N/A"), null);
  equal(pageTableVin("vin: 50DA52957M\nvin: 963K42586"), null);
});

Deno.test("1.9: a new lot whose model gave no VIN resolves by the page's spec-table VIN to the holder (ACC 795a7cfc -> eBay 771a72a8)", async () => {
  const t = stubClient({
    byVin: { id: "veh-ebay-771a72a8" },
    row: { id: "veh-ebay-771a72a8", listing_url: "https://ebay.com/itm/267819551876", vin: "50DA52957M", drivetrain: null, high_bid: null, asking_price: null },
  });
  const normalized = extraction({ vin: null, drivetrain: "RWD", listing_prices: { state: "auction_live", asking_price: null, current_bid: 23000, sold_price: null } });
  const r = await writeVehicle(t.client, { normalized, url: URL_1, pageVin: "50DA52957M" }, stubLog().log);
  assert(r.ok, "ok");
  equal(r.vehicleId, "veh-ebay-771a72a8");
  equal(inserts(t.calls).length, 0);
  equal(normalized.vin, "50DA52957M");
  assert(r.ok && r.otherListing === true, "the holder is another listing");
  const payload = updates(t.calls)[0]?.payload ?? {};
  equal(payload.drivetrain, "RWD");
  for (const k of LISTING_FIELDS) assert(!(k in payload), k + " must not be written to the holder");
});

Deno.test("1.9: a classic chassis number under 11 characters the model did return also finds its holder", async () => {
  const t = stubClient({ byVin: { id: "veh-mecum-ca821f92" }, row: { id: "veh-mecum-ca821f92", listing_url: "https://www.mecum.com/lots/1181449/1963-pontiac-grand-prix/", vin: "963K42586" } });
  const r = await writeVehicle(t.client, { normalized: extraction({ vin: "963K42586" }), url: URL_1 }, stubLog().log);
  assert(r.ok, "ok");
  equal(r.vehicleId, "veh-mecum-ca821f92");
  equal(inserts(t.calls).length, 0);
});

Deno.test("1.9: with no holder, the page's spec-table VIN is stored on the new vehicle instead of null", async () => {
  const t = stubClient({});
  const r = await writeVehicle(t.client, { normalized: extraction({ vin: null }), url: URL_1, pageVin: "G8KC148313" }, stubLog().log);
  assert(r.ok, "ok");
  equal(inserts(t.calls)[0]?.payload?.vin, "G8KC148313");
});

Deno.test("1.9: a VIN the model returned is not replaced by the page's", async () => {
  const t = stubClient({});
  const normalized = extraction({ vin: "1GCEK14T5XZ123456" });
  await writeVehicle(t.client, { normalized, url: URL_1, pageVin: "G8KC148313" }, stubLog().log);
  equal(inserts(t.calls)[0]?.payload?.vin, "1GCEK14T5XZ123456");
});

Deno.test("1.9: a sold row gets no ask or bid from a later relist on the same URL (ACC Riviera d5477b67)", async () => {
  const t = stubClient({
    byListing: { id: "d5477b67" },
    row: {
      id: "d5477b67", listing_url: URL_1, discovery_url: URL_1, vin: "1G4AZ5744BE410997", extractor_version: "extract-vehicle-data-ai:1.6",
      sale_status: "sold", auction_outcome: "sold", sale_price: 9660, asking_price: null, high_bid: null, price: null, drivetrain: null,
    },
  });
  const r = await writeVehicle(t.client, {
    normalized: extraction({ vin: "1G4AZ5744BE410997", drivetrain: "FWD", price: 12900, listing_prices: { state: "for_sale", asking_price: 12900, current_bid: null, sold_price: null } }),
    url: URL_1,
  }, stubLog().log);
  assert(r.ok, "ok");
  assert(r.ok && r.recordedSale === true, "reported as a recorded sale");
  const payload = updates(t.calls)[0]?.payload ?? {};
  for (const k of ["asking_price", "high_bid", "price", "sale_status", "auction_outcome", "sale_price"]) assert(!(k in payload), k + " must not be written on a sold row");
  equal(payload.drivetrain, "FWD");
});

Deno.test("1.9: a sold row gets no bid from a relisted auction either", async () => {
  const t = stubClient({
    byListing: { id: "sold" },
    row: { id: "sold", listing_url: URL_1, extractor_version: "extract-vehicle-data-ai:1.6", sale_status: "sold", sale_price: 9660, asking_price: null, high_bid: null },
  });
  await writeVehicle(t.client, { normalized: extraction({ listing_prices: { state: "auction_live", asking_price: null, current_bid: 5000, sold_price: null } }), url: URL_1 }, stubLog().log);
  const payload = updates(t.calls)[0]?.payload ?? {};
  for (const k of ["asking_price", "high_bid", "sale_status"]) assert(!(k in payload), k + " must not be written on a sold row");
});

Deno.test("1.9: a current bid with an unverified state is a live auction: sale_status auction_live", () => {
  equal(listingStateColumns(resolved({ state: "unknown", current_bid: 4250 })).sale_status, "auction_live");
  equal(listingStateColumns(resolved({ state: "unknown" })).sale_status, undefined);
  equal(listingStateColumns(resolved({ state: "for_sale", asking_price: 12900 })).sale_status, undefined);
});
