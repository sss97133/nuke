import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { engineLine, gearboxLine, odometerLine, parseBonhamsSpecs } from "./specBlock.ts";

Deno.test("a catalogue's specification block gives the engine and gearbox lines", () => {
  const s = parseBonhamsSpecs("2006 Mercedes-Benz SLR McLaren Coupe\nVIN. WDDAJ76F95M000428\n\n5,439cc DOHC Supercharged V8 Engine\n617bhp at 6,500rpm\n5-Speed AMG Speedshift R Transmission\n4-Wheel Carbon Ceramic Disc Brakes\n\n*A highly optioned car with 583 miles from new");
  assertEquals([s.engine, s.transmission, s.odometer?.value, s.odometer?.unit], ["5,439cc DOHC Supercharged V8 Engine", "5-Speed AMG Speedshift R Transmission", 583, "mi"]);
});
Deno.test("engine lines", () => {
  for (const l of ["318ci OHV V8", "7,668cc OHV Inline 6-Cylinder Engine", "2958cc SOHC V6 engine"]) assertEquals(engineLine(l), l);
  assertEquals(parseBonhamsSpecs("318ci OHV V8, ").engine, "318ci OHV V8");
  for (const l of ["50cc Scooter", "2003 Peugeot 206 CC", "350ci V8 replaced in 1998", "Gearbox/Clutch: 2", "1956 Citroen 2CV Van"]) assertEquals(engineLine(l), null);
});
Deno.test("gearbox lines", () => {
  for (const l of ["4-Speed Moss Manual Transmission", "Automatic transmission", "ZF five-speed gearbox"]) assertEquals(gearboxLine(l), l);
  for (const l of ["Gearbox/Clutch: 2", "Desirable five-speed transmission", "Rebuilt 4-speed gearbox"]) assertEquals(gearboxLine(l), null);
});
Deno.test("two different engines name neither", () => {
  assertEquals(parseBonhamsSpecs("350ci OHV V8 Engine\n427ci OHV V8 Engine").engine, null);
});
Deno.test("the odometer is a present reading, not a past one, a bound or a trip", () => {
  assertEquals(odometerLine("The car displays a total of 42,827 miles on the odometer and is offered with current MoT.")?.value, 42827);
  assertEquals(odometerLine("•15,920 kilometres recorded")?.unit, "km");
  for (const t of [
    "In September 2014 at an indicated 10,830 miles, specialists installed a clutch.",
    "The odometer showed 51,009 kilometres at that time.",
    "*Less than 26,000 miles from new",
    "*Roughly 30,000 original miles",
    "It should be noted that the speedometer - currently displaying a total of 12,000 miles on the odometer - has been changed at sometime.",
  ]) assertEquals(odometerLine(t), null, t);
});
