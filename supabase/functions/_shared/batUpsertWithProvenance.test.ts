// deno test --allow-read=supabase/migrations supabase/functions/_shared/batUpsertWithProvenance.test.ts
//
// Contract: every extraction_metadata receipt the Tetris write layer files carries a validation_status that
// extraction_metadata_validation_status_check accepts. The layer filed "confirmed" on a confirmation. The CHECK refused it
// (23514), supabase-js returned that error instead of throwing, and no confirmation receipt landed: 414,417 rejected
// inserts in the 24 hours to 2026-10-28 22:59Z (Postgres logs), from every extractor that writes through
// _shared/observationWriter.ts and from extract-bat-core. The allowed list is read from the migration that creates the
// table, so the test follows the table and not a copy of it.
//
// The second contract is the confirmation throttle: a value re-read unchanged leaves one 'valid' receipt per 7 days for
// each (vehicle, field, source). Gap fills, conflicts and any changed value file at once.
//
// The third contract is the lot read: a batch asks for a lot's receipts once, and for its open conflicts once when it
// has any. The rows it writes equal those of the version it replaced (fixtures/batUpsertWithProvenance.before.ts), except
// that a conflict already open (same vehicle, listing URL, field and both values) is not filed a second time.
import * as before from "./fixtures/batUpsertWithProvenance.before.ts";
import { writeObservation } from "./observationWriter.ts";
import {
  batchUpsertWithProvenance,
  upsertFieldWithProvenance,
  type ProvenanceMetadata,
} from "./batUpsertWithProvenance.ts";

const MIGRATION = new URL("../../migrations/20251202_extraction_provenance_system.sql", import.meta.url);

function equal(actual: unknown, expected: unknown, label = "") {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${label} expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

/** The CHECK's value list, from the migration that creates extraction_metadata. */
function allowedStatuses(): string[] {
  const sql = Deno.readTextFileSync(MIGRATION).replace(/--[^\n]*/g, "");
  const m = sql.match(/validation_status\s+TEXT[^;]*?CHECK\s*\(\s*validation_status\s+IN\s*\(([^)]*)\)\s*\)/i);
  if (!m) throw new Error("validation_status CHECK not found in 20251202_extraction_provenance_system.sql");
  return [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1]);
}

type Row = Record<string, unknown>;

/** How a read answers: normally, with PostgREST's returned error, or by throwing (a dropped connection). */
type ReadMode = "ok" | "error" | "throw";
type Failing = { extraction_metadata?: ReadMode; bat_quarantine?: ReadMode; listOnly?: boolean };

/** The most rows PostgREST returns, whatever limit the request asks for. */
const REST_ROW_LIMIT = 1000;

/**
 * The slice of supabase-js the layer uses, with its filters, order and row limit applied. extraction_metadata enforces
 * the CHECK the way PostgREST reports it: the error comes back in the result, nothing is thrown, and no row is stored.
 * `requests` lists every request as "read <table>", "read1 <table>" (maybeSingle) or "insert <table>".
 */
