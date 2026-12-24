import { realVin } from "./statedVin.ts";

Deno.test("a stated VIN or short serial is kept as written", () => {
  for (const v of ["1G1Y73DE7DS702503", "WP23G65177841", "S53D03", "RE514536", "09115", "124379N-641"]) {
    if (realVin(` ${v} `) !== v) throw new Error(v);
  }
  if (realVin("2F050108369`") !== "2F050108369") throw new Error("stray punctuation");
});
Deno.test("paperwork words and short strings are not a VIN", () => {
  for (const v of [null, undefined, "", "1234", "BILL OF SALE", "BLLFSALE", "SOLD ON BILL OF SALE", "SOLDONBOS", "BILLOFSALEM11", "BOS-PARTSONLY", "BOSB26", "N/A", "No VIN", "unknown", "See Title"]) {
    if (realVin(v) !== null) throw new Error(String(v));
  }
});
