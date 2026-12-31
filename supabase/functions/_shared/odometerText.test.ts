import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { extractOdometerFromText, odometerMilesFromText } from "./odometerText.ts";

Deno.test("a mileage written in thousands is read whole", () => {
  for (const [text, miles] of [
    ["offered out of Los Angeles, CA with 56k miles showing on the odometer.", 56000],
    ["The odometer currently reads just over 15k miles.", 15000],
    ["showing approximately 87k miles on the 5-digit odometer.", 87000],
    ["Showing approximately 90k miles on the odometer and only 2k on the rebuilt engine.", 90000],
    ["The odometer shows 12.5k miles.", 12500],
    ["Mileage: 29K", 29000],
  ] as const) assertEquals(odometerMilesFromText(text), miles, text);
});

Deno.test("the forms read before still read the same", () => {
  assertEquals(odometerMilesFromText("Showing just 650 miles on the odometer."), 650);
  assertEquals(odometerMilesFromText("The odometer reads 73,341 miles."), 73341);
  assertEquals(extractOdometerFromText("Odometer: 15km from new"), { value: 15, unit: "km" });
  assertEquals(odometerMilesFromText("a low-mileage 350ci V8"), null);
  assertEquals(odometerMilesFromText("driven 2500 miles since completion"), null);
});