function fakeClient(allowed: string[], fail: Failing = {}, vehicle: Row | null = null) {
  const stored: Row[] = [];
  const refused: Row[] = [];
  const quarantined: Row[] = [];
  const requests: string[] = [];
  const tables: Record<string, Row[]> = { extraction_metadata: stored, bat_quarantine: quarantined, vehicles: vehicle ? [vehicle] : [] };
  const client = {
    rpc: () => Promise.resolve({ data: null, error: null }),
    from(table: string) {
      const rows = tables[table] ?? [];
      const tests: ((r: Row) => boolean)[] = [];
      let sort: { column: string; ascending: boolean; nullsFirst: boolean } | null = null;
      let limit = REST_ROW_LIMIT;
      const read = (single: boolean) => {
        requests.push(`${single ? "read1" : "read"} ${table}`);
        const mode = fail.listOnly && single ? "ok" : fail[table as "extraction_metadata" | "bat_quarantine"] ?? "ok";
        if (mode === "throw") return Promise.reject(new Error("connection closed"));
        if (mode === "error") return Promise.resolve({ data: null, error: { code: "57014", message: "canceling statement due to statement timeout" } });
        let hit = rows.filter((r) => tests.every((t) => t(r)));
        if (sort) {
          const { column, ascending, nullsFirst } = sort;
          const at = (r: Row) => r[column] == null ? (ascending === nullsFirst ? -Infinity : Infinity) : Date.parse(String(r[column]));
          hit = hit.slice().sort((x, y) => ascending ? at(x) - at(y) : at(y) - at(x));
        }
        hit = hit.slice(0, Math.min(limit, REST_ROW_LIMIT));
        return Promise.resolve({ data: single ? hit[0] ?? null : hit, error: null });
      };
      // deno-lint-ignore no-explicit-any
      const query: any = {
        select: () => query,
        eq: (column: string, value: unknown) => { tests.push((r) => r[column] === value); return query; },
        in: (column: string, values: unknown[]) => { tests.push((r) => values.includes(r[column])); return query; },
        not: (column: string, _is: string, value: unknown) => { tests.push((r) => r[column] !== value); return query; },
        // Postgres puts nulls first under DESC unless the request says otherwise.
        order: (column: string, o: { ascending: boolean; nullsFirst?: boolean }) => { sort = { column, ascending: o.ascending, nullsFirst: o.nullsFirst ?? !o.ascending }; return query; },
        limit: (n: number) => { limit = n; return query; },
        maybeSingle: () => read(true),
        // deno-lint-ignore no-explicit-any
        then: (ok: any, bad: any) => read(false).then(ok, bad),
        insert: (row: Row) => {
          requests.push(`insert ${table}`);
          if (table === "extraction_metadata" && row.validation_status != null && !allowed.includes(String(row.validation_status))) {
            refused.push(row);
            return Promise.resolve({
              error: {
                code: "23514",
                message: 'new row for relation "extraction_metadata" violates check constraint "extraction_metadata_validation_status_check"',
              },
            });
          }
          // existing_value and proposed_value are text columns: a number comes back as its text.
          const text = (v: unknown) => v == null ? null : String(v);
          rows.push(table === "bat_quarantine"
            ? { resolved: false, created_at: new Date().toISOString(), ...row, existing_value: text(row.existing_value), proposed_value: text(row.proposed_value) }
            : row);
          return Promise.resolve({ error: null });
        },
      };
      return query;
    },
  };
  return { client, stored, refused, quarantined, requests };
}

const VEHICLE = "00000000-0000-4000-8000-000000000001";
const URL_ = "https://bringatrailer.com/listing/1995-porsche-911-carrera-1/";
const meta: ProvenanceMetadata = {
  extraction_version: "observation-writer:1.0.0",
  extraction_method: "html_match",
  source_url: URL_,
  confidence_score: 0.85,
  source_signal: "bat",
};
const ctx = (supabase: unknown) => ({ supabase, vehicleId: VEHICLE, listingUrl: URL_, extractionVersion: meta.extraction_version });
const summary = (rows: Row[]) => rows.map((r) => [r.field_name, r.field_value, r.validation_status]);

const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;
/** Make a stored receipt look `ms` old, as it would after that long: the layer reads extracted_at back. */
const age = (row: Row, ms: number) => { row.extracted_at = new Date(Date.now() - ms).toISOString(); };

Deno.test("the CHECK in the creating migration is five statuses, and confirmed is not one of them", () => {
  equal(allowedStatuses().slice().sort(), ["conflicting", "invalid", "low_confidence", "unvalidated", "valid"]);
});

Deno.test("the table takes each allowed status and refuses confirmed with 23514", async () => {
  const allowed = allowedStatuses();
  const { client, stored, refused } = fakeClient(allowed);
  for (const status of allowed) {
    const r = await client.from("extraction_metadata").insert({ validation_status: status });
    equal(r.error, null, status);
  }
  equal(stored.map((r) => r.validation_status), allowed);
  const bad = await client.from("extraction_metadata").insert({ validation_status: "confirmed" });
  equal((bad.error as { code: string }).code, "23514");
  equal(refused.length, 1);
});

Deno.test("a gap fill files an unvalidated receipt", async () => {
  const { client, stored, refused } = fakeClient(allowedStatuses());
  const r = await upsertFieldWithProvenance(ctx(client), "make", "Porsche", null, meta);
  equal(r.action, "gap_fill");
  equal(refused.length, 0);
  equal(summary(stored), [["make", "Porsche", "unvalidated"]]);
});

Deno.test("a confirmation files a valid receipt (it filed confirmed, which the CHECK refused, and nothing landed)", async () => {
  const { client, stored, refused } = fakeClient(allowedStatuses());
  const r = await upsertFieldWithProvenance(ctx(client), "make", "Porsche", "porsche", meta);
  equal(r.action, "confirmation");
  equal(refused.length, 0);
  equal(summary(stored), [["make", "Porsche", "valid"]]);
});

