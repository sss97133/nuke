import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { mileageFromCabTitle, milesFromCabText } from "./titleMileage.ts";

Deno.test("C&B title: odometer kept", () => {
  assertEquals(mileageFromCabTitle("2002 BMW M3 Coupe ~14,000 Miles - 6-Speed"), 14000);
  assertEquals(mileageFromCabTitle("2019 Arcimoto FUV ~70 Miles"), 70);
});

Deno.test("C&B title: speed or mpg is not mileage", () => {
  assertEquals(mileageFromCabTitle("Electric runabout, 75 miles per hour top speed"), null);
  assertEquals(mileageFromCabTitle(null), null);
});

Deno.test("C&B title: a mileage in thousands is read whole", () => {
  assertEquals(mileageFromCabTitle("1994 Ford Explorer XLT 4x4 - 90k Miles Shown, 4.0L V6"), 90000);
  assertEquals(mileageFromCabTitle("14k-Mile 2002 BMW M3"), 14000);
  assertEquals(mileageFromCabTitle("Electric runabout, 300-Mile range"), null);
});

const reads = (name: string, forms: [string, number | null][]) =>
  Deno.test(`C&B mileage text: ${name}`, () => { for (const [text, miles] of forms) assertEquals(milesFromCabText(text), miles, text); });
reads("the comma belongs to the number, and 5-digit is not a mileage", [
  ["124,100 Miles Shown", 124100], ["90,300 Miles Shown (5-digit odo)", 90300], ["23,700 Miles Shown - TMU", 23700], ["1,204,000", 1204000],
  ["~34,500 Miles Shown", 34500], ["9,200 - Miles Shown", 9200], ["9,200 shown - TMU", 9200], ["178 Miles Shown", 178], ["TMU (5-digit odo)", null],
]);
reads("a k is thousands", [["90k Miles Shown", 90000], ["12.5k", 12500]]);
reads("the number that stands with miles wins over kilometres", [["45,000 Kilometers (~28,000 Miles)", 28000], ["28,000 Miles (45,000 km)", 28000]]);
reads("a reading given only in kilometres is converted", [["45,000 Kilometers Shown", 27962], ["~11,000 Kilometers Shown", 6835], ["72k km", 44739]]);
reads("hours, a masked number and no number give none", [["110 Hours Shown", null], ["9X,XXX Miles Shown - TMU", null], ["No Odometer - TMU", null], ["N/A", null]]);
reads("miles on a build are not the car's", [["6,700 Miles on Build", null], ["9,200 Miles Shown (3,100 Miles On Build)", 9200]]);
