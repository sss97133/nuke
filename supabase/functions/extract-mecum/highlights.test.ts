import { highlightPhrases, highlightsFromDescription, lotSpecs, parseLotHighlights } from "./highlights.ts";

const none = { engine: null, displacement: null, horsepower: null, transmission: null, mileage: null };
const same = (line: string, want: Partial<typeof none> | Record<string, unknown>) => {
  const got = JSON.stringify(parseLotHighlights(line)), exp = JSON.stringify({ ...none, ...want });
  if (got !== exp) throw new Error(`${line}\n got ${got}\nwant ${exp}`);
};

Deno.test("highlights: engine, power, gearbox and mileage from whole phrases", () => {
  same("5.0L, 18,060 Miles", { engine: "5.0L", displacement: "5.0L", mileage: 18060 });
  same("427/390 HP, 4-Speed", { engine: "427 CI", displacement: "427ci", horsepower: 390, transmission: "4-Speed" });
  same("6.2/455 HP V-8, Automatic", { engine: "6.2L V-8", displacement: "6.2L", horsepower: 455, transmission: "Automatic" });
  same("6.2L/650 HP, 7-Speed", { engine: "6.2L", displacement: "6.2L", horsepower: 650, transmission: "7-Speed" });
  same("Silverado Package, 350 CI V-8, Automatic", { engine: "350 CI V-8", displacement: "350ci", transmission: "Automatic" });
  same("883cc V-Twin", { engine: "883cc V-Twin", displacement: "883cc" });
  same("LS6/450 HP, 4-Speed", { horsepower: 450, transmission: "4-Speed" });
  same("Unrestored with 1,204 Miles, 3-Speed", { mileage: 1204, transmission: "3-Speed" });
  same("5-Speed with 900 Miles", { mileage: 900, transmission: "5-Speed" });
});

Deno.test("highlights: a phrase that only looks like a fact is left unread", () => {
  for (const line of [
    "Two Miles on Restoration", "500 Miles Since Restoration", "12 Miles on Rebuild", "50 Miles Since Built", "4 of 9 Miles",
    "12 Sorting Miles", "Yenko Test Miles", "Low Miles", "Less Than 9,000 Miles", "Under 500 Miles", "Believed To Be 12,000 Miles",
    "Ken Miles Tribute", "Mileage Maker Inline-6", "41,000 Kilometers", "12.500 Miles", "Books and Manuals", "Detroit Speed Suspension",
    "SoCal Speed Shop", "1 of 12 Automatics", "1 of 60 Produced with 4-Speed", "Variable Speed", "440 Six Pack", "383 Stroker",
    "1 of 350 Produced", "Shelby Automotive", "1588/108 HP", "61/24 HP",
  ]) same(line, {});
});

Deno.test("highlights: two different values for one field give neither", () => {
  same("350 CI, 454 CI, Automatic", { transmission: "Automatic" });
  same("4-Speed, Automatic", {});
  same("350 CI, 350/300 HP", { engine: "350 CI", displacement: "350ci", horsepower: 300 });
});

Deno.test("highlights: splitting and reading back from a stored description", () => {
  if (highlightPhrases("5.0L, 18,060 Miles,Automatic").length !== 3) throw new Error("split");
  const d = "1993 Ford Mustang Highlights: 5.0L, 18,060 Miles. Offered at Mecum Harrisburg 2022 (Lot T94).";
  if (highlightsFromDescription(d) !== "5.0L, 18,060 Miles") throw new Error("description");
  if (highlightsFromDescription("no such line") !== null || highlightPhrases(null).length) throw new Error("empty");
});

Deno.test("lotSpecs: Mecum's own configuration and transmission fields join the highlights", () => {
  const eq = (got: unknown, want: unknown) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(JSON.stringify(got)); };
  eq(lotSpecs("350 CI, 4-Speed", "V-8", "Manual"), { engine: "350 CI V-8", displacement: "350ci", horsepower: null, transmission: "Manual", mileage: null });
  eq(lotSpecs("350 CI V-8", "V-8", null).engine, "350 CI V-8");
  eq(lotSpecs("Low Miles, Books and Manuals", "V-8", null), { engine: "V-8", displacement: null, horsepower: null, transmission: null, mileage: null });
  eq(lotSpecs(undefined, null, null), { engine: null, displacement: null, horsepower: null, transmission: null, mileage: null });
});