Deno.test("a conflict quarantines the proposed value and files a conflicting receipt", async () => {
  const { client, stored, refused, quarantined } = fakeClient(allowedStatuses());
  const r = await upsertFieldWithProvenance(ctx(client), "make", "Porsche", "Ford", meta);
  equal(r.action, "conflict");
  equal(refused.length, 0);
  equal(summary(stored), [["make", "Porsche", "conflicting"]]);
  equal(quarantined.length, 1);
});

Deno.test("a batch of gap fills, confirmations and a conflict lands every receipt and none is refused", async () => {
  const allowed = allowedStatuses();
  const { client, stored, refused } = fakeClient(allowed);
  const { updatePayload, stats } = await batchUpsertWithProvenance(
    client,
    VEHICLE,
    URL_,
    meta.extraction_version,
    { make: "Porsche", model: "911", year: 1995, color: null, transmission: "Manual" },
    { make: "porsche", model: "911S", year: "1995", color: "Red", transmission: "manual" },
    {},
    meta,
  );
  equal(stats, { gap_fills: 1, confirmations: 3, conflicts: 1, skipped: 0 });
  equal(updatePayload.color, "Red");
  equal(refused.length, 0);
  equal(stored.length, 5);
  for (const row of stored) {
    if (!allowed.includes(String(row.validation_status))) throw new Error(`status ${row.validation_status} is outside the CHECK`);
  }
  equal(stored.map((r) => r.validation_status).sort(), ["conflicting", "unvalidated", "valid", "valid", "valid"]);
});

Deno.test("a second confirmation within 7 days files nothing", async () => {
  const { client, stored, refused } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  equal(summary(stored), [["model", "911", "valid"]]);
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta); // at once
  age(stored[0], 6 * DAY + 23 * HOUR); // one hour short of the window
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  equal(summary(stored), [["model", "911", "valid"]]);
  equal(refused.length, 0);
});

Deno.test("after 7 days a confirmation files once, then the window starts again", async () => {
  const { client, stored, refused } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  age(stored[0], 7 * DAY); // the window has run out
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  equal(summary(stored), [["model", "911", "valid"], ["model", "911", "valid"]]);
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta); // inside the new window
  equal(stored.length, 2);
  equal(refused.length, 0);
});

Deno.test("a confirmation after a gap fill waits for the gap fill's receipt to be 7 days old", async () => {
  const { client, stored } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "make", "Porsche", null, meta); // gap fill, unvalidated
  await upsertFieldWithProvenance(ctx(client), "make", "Porsche", "Porsche", meta); // a minute later
  equal(summary(stored), [["make", "Porsche", "unvalidated"]]);
  age(stored[0], 8 * DAY);
  await upsertFieldWithProvenance(ctx(client), "make", "Porsche", "Porsche", meta);
  equal(summary(stored), [["make", "Porsche", "unvalidated"], ["make", "Porsche", "valid"]]);
});

Deno.test("a changed value files at once, inside the window", async () => {
  const { client, stored } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  await upsertFieldWithProvenance(ctx(client), "model", "912", "912", meta); // the stored value moved to 912
  equal(summary(stored), [["model", "911", "valid"], ["model", "912", "valid"]]);
});

Deno.test("gap fills and conflicts are not throttled by a recent confirmation", async () => {
  const { client, stored, quarantined } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta); // confirmation, valid
  await upsertFieldWithProvenance(ctx(client), "model", "912", "911", meta); // the source now says 912: conflict
  await upsertFieldWithProvenance(ctx(client), "color", "Red", null, meta); // gap fill on another field
  equal(summary(stored), [["model", "911", "valid"], ["model", "912", "conflicting"], ["color", "Red", "unvalidated"]]);
  equal(quarantined.length, 1);
  // a conflict that repeats the same value keeps the dedupe it always had: no second row, however old the receipt
  age(stored[0], 31 * DAY);
  age(stored[1], 30 * DAY); // the conflict is still the latest receipt for the key
  await upsertFieldWithProvenance(ctx(client), "model", "912", "911", meta);
  equal(stored.filter((r) => r.validation_status === "conflicting").length, 1);
});

