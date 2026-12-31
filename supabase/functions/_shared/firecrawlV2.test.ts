import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { toV2Body } from "./firecrawl.ts";

Deno.test("v1-shaped scrape requests become v2 bodies: extract as a json format, fresh unless asked", () => {
  assertEquals(toV2Body({ url: "https://a.example/x", formats: ["html", "markdown"], onlyMainContent: false }),
    { maxAge: 0, url: "https://a.example/x", onlyMainContent: false, formats: ["html", "markdown"] });
  assertEquals(toV2Body({ url: "u", formats: ["extract", "html"], extract: { schema: { type: "object" }, prompt: "p" } }),
    { maxAge: 0, url: "u", formats: ["html", { type: "json", schema: { type: "object" }, prompt: "p" }] });
  assertEquals(toV2Body({ url: "u", formats: ["rawHtml"], maxAge: 3600 }).maxAge, 3600);
});
