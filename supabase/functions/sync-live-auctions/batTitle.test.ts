import { assertEquals } from "jsr:@std/assert@1";
import { parseBatIdentityFromTitle } from "../_shared/batParser.ts";
import { batTitle } from "./batTitle.ts";

// Titles as Bring a Trailer's board sent them on 2026-12-30.
Deno.test("a board title's character codes read as the characters, and the model keeps them", () => {
  const model = (raw: string, make: string) => parseBatIdentityFromTitle(batTitle(raw).identity, make).model;
  assertEquals(batTitle("1997 Fiat Panda 4&#215;4 Country Club").title, "1997 Fiat Panda 4×4 Country Club");
  assertEquals(model("1997 Fiat Panda 4&#215;4 Country Club", "Fiat"), "Panda 4×4 Country Club");
  assertEquals(model("48k-Mile 2006 Cadillac DTS Limousine by S&#038;S Coach", "Cadillac"), "DTS Limousine by S&S Coach");
  assertEquals(batTitle("396-Powered 1974 Chevrolet Camaro &#8220;Transformed&#8221; Z28").title, "396-Powered 1974 Chevrolet Camaro “Transformed” Z28");
  assertEquals(model("396-Powered 1974 Chevrolet Camaro &#8220;Transformed&#8221; Z28", "Chevrolet"), "Camaro 'Transformed' Z28");
  assertEquals(model("1999 Monaco Dynasty Roadmaster 40&#8242; Motorcoach", "Monaco"), "Dynasty Roadmaster 40' Motorcoach");
  assertEquals(batTitle("1972 Porsche 911T"), { title: "1972 Porsche 911T", identity: "1972 Porsche 911T" });
});
