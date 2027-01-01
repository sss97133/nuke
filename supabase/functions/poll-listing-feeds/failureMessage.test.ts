import { ingestFailedMessage, parsedZeroMessage } from "./failureMessage.ts";
const eq = (a: unknown, b: unknown) => { if (a !== b) throw Error(`${a} != ${b}`); };

Deno.test("an empty read names the refused render that caused it, and keeps the code readers match on", () => {
  eq(parsedZeroMessage("", null), "parsed_zero");
  eq(parsedZeroMessage(" (blocked: captcha)", "firecrawl: x"), "parsed_zero (blocked: captcha)");
  eq(parsedZeroMessage("", "firecrawl: firecrawl_allowance_exhausted"),
    "parsed_zero (read without rendering; firecrawl: firecrawl_allowance_exhausted)");
});

Deno.test("a poll whose ingests all errored carries the first error's words", () => {
  eq(ingestFailedMessage(1, 1, "Collecting Cars ingest HTTP 500: allowance_deferred: firecrawl allowance exhausted for today"),
    "ingest_failed: 1/1 ingest calls errored; first: Collecting Cars ingest HTTP 500: allowance_deferred: firecrawl allowance exhausted for today");
  eq(ingestFailedMessage(2, 2, null), "ingest_failed: 2/2 ingest calls errored");
});
