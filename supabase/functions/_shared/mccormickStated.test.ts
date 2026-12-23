import { landStatedFields, saleEndDate, statedChassisNumber, statedFields, statedInterior, statedMiles } from "./mccormickStated.ts";
function eq(a: unknown, b: unknown) { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); }

Deno.test("a sale's last day is read from every date form the archive prints", () => {
  for (const [text, day] of [["November 16-18, 2018", "2018-11-18"], ["February 21 - 23, 2014", "2014-02-23"], ["November 16 -18, 2018", "2018-11-18"],
    ["February 21st, 22nd & 23rd , 2014", "2014-02-23"], ["November 16th, 17th and 18th 2012", "2012-11-18"], ["February 22nd - 24th 2013", "2013-02-24"],
    ["February 30, 2014", null], ["Soon", null], [null, null]] as const) eq(saleEndDate(text), day);
});
Deno.test("interior colours keep their words and drop the non-answers", () => {
  eq(["BLACK", "RED/WHITE", "DRK BLUE", "Tan leather"].map(statedInterior), ["Black", "Red/White", "Drk Blue", "Tan leather"]);
  eq(["TBA", "SAME", "64000", "T6", "", undefined].map(statedInterior), [null, null, null, null, null, null]);
});
Deno.test("a short chassis number is taken only from before the 17-character standard", () => {
  eq(statedChassisNumber("138678K100001", 1968), "138678K100001");
  eq([statedChassisNumber("460TBA", 1970), statedChassisNumber("138678K100001", 1984), statedChassisNumber("138678K100001", null),
    statedChassisNumber("00000", 1950), statedChassisNumber(null, 1950)], [null, null, null, null, null]);
});
Deno.test("a bare mileage cell counts only when the seller says the same number in miles", () => {
  eq(statedMiles("50,932", "50,932 ORIGINAL \r MILES!"), 50932);
  eq(statedMiles("26000", "with only 26,000 miles on it"), 26000);
  eq([statedMiles("90880", "Runs great"), statedMiles("90880 km", "90880 miles"), statedMiles("TMU", "500 miles"),
    statedMiles("500", "500 miles since restoration"), statedMiles("500", "500 miles on rebuilt engine"), statedMiles("5,000", "15,000 miles")], [null, null, null, null, null, null]);
});

const detail = { source_id: "9", source_url: "https://www.classic-carauction.com/auction-cars?auctionid=9", year: 1968, vin: "138678K100001",
  description: "Only 41,000 miles.", raw_fields: { "Interior Color": "BLACK", Mileage: "41000", "Vin No.": "138678K100001" }, auction_dates_text: null };
const result = { ...detail, source_url: "https://www.classic-carauction.com/auction-results?auctionnbr=65&auctionid=9", vin: null, auction_dates_text: "November 16-18, 2018" };
function world(car: Record<string, unknown>, holder: string | null = null) {
  const wrote: any[] = [];
  const db = { from: () => { let other = false; const q: any = { select: () => q, eq: () => q, neq: () => { other = true; return q; }, limit: () => q,
    maybeSingle: () => Promise.resolve({ data: { id: "car", interior_color: null, vin: null, mileage: null, ...car } }),
    then: (ok: any) => Promise.resolve({ data: other && holder ? [{ id: holder }] : [] }).then(ok) }; return q; } };
  const write = (_: any, input: any) => { wrote.push(input); return Promise.resolve({ errors: [], gapFilled: [], observationId: "o" } as any); };
  return { wrote, land: (lots: any[]) => landStatedFields(db, "car", lots, { writer: "test", write }) };
}
Deno.test("mileage waits for a dated sale", () => {
  eq(statedFields([detail]).mileage, undefined); eq(statedFields([detail, result]).mileage, 41000);
});
Deno.test("a lot lands as one dated observation at the source's own trust", async () => {
  const w = world({ interior_color: "Red" }); await w.land([result, detail]);
  const [o] = w.wrote; eq(w.wrote.length, 1);
  eq(o.fields, { interior_color: "Black", vin: "138678K100001", mileage: 41000 }); eq(o.testimonyOnly, ["interior_color"]);
  eq(o.source, { platform: "mccormicks", url: detail.source_url, trustScore: 0.5, sourceIdentifier: "stated:auctionid:9" });
  eq(o.observedAt, "2018-11-18T00:00:00Z");
});
Deno.test("a chassis number another profile holds never reaches the update", async () => {
  const w = world({}, "other"); const r = await w.land([result, detail]);
  eq(w.wrote[0].fields.vin, undefined); eq(w.wrote[0].rawData.vin_held_by, "other"); eq(r.vin_held_by, "other");
  eq(w.wrote[0].evidenceOnly, { vin: "138678K100001" });
});
Deno.test("a full profile is left alone", async () => {
  const w = world({ interior_color: "Red", vin: "X", mileage: 5 }); await w.land([result, detail]); eq(w.wrote.length, 0);
});
Deno.test("a chassis number a deleted profile holds is withheld and filed for a decision; a dry run files nothing", async () => {
  const { fakeVehicleDb } = await import("./fakeVehicleDb.ts");
  for (const dryRun of [false, true]) {
    const db = fakeVehicleDb([{ id: "car" }, { id: "dead", vin: "138678K100001", status: null, deleted_at: "2026-03-10T00:00:00Z" }]);
    const wrote: any[] = [];
    const r = await landStatedFields(db.client as any, "car", [result, detail], { writer: "test", dryRun, write: async (_db: any, o: any) => { wrote.push(o); return { errors: [] } as any; } } as any);
    eq([r.vin_held_by, r.fields.vin], ["dead", undefined]);
    eq(db.revisions().map((x: any) => x.p_detail.reason), dryRun ? [] : ["vin_held_by_deleted_vehicle"]);
  }
});
