import { assertEquals } from "jsr:@std/assert@1";
import { vinModelYear } from "./vinYear.ts";

const vin = (code: string) => `1G1YY33P4${code}5100001`;

Deno.test("a year code is read in the cycle nearest the listing's year", () => {
  for (const [code, listed, year] of [["M", 1991, 1991], ["M", 2021, 2021], ["B", 1981, 1981], ["B", 2012, 2011], ["X", 1999, 1999],
    ["Y", 2000, 2000], ["1", 2001, 2001], ["9", 2009, 2009], ["A", 2010, 2010], ["T", 1996, 1996], ["T", 2026, 2026]] as const) {
    assertEquals(vinModelYear(vin(code), listed), year, `${code} on a ${listed} listing`);
  }
});

Deno.test("a VIN of another year still differs", () => {
  assertEquals(vinModelYear(vin("M"), 1984), 1991);
  assertEquals(vinModelYear(vin("5"), 1995), 2005);
  assertEquals(vinModelYear(vin("F"), 1967), 1985);
});

Deno.test("no code, no year", () => {
  assertEquals(vinModelYear(vin("0"), 1991), null);
  assertEquals(vinModelYear("124379N500001", 1969), null);
  assertEquals(vinModelYear(null, 1991), null);
});

Deno.test("a European-market VIN without a check digit states no year", () => {
  assertEquals(vinModelYear("WBSBB010602385028", 1989), null);
  assertEquals(vinModelYear("WP0AA29911S621932", 2001), 2001);
});
