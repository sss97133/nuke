import { assertEquals as eq } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { recordCabMileageClaim } from "./cabObservation.ts";

/** An in-memory stand-in that keeps what is written and lets any table be read, so a write to the car would show. */
function claimStore() {
  const writes: { table: string; value: any }[] = [];
  const client = { from(table: string) {
    let written: any = null; const where: Record<string, unknown> = {};
    const kept = () => writes.find((w) => w.table === table && w.value.content_hash === where.content_hash);
    const b: any = {
      select: () => b, eq: (k: string, v: unknown) => { where[k] = v; return b; },
      maybeSingle: () => b,
      then: (done: any) => done({ error: null, data: table === "observation_sources" ? { id: "s", base_trust_score: 0.8, supported_observations: ["listing", "specification"] }
        : Array.isArray(written) ? written.map((_, i) => ({ id: `e${i}` })) : written || kept() ? { id: "record-1" } : null }),
    };
    for (const op of ["insert", "upsert", "update", "delete"]) b[op] = (value: any) => { written = value; writes.push({ table, value }); return b; };
    return b;
  } };
  return { client, writes };
}
const claimPage = { vehicleId: "car-1", listingUrl: "https://carsandbids.com/auctions/AbC12345/x", listingId: "AbC12345",
  capturedAt: "2026-05-01T00:00:00Z", snapshotId: "page-1", mileageText: "70,100 Miles Shown — TMU" };

Deno.test("claim only: one record and its two evidence rows, and nothing on the car", async () => {
  const { client, writes } = claimStore();
  const first = await recordCabMileageClaim(client, claimPage);
  eq([first.claim, first.mileage, first.duplicate], ["shown, TMU", 70100, false]);
  eq(writes.map((w) => w.table).sort(), ["field_evidence", "vehicle_observations"]);
  const record = writes.find((w) => w.table === "vehicle_observations")!.value;
  eq([record.structured_data, record.kind, record.observed_at, record.source_snapshot_id, record.citation_excerpt],
    [{ mileage: 70100, mileage_claim: "shown, TMU" }, "specification", claimPage.capturedAt, "page-1", claimPage.mileageText]);
  eq(writes.find((w) => w.table === "field_evidence")!.value.map((e: any) => [e.field_name, e.proposed_value, e.source_type]),
    [["mileage", "70100", "cars-and-bids"], ["mileage_claim", "shown, TMU", "cars-and-bids"]]);

  eq((await recordCabMileageClaim(client, claimPage)).duplicate, true);
  eq(writes.filter((w) => w.table === "vehicle_observations").length, 1);
});

Deno.test("claim only: no qualifier writes nothing, and a claim without a number keeps the number unknown", async () => {
  for (const mileageText of ["70,100 Miles", "6,700 Miles on Build", "", undefined]) {
    const { client, writes } = claimStore();
    eq((await recordCabMileageClaim(client, { ...claimPage, mileageText })).claim, null); eq(writes, []);
  }
  const { client, writes } = claimStore();
  eq((await recordCabMileageClaim(client, { ...claimPage, mileageText: "9X,XXX Miles Shown - TMU" })).mileage, null);
  eq(writes.find((w) => w.table === "vehicle_observations")!.value.structured_data, { mileage_claim: "shown, TMU" });
});
