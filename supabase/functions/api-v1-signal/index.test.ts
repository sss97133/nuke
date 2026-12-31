import { assert, assertEquals } from "jsr:@std/assert@1";

const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));

Deno.test("the answer keeps the estimate's fields as null and says why", () => {
  const block = src.slice(src.indexOf("const WITHHELD = {"), src.indexOf("};", src.indexOf("const WITHHELD = {")));
  for (const f of ["deal_score", "deal_score_label", "estimated_value", "value_low", "value_high", "price_vs_market", "comp_count", "signal_weights", "confidence", "model_version"]) {
    assert(new RegExp(`\\b${f}: null,`).test(block), `${f} is not null`);
  }
  assert(/withheld_reason: "/.test(block));
});

Deno.test("no estimate is read and no valuation is started", () => {
  assertEquals(src.match(/estimated_value|nuke_estimate_current|readEstimateCurrent|compute-vehicle-valuation/g), ["estimated_value"]);
});