Deno.test("the window is per source: another listing URL files its own confirmation", async () => {
  const { client, stored } = fakeClient(allowedStatuses());
  await upsertFieldWithProvenance(ctx(client), "model", "911", "911", meta);
  const other = { supabase: client, vehicleId: VEHICLE, listingUrl: "https://example.com/listing/2", extractionVersion: meta.extraction_version };
  await upsertFieldWithProvenance(other, "model", "911", "911", { ...meta, source_url: other.listingUrl });
  equal(stored.map((r) => r.source_url), [URL_, other.listingUrl]);
});

// ─── The lot read, against the version it replaced ───────────────────────────────────────────────────────────────────

/** One lot per house: what the vehicle row holds and what the page says, with a gap fill, confirmations and conflicts. */
const LOTS: Record<string, { url: string; method: string; existing: Row; proposed: Row }> = {
  bonhams: {
    url: "https://www.bonhams.com/auction/25838/lot/324/1971-oldsmobile-442-w30-coupe/",
    method: "typesense_api",
    existing: { make: "Oldsmobile", model: "442", year: 1971, color: null, sale_price: 50000, sale_date: "2020-01-16", transmission: "Automatic" },
    proposed: { make: "Oldsmobile", model: "442 W30 Coupe", year: 1971, color: "Red", sale_price: "50000", sale_date: "2020-01-17", transmission: null },
  },
  bat: {
    url: URL_,
    method: "html_match",
    existing: { make: "Porsche", model: "911", year: 1995, bat_bids: 12, bat_views: 4100, mileage: null, interior_color: "Black" },
    proposed: { make: "porsche", model: "911", year: "1995", bat_bids: 14, bat_views: 4300, mileage: 61000, interior_color: " " },
  },
  "barrett-jackson": {
    url: "https://www.barrett-jackson.com/scottsdale-2026/docket/vehicle/1969-chevrolet-camaro-z28-1",
    method: "json_ld_parse",
    existing: { make: "Chevrolet", model: "Camaro", year: 1969, engine_size: "302ci V8", transmission: "4-Speed Manual", color: null },
    proposed: { make: "Chevrolet", model: "Camaro Z/28", year: 1969, engine_size: "302ci V8", transmission: "Manual", color: "Hugger Orange" },
  },
};
type Lot = typeof LOTS[string];
type Batch = typeof batchUpsertWithProvenance;
type Fake = ReturnType<typeof fakeClient>;

const run = (batch: Batch, client: unknown, lot: Lot, proposed: Row = lot.proposed) =>
  batch(client, VEHICLE, lot.url, meta.extraction_version, lot.existing, proposed, {}, { ...meta, source_url: lot.url, extraction_method: lot.method });

/** Every written column except the write clock. */
const unclocked = (rows: Row[]) => rows.map(({ extracted_at: _e, created_at: _c, ...row }) => row);
const reads = (f: Fake, table: string) => f.requests.filter((r) => r.endsWith(` ${table}`) && r.startsWith("read"));
const nonEmpty = (row: Row) => Object.values(row).filter((v) => v != null && String(v).trim() !== "").length;
const conflicts = (lot: Lot) => run(before.batchUpsertWithProvenance, fakeClient(allowedStatuses()).client, lot).then((r) => r.stats.conflicts);

/** The same lot through both versions, from the same stored rows. */
async function both(lot: Lot, seed: (f: Fake) => void | Promise<void> = () => {}, fail: Failing = {}, proposed: Row = lot.proposed) {
  const outcome = async (batch: Batch) => {
    const f = fakeClient(allowedStatuses(), fail);
    await seed(f);
    const had = { stored: f.stored.length, quarantined: f.quarantined.length };
    f.requests.length = 0;
    const result = await run(batch, f.client, lot, proposed);
    return { f, result, receipts: unclocked(f.stored.slice(had.stored)), filed: unclocked(f.quarantined.slice(had.quarantined)) };
  };
  return { old: await outcome(before.batchUpsertWithProvenance), now: await outcome(batchUpsertWithProvenance) };
}

/** Run with console.warn captured: a fallback says so, and a normal run says nothing. */
async function warnings(work: () => Promise<void>): Promise<string[]> {
  const real = console.warn;
  const said: string[] = [];
  console.warn = (...a: unknown[]) => { said.push(a.join(" ")); };
  try { await work(); } finally { console.warn = real; }
  return said;
}

const receipt = (lot: Lot, field: string, value: string, daysAgo: number | null): Row => ({
  vehicle_id: VEHICLE, source_url: lot.url, field_name: field, field_value: value, validation_status: "unvalidated",
  extracted_at: daysAgo === null ? null : new Date(Date.now() - daysAgo * DAY).toISOString(),
});

