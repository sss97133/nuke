import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type BonhamsLot, chassisForVin, chassisLine, landStatedCar, statedCar, statedLot } from "./statedLot.ts";

const lot = (over: Partial<BonhamsLot> = {}): BonhamsLot => ({
  id: "100-1", url: "https://www.bonhams.com/auction/100/lot/1/a-car/", title: "1968 Test Coupe", year: 1968, sale_date: "2015-03-01T00:00:00Z",
  text: "1968 Test Coupe\nChassis no. AB12/3456\n\n3,781cc DOHC Inline 6-Cylinder Engine (see text)\n4-Speed Manual Transmission", ...over,
});

Deno.test("the entry's own chassis line is read as printed", () => {
  assertEquals(chassisLine("A car\nRegistration no. XYZ 1\nChassis no. SAJDDALW3CB483350\nEngine no. 77"), "SAJDDALW3CB483350");
  assertEquals(chassisLine("Frame no. 40123\nmore"), "40123");
  assertEquals(chassisLine("VIN. WDDAJ76F95M000428\n"), "WDDAJ76F95M000428");
  assertEquals(chassisLine("Chassis no. AB1234\nChassis no. AB 1234"), "AB 1234");
});
Deno.test("a sentence, a placeholder, a quoted number and two numbers name no chassis", () => {
  for (const t of ["Chassis no. to be advised", "Chassis no. 'CM7/59'", "Chassis no. 64337 (see below)", "Chassis no. Frame no. AI 87",
    "Chassis no. 4564\nChassis no. 4551", "Chassis no. 4564 is one of twelve", "The car, chassis no. 4564, was sold", "", null]) assertEquals(chassisLine(t), null, String(t));
});
Deno.test("only a number the vin column accepts goes there", () => {
  assertEquals(chassisForVin("AB12/3456", 1968), "AB123456");
  assertEquals(chassisForVin("SAJDDALW3CB483350", 1990), "SAJDDALW3CB483350");
  for (const [v, y] of [["1141", 1932], ["GDX3", 1965], ["UNABLE", 1950], ["111111", 1950], ["SCFCDAM2S0SBL70121", 1995], ["AB123456", 1985], ["AB123456", null], [null, 1950]] as const) {
    assertEquals(chassisForVin(v, y), null, String(v));
  }
});
Deno.test("a lot's block fills the columns", () => {
  assertEquals(statedLot(lot()), { fields: { vin: "AB123456", engine_type: "3,781cc DOHC Inline 6-Cylinder Engine", transmission: "4-Speed Manual Transmission" }, printed: "AB12/3456" });
});
Deno.test("the lot's address must agree where it gives a number", () => {
  const url = (n: string) => `https://www.bonhams.com/auction/100/lot/1/1968-test-coupe-chassis-no-${n}/`;
  assertEquals(statedLot(lot({ url: url("ab123456") })).fields.vin, "AB123456");
  assertEquals(statedLot(lot({ url: url("zz999999") })).fields.vin, undefined);
});
Deno.test("a sale folder states nothing about a car", () => {
  assertEquals(statedLot(lot({ title: "Bentley Continental S3 sale folder 9 x 11 1/2 inches,", year: null, text: "Bentley Continental S3 sale folder\nincludes folders + chassis specification folder." })).fields, {});
});
Deno.test("an undated lot gives no mileage", () => {
  const text = "1968 Test Coupe\n12,500 miles recorded";
  assertEquals(statedLot(lot({ text })).fields.mileage, 12500);
  assertEquals(statedLot(lot({ text, sale_date: null })).fields.mileage, undefined);
});
Deno.test("the newest lot speaks, and two chassis numbers stop everything", () => {
  assertEquals(statedCar([lot(), lot({ id: "200-9", sale_date: "2020-01-01" })])?.lot.id, "200-9");
  const c = statedCar([lot(), lot({ id: "200-9", text: "Chassis no. ZZ999999" })]);
  assertEquals([c?.conflict, c?.fields], [true, {}]);
});

// deno-lint-ignore no-explicit-any
function fakeDb(car: any, holder: string | null) {
  const q = (data: unknown) => { const r = { data, error: null }; const p: any = { eq: () => p, neq: () => p, or: () => p, limit: () => Promise.resolve(r), maybeSingle: () => Promise.resolve(r) }; return p; }; // deno-lint-ignore-line no-explicit-any
  return { from: () => ({ select: (c: string) => c === "id" ? q(holder ? [{ id: holder }] : []) : q(car) }) };
}
const blank = { id: "v", vin: null, engine_type: null, transmission: null, mileage: null };
// deno-lint-ignore no-explicit-any
const recorder = (out: any[]) => (_: unknown, i: any) => { out.push(i); return Promise.resolve({ gapFilled: Object.keys(i.fields), duplicate: false, errors: [] } as any); };

Deno.test("a number another car holds is kept as testimony, and the rest still lands", async () => {
  // deno-lint-ignore no-explicit-any
  const out: any[] = [];
  const r = await landStatedCar(fakeDb(blank, "other"), "v", [lot()], { writer: "t", write: recorder(out) });
  assertEquals([r.vin_held_by, "vin" in out[0].fields, out[0].rawData.vin, out[0].source.sourceIdentifier], ["other", false, "AB123456", "stated:100-1"]);
  assertEquals(out[0].evidenceOnly, { vin: "AB123456" });
});
Deno.test("a filled column is not refilled, a full car and a dry run write nothing", async () => {
  // deno-lint-ignore no-explicit-any
  const out: any[] = [];
  await landStatedCar(fakeDb({ ...blank, transmission: "automatic" }, null), "v", [lot()], { writer: "t", write: recorder(out) });
  assertEquals(out[0].testimonyOnly, ["transmission"]);
  await landStatedCar(fakeDb({ id: "v", vin: "X", engine_type: "X", transmission: "X", mileage: 1 }, null), "v", [lot()], { writer: "t", write: recorder(out) });
  await landStatedCar(fakeDb(blank, null), "v", [lot()], { writer: "t", write: recorder(out), dryRun: true });
  assertEquals(out.length, 1);
});
