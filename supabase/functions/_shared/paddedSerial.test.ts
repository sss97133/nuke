import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { withoutPadding } from "./paddedSerial.ts";

Deno.test("a padded serial comes back bare when its format fits the year", () => {
  assertEquals(withoutPadding("0000138570F131004", 1970), "138570F131004");
  assertEquals(withoutPadding("0000006T07C177803", 1966), "6T07C177803");
  assertEquals(withoutPadding("0000000F05H180885", 1970), "0F05H180885");
  assertEquals(withoutPadding("0000-1D37H4R455443", 1974), "1D37H4R455443");
});
Deno.test("padding round anything else is unknown, not a guess", () => {
  for (const [v, y] of [["00000000000306096", 1967], ["00000000AA1428350", 1996], ["000000000AAH-2000", 1971], ["0000138570F131004", 1995],
    ["0000138570F131004", null], ["00000000000000000", 1970]] as const) assertEquals(withoutPadding(v, y), null, v);
});
Deno.test("a value that is not padded is untouched", () => {
  for (const v of ["1G1YY22P0R5100001", "00867S108306", "138570F131004", "WP0ZZZ91ZDS100001"]) assertEquals(withoutPadding(v, 1970), v);
  assertEquals(withoutPadding(null, 1970), null);
});
