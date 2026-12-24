import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { chassisNumber, parseClassicCarsHtml } from "./classicCars.ts";
const url = "https://classiccars.com/listings/view/2118864/1991-chevrolet-1500-for-sale-in-preston-mississippi-39354";
const html = await Deno.readTextFile(new URL("../extract-classiccars/fixtures/listing-chevy1500.html", import.meta.url));

Deno.test("a stock number, padding or a mask is not a chassis number", () => {
  for (const [v, y] of [["AMS38085", 1986], ["AAH-3813", 2006], ["AMS27415", 1949], ["0000000000CBL0454", 1986],
    ["HS1-30L577AAAAAAA", 1979], ["18379XXXX", 1937], ["1Q87D6N511575", 1995], ["CMS062", 2022], ["11111111111111111", 1936], ["12345671234567812", 1919], ["TBD", 1965], ["", 1965], [null, 1965]] as const) {
    assertEquals(chassisNumber(v, y), null, String(v));
  }
  assertEquals(chassisNumber("P-715064", 1960, "P715064"), null);
});
Deno.test("a real VIN and an older chassis number are kept", () => {
  assertEquals(chassisNumber("1gchk23u73f123456", 2003), "1GCHK23U73F123456");
  assertEquals(chassisNumber("194675S115330", 1965), "194675S115330");
  assertEquals(chassisNumber("0000138570F131004", 1970), "138570F131004");
  assertEquals(chassisNumber("H54K002560", 1954), "H54K002560");
});
Deno.test("the stored page fills specs; the ask is never a sale price and the trim is never a body style", () => {
  const f = parseClassicCarsHtml(html, url);
  assertEquals([f.year, f.make, f.mileage], [1991, "Chevrolet", 20000]);
  assertEquals("sale_price" in f || "price" in f || "body_style" in f, false);
  assertEquals(typeof f.asking_price, "number");
  assertEquals(typeof f.transmission, "string");
});
Deno.test("a placeholder odometer is left out", () => {
  const f = parseClassicCarsHtml(html.replaceAll(">20000<", ">123456<").replaceAll('"value": "20000"', '"value": "123456"'), url);
  assertEquals("mileage" in f, false);
});
Deno.test("a page with no listing reads as empty instead of failing the batch", () => {
  assertEquals(parseClassicCarsHtml("<html><body>search results</body></html>", url), {});
});
Deno.test("a car's own ten-digit chassis number stays in the write-up, a phone number beside it does not", () => {
  const before = parseClassicCarsHtml(html, url), said = String(before.description).slice(0, 20);
  const f = parseClassicCarsHtml(html.replace('"vehicleIdentificationNumber": ""', '"vehicleIdentificationNumber": "1133003138"')
    .replace('"productionDate": "1991"', '"productionDate": "1973"')
    .replaceAll(said, `${said} VIN 1133003138, call 5550100199. `), url);
  assertEquals(f.vin, "1133003138");
  assertEquals(String(f.description).includes("VIN 1133003138, call [contact through Nuke]"), true, String(f.description));
});

Deno.test("a seller's phone number and e-mail leave every text field; identifiers and specs stay as they are", () => {
  const before = parseClassicCarsHtml(html, url);
  const said = String(before.description).slice(0, 20);
  // The write-up is read from the page's JSON-LD "description".
  const withContact = html.replaceAll(said, `${said} Call 555-010-0199 or (555) 010-0142, a.seller@example.com. `);
  const f = parseClassicCarsHtml(withContact, url);
  const text = JSON.stringify(f);
  assertEquals(/555|example\.com/.test(text), false, text);
  assertEquals(String(f.description).split("[contact through Nuke]").length, 4);
  for (const k of ["vin", "stock_number", "primary_image_url", "mileage", "transmission", "asking_price"]) assertEquals(f[k], before[k], k);
});
