// The auction writers' own landing functions, first and second capture: a VIN only a deleted vehicle has never puts the lot on
// that vehicle, a merged one answers with its keeper, and a lot whose own vehicle is deleted is refused and filed.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "./fakeVehicleDb.ts";

// Mecum's and Barrett-Jackson's entry files start a server on import.
const serve = Deno.serve;
(Deno as any).serve = () => ({});
const mecum = await import("../extract-mecum/index.ts");
const bj = await import("../extract-barrett-jackson/index.ts");
const { landLot } = await import("../extract-joopiter/index.ts");
(Deno as any).serve = serve;

const VIN = "1ABCD12E3FG100001", LIVE = "11111111-1111-4111-8111-111111111111", DEAD = "22222222-2222-4222-8222-222222222222";
const gone = { status: "inactive", deleted_at: "2026-03-10T00:00:00Z" };
const car = { year: 1993, make: "Chevrolet", model: "Corvette", vin: VIN };
const lotFields = {
  title: "1993 Chevrolet Corvette", ...car, engine: null, transmission: null, exterior_color: "Red", interior_color: null, mileage: 41000,
  description: null, lot_number: "S12", auction_name: null, sale_price: 21000, status: "sold", image_urls: [],
};
const settle = () => new Promise((r) => setTimeout(r, 30)); // Mecum and Barrett-Jackson do not wait for the observation

const writers: Record<string, { url: string; land: (client: any) => Promise<string | null | undefined> }> = {
  "extract-mecum": {
    url: "https://www.mecum.com/lots/1234567/1993-chevrolet-corvette/",
    async land(client) {
      const v = { ...lotFields, url: this.url, series: null, trim: null, engine_configuration: null, body_style: null, mileage_source: null, highlights: null, auction_date: "2026-05-15",
        auction_day_start: null, lot_statuses: [], collection_name: null, high_estimate: null, low_estimate: null, extraction_method: "next_data" };
      const r = await mecum.saveVehicle(client, v as any);
      await settle();
      return r.vehicleId;
    },
  },
  "extract-barrett-jackson": {
    url: "https://www.barrett-jackson.com/palm-beach-2026/docket/vehicle/1993-chevrolet-corvette-123456",
    async land(client) {
      const v = { ...lotFields, url: this.url, series_code: null, trim_package: null, body_style_facet: null, style: null, cylinders: null, event_date: "2026-04-17", extraction_method: "embedded_json" };
      const r = await bj.saveVehicle(client, v as any);
      await settle();
      return r.vehicleId;
    },
  },
  "extract-joopiter": {
    url: "https://www.joopiter.com/auctions/1/lots/2",
    async land(client) {
      const lot = { url: this.url, name: "1993 Chevrolet Corvette", lotNumber: 2, ...car, mileage: 41000, exteriorColor: "Red", images: [], bids: [], lotStatus: "CLOSED_SOLD", house: null, ownershipHistory: [], serviceHistory: [], sourceRef: {}, closeDate: "2026-12-09T01:03:07Z", openDate: null, odometer: null };
      const r = await landLot(client, lot as any, { runId: "run", auctionName: null, dryRun: false, now: new Date("2026-12-23"), snapshotId: null, consignorId: null, obsRegistered: true });
      if (r.action === "refused") throw new Error(r.note);
      return r.vehicle_id;
    },
  },
};

for (const [name, w] of Object.entries(writers)) {
  const vinEvidence = (db: any) => db.writes.filter((x: any) => x.table === "field_evidence").flatMap((x: any) => x.values).filter((e: any) => e.field_name === "vin").map((e: any) => [e.vehicle_id, e.proposed_value]);

  Deno.test(`${name}: the VIN is on a deleted vehicle, so the lot makes its own car without it; the second capture finds that car`, async () => {
    const db = fakeVehicleDb([{ id: DEAD, ...car, ...gone }]);
    const first = (await w.land(db.client))!;
    const made = db.vehicles.find((v) => v.id === first)!;
    assertEquals([db.vehicles.length, first === DEAD, made.vin, made.make], [2, false, undefined, "Chevrolet"]);
    assertEquals(vinEvidence(db), [[first, VIN]]);
    const filed = { reason: "vin_held_by_deleted_vehicle", vin: VIN, vin_held_by_vehicle_id: DEAD };
    assertEquals(db.revisions().map((r) => [r.p_url, r.p_raised_by, r.p_vehicle_id, r.p_detail]), [[w.url, name, first, filed]]);

    made.color = null; // a field for the second capture to fill
    assertEquals(await w.land(db.client), first);
    assertEquals([db.vehicles.length, made.vin, made.color], [2, undefined, "Red"]);
    assertEquals(db.revisions().map((r) => r.p_detail), [filed, filed]);
    assertEquals(db.touching(DEAD), []);
  });

  Deno.test(`${name}: a merged row with the VIN answers with its live keeper`, async () => {
    const db = fakeVehicleDb([{ id: DEAD, ...car, status: "merged", merged_into_vehicle_id: LIVE }, { id: LIVE, ...car, vin: null, status: "active" }], { terminals: { [DEAD]: LIVE } });
    assertEquals([await w.land(db.client), db.vehicles.length, db.touching(DEAD), db.revisions()], [LIVE, 2, [], []]);
  });

  Deno.test(`${name}: the lot's own vehicle is deleted, so nothing is written and the lot is filed`, async () => {
    const db = fakeVehicleDb([{ id: DEAD, ...car, ...gone, discovery_url: w.url }]);
    await assertRejects(() => w.land(db.client), Error, name === "extract-barrett-jackson" ? "identity refused" : "is deleted");
    assertEquals([db.writes, db.refused], [[], []]);
    assertEquals(db.revisions().map((r) => [r.p_raised_by, r.p_vehicle_id, r.p_detail.reason]), [[name, DEAD, "lot_on_deleted_vehicle"]]);
  });

  Deno.test(`${name}: a live car with the VIN stands in for the lot's deleted vehicle`, async () => {
    const db = fakeVehicleDb([{ id: DEAD, ...car, vin: null, ...gone, discovery_url: w.url }, { id: LIVE, ...car, status: null }]);
    assertEquals([await w.land(db.client), db.vehicles.length, db.touching(DEAD), db.revisions()], [LIVE, 2, [], []]);
  });

  Deno.test(`${name}: a failed vehicle read stops the lot instead of making a second car`, async () => {
    const db = fakeVehicleDb([{ id: LIVE, ...car, status: "active" }], { failRead: "timeout" });
    await assertRejects(() => w.land(db.client));
    assertEquals(db.writes, []);
  });
}