for (const [house, lot] of Object.entries(LOTS)) {
  Deno.test(`${house}: no receipts yet, the rows equal the old version's, from one receipt read and one conflict read`, async () => {
    const said = await warnings(async () => {
      const { old, now } = await both(lot);
      equal(now.result, old.result);
      equal(now.receipts, old.receipts);
      equal(now.filed, old.filed);
      equal(now.receipts.length, nonEmpty(lot.proposed));
      equal(old.f.requests.filter((r) => r.startsWith("read")).length, nonEmpty(lot.proposed), "old reads");
      equal(reads(now.f, "extraction_metadata"), ["read extraction_metadata"]);
      equal(reads(now.f, "bat_quarantine"), ["read bat_quarantine"]);
    });
    equal(said, []);
  });

  Deno.test(`${house}: receipts of every age, the rows equal the old version's`, async () => {
    const seed = (f: Fake) => {
      const [a, b, c, d] = Object.entries(lot.proposed).filter(([, v]) => v != null && String(v).trim() !== "").map(([k, v]) => [k, String(v)]);
      f.stored.push(
        receipt(lot, a[0], a[1], 8), // same value, past the confirmation window
        receipt(lot, b[0], "an older value", 1), receipt(lot, b[0], b[1], 3), // the value went away and came back
        receipt(lot, c[0], c[1], null), receipt(lot, c[0], "dated", 40), // a receipt with no clock sorts last
        receipt(lot, d[0], d[1], null), // only a receipt with no clock
        { ...receipt(lot, a[0], a[1], 0), source_url: "https://example.com/other" }, // another source's receipt
      );
    };
    const { old, now } = await both(lot, seed);
    equal(now.result, old.result);
    equal(now.receipts, old.receipts);
    equal(now.filed, old.filed);
    equal(reads(now.f, "extraction_metadata").length, 1);
  });

  Deno.test(`${house}: a repeated conflict is not filed again, and nothing else differs`, async () => {
    const seed = async (f: Fake) => { await run(before.batchUpsertWithProvenance, f.client, lot); };
    const { old, now } = await both(lot, seed);
    equal(now.result, old.result); // still reported as a conflict to the caller
    equal(now.receipts, old.receipts);
    equal(old.filed.length, await conflicts(lot));
    equal(now.filed, []);
  });

  Deno.test(`${house}: a changed conflict is filed, on either side, and only the changed one`, async () => {
    const seed = async (f: Fake) => { await run(before.batchUpsertWithProvenance, f.client, lot); };
    const changed = { ...lot.proposed, model: "a different model" };
    const { old, now } = await both(lot, seed, {}, changed);
    equal(now.receipts, old.receipts);
    equal(now.filed, old.filed.filter((r) => r.field_name === "model"));
    equal(now.filed.map((r) => r.proposed_value), ["a different model"]);

    // the vehicle's own value moved
    const f = fakeClient(allowedStatuses());
    await run(batchUpsertWithProvenance, f.client, lot);
    const n = f.quarantined.length;
    await run(batchUpsertWithProvenance, f.client, { ...lot, existing: { ...lot.existing, make: "Another make" } });
    equal(f.quarantined.slice(n).map((r) => [r.field_name, r.existing_value]), [["make", "Another make"]]);
  });

  Deno.test(`${house}: a conflict that was resolved, or is open for another listing URL, is filed again`, async () => {
    for (const change of [{ resolved: true }, { listing_url: "https://example.com/other" }]) {
      const seed = async (f: Fake) => {
        await run(before.batchUpsertWithProvenance, f.client, lot);
        for (const row of f.quarantined) Object.assign(row, change);
      };
      const { old, now } = await both(lot, seed);
      equal(now.filed, old.filed);
    }
  });

  for (const mode of ["error", "throw"] as const) {
    Deno.test(`${house}: every receipt read fails (${mode}), the rows equal the old version's`, async () => {
      const said = await warnings(async () => {
        const { old, now } = await both(lot, (f) => { f.stored.push(receipt(lot, "make", String(lot.proposed.make), 1)); }, { extraction_metadata: mode });
        equal(now.result, old.result);
        equal(now.receipts, old.receipts);
        equal(now.filed, old.filed);
        // A thrown read writes no receipt. A returned error was never looked at: the receipt is written, then as now.
        equal(now.receipts.length, mode === "throw" ? 0 : nonEmpty(lot.proposed));
      });
      equal(said.filter((w) => w.includes("lot receipt read failed")).length, 1);
    });

    Deno.test(`${house}: only the lot read fails (${mode}), each field is read on its own and the rows are equal`, async () => {
      await warnings(async () => {
        const { old, now } = await both(lot, (f) => { f.stored.push(receipt(lot, "make", String(lot.proposed.make), 1)); }, { extraction_metadata: mode, listOnly: true });
        equal(now.receipts, old.receipts);
        equal(now.receipts.length, nonEmpty(lot.proposed) - 1); // make is on file
        equal(reads(now.f, "extraction_metadata").length, 1 + nonEmpty(lot.proposed));
      });
    });

    Deno.test(`${house}: a failed conflict read (${mode}) files every conflict, as before`, async () => {
      await warnings(async () => {
        const seed = async (f: Fake) => { await run(before.batchUpsertWithProvenance, f.client, lot); };
        const { old, now } = await both(lot, seed, { bat_quarantine: mode });
        equal(now.receipts, old.receipts);
        equal(now.filed, old.filed);
        equal(now.filed.length, await conflicts(lot));
      });
    });
  }

  Deno.test(`${house}: more receipts than the REST row limit, a field past the page is still found`, async () => {
    const seed = (f: Fake) => {
      // 1,200 newer receipts for model fill the page; make's and year's only receipts are older than all of them.
      for (let i = 0; i < 1200; i++) f.stored.push(receipt(lot, "model", `model ${i}`, 1 + i / 10_000));
      f.stored.push(receipt(lot, "make", String(lot.proposed.make), 3), receipt(lot, "year", String(lot.proposed.year), 9));
    };
    const { old, now } = await both(lot, seed);
    equal(now.result, old.result);
    equal(now.receipts, old.receipts);
    equal(now.filed, old.filed);
    equal(now.receipts.some((r) => r.field_name === "make"), false); // on file, inside the window
    equal(now.receipts.some((r) => r.field_name === "year"), true); // on file, past the window
    equal(reads(now.f, "extraction_metadata").length, nonEmpty(lot.proposed)); // the lot read, then all but model
  });

  Deno.test(`${house}: a full page of open conflicts, one past it is filed once more and then found`, async () => {
    const f = fakeClient(allowedStatuses());
    await run(batchUpsertWithProvenance, f.client, lot);
    const n = f.quarantined.length;
    for (const row of f.quarantined) row.created_at = new Date(Date.now() - 9 * DAY).toISOString();
    const model = f.quarantined[0];
    for (let i = 0; i < 1200; i++) f.quarantined.push({ ...model, proposed_value: `v${i}`, created_at: new Date(Date.now() - DAY).toISOString() });
    await run(batchUpsertWithProvenance, f.client, lot);
    equal(f.quarantined.length, 2 * n + 1200);
    await run(batchUpsertWithProvenance, f.client, lot);
    equal(f.quarantined.length, 2 * n + 1200);
  });

  Deno.test(`${house}: through writeObservation, one receipt read and one conflict read, no fallback`, async () => {
    const f = fakeClient(allowedStatuses(), {}, { id: VEHICLE, ...lot.existing });
    const said = await warnings(async () => {
      await writeObservation(f.client, {
        writer: `extract-${house}`, vehicleId: VEHICLE, fields: lot.proposed, extractionMethod: lot.method,
        source: { platform: house, url: lot.url, trustScore: 0.85 }, observationKind: "listing",
        // deno-lint-ignore no-explicit-any
      } as any);
    });
    equal(reads(f, "extraction_metadata"), ["read extraction_metadata"]);
    equal(reads(f, "bat_quarantine"), ["read bat_quarantine"]);
    equal(f.stored.length, nonEmpty(lot.proposed));
    equal(said.filter((w) => w.includes("[tetris]")), []);
  });
}

Deno.test("a lot with no conflict makes no conflict read, and one with nothing to file makes no read at all", async () => {
  const lot = LOTS.bat;
  const f = fakeClient(allowedStatuses());
  await run(batchUpsertWithProvenance, f.client, lot, { make: "Porsche", mileage: 61000 });
  equal(f.requests, ["read extraction_metadata", "insert extraction_metadata", "insert extraction_metadata"]);
  f.requests.length = 0;
  await run(batchUpsertWithProvenance, f.client, lot, { make: null, model: " " });
  equal(f.requests, []);
});
