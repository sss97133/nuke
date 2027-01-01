import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { purplewaveDescription, purplewaveStatedSpecs } from "./purplewaveDescription.ts";
const vin = "1GT19LE74NF216181";
Deno.test("native GMC VIN and labeled description agree; prose renders as text", () => {
  const html = `<b>2022 GMC Sierra 2500HD</b><br/><ul><li>Miles: 107,180 on odometer</li><li>VIN: ${vin}</li></ul><em>Texas title</em>`;
  const result = purplewaveDescription(html, vin);
  assertEquals(result.vin, vin);
  assertEquals(result.description, `2022 GMC Sierra 2500HD\nMiles: 107,180 on odometer\nVIN: ${vin}\nTexas title`);
  assertEquals(result.vin_evidence.status, "validated_explicit");
});
Deno.test("explicit description VIN is usable without the optional native field", () => {
  assertEquals(purplewaveDescription(`<ul><li>VIN: ${vin.toLowerCase()}</li></ul>`, null).vin, vin);
});
Deno.test("serials and unlabelled tokens are never vehicle identity", () => {
  assertEquals(purplewaveDescription(`<li>Serial: ${vin}</li>`, null).vin, null);
  assertEquals(purplewaveDescription(vin, null).vin, null);
});
Deno.test("conflicting or invalid VIN testimony is retained but not projected", () => {
  const invalid = "1GT19LE75NF216181";
  assertEquals(purplewaveDescription(`<li>VIN: ${vin}</li>`, invalid).vin_evidence.status, "conflicting_explicit_values");
  const result = purplewaveDescription(null, invalid);
  assertEquals(result.vin, null);
  assertEquals(result.vin_evidence.candidates, [invalid]);
});
Deno.test("plain text entities and missing prose use the existing safe text utility", () => {
  assertEquals(purplewaveDescription('<p>AC &amp; Heat</p><p>Title &lt;em&gt;pending&lt;/em&gt;</p>', null).description, 'AC & Heat\nTitle pending');
  assertEquals(purplewaveDescription(null, null).description, null);
});
Deno.test("the house's labelled odometer line is the mileage; hours are not", () => {
  const html = `<b>2012 Dodge Ram 2500</b><br/><ul><li>Miles: 195,712 on odometer</li><li>Hours: 6,496 on meter</li><li>VIN: ${vin}</li></ul>`
    + `<h4>Transmission</h4><ul><li>Automatic</li></ul>`;
  const r = purplewaveDescription(html, vin);
  assertEquals([r.mileage, r.transmission], [195712, "Automatic"]);
});
Deno.test("a caveat, two readings, a reading without its label or hours alone leave the mileage unset", () => {
  assertEquals(purplewaveStatedSpecs("Miles: 95,684 on odometer\nOdometer reading is not actual").mileage, null);
  assertEquals(purplewaveStatedSpecs("Miles: 95,684 on odometer\nMiles: 12,000 on odometer").mileage, null);
  assertEquals(purplewaveStatedSpecs("Has 95,684 miles on odometer").mileage, null);
  assertEquals(purplewaveStatedSpecs("Hours: 6,496 on meter").mileage, null);
  assertEquals(purplewaveStatedSpecs("Miles: 95,684 on odometer\nMileage has not been verified. Odometer discrepancy will be marked on the title.").mileage, null);
  assertEquals(purplewaveStatedSpecs("Miles: Unknown\nVIN: 2C4RDGBG1KR762406").mileage, null);
  assertEquals(purplewaveStatedSpecs("Miles: 0 on odometer").mileage, 0);
  assertEquals(purplewaveStatedSpecs(null), { mileage: null, transmission: null });
});
Deno.test("the transmission is stated once or not at all", () => {
  assertEquals(purplewaveStatedSpecs("TransmissionManual\nFour wheel drive").transmission, "Manual");
  assertEquals(purplewaveStatedSpecs("TransmissionAutomatic\nTransmissionManual").transmission, null);
  assertEquals(purplewaveStatedSpecs("Automatic headlights").transmission, null);
});
