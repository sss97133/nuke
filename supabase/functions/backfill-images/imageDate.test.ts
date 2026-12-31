import assert from "node:assert/strict";
import { listingImageDate } from "./imageDate.ts";

const source = (path: string) => Deno.readTextFileSync(new URL(path, import.meta.url));

Deno.test("no listing date: taken_at is null and nothing claims a date source", () => {
  for (const none of [undefined, null, "", "  "]) assert.deepEqual(listingImageDate(none, none), { takenAt: null, exif: {} });
});

Deno.test("the request's listing date is kept as sent and marked", () => {
  assert.deepEqual(listingImageDate("2026-03-04", "2025-01-01"), { takenAt: "2026-03-04", exif: { date_source: "listing_date" } });
});

Deno.test("the vehicle's origin listing date is used when the request has none", () => {
  assert.deepEqual(listingImageDate(undefined, "2025-01-01"), { takenAt: "2025-01-01", exif: { date_source: "listing_date" } });
});

Deno.test("a chained call with no date finds the same answer again", () => {
  const first = listingImageDate(undefined, undefined);
  const sent = JSON.parse(JSON.stringify({ listed_date: first.takenAt ?? undefined }));
  assert.equal("listed_date" in sent, false);
  assert.deepEqual(listingImageDate(sent.listed_date, undefined), first);
});

// The handlers call serve() on import, so what they pass is checked in their text.
Deno.test("backfill-images writes the helper's date and marker, and never makes one up", () => {
  const text = source("./index.ts");
  assert.match(text, /taken_at: imageDate\.takenAt,/);
  assert.match(text, /\.\.\.imageDate\.exif,/);
  assert.match(text, /listed_date: imageDate\.takenAt \?\? undefined,/);
  assert.doesNotMatch(text, /toISOString\(\)\.split\('T'\)\[0\]/);
});

Deno.test("the Facebook capture does not pass the day it saw a listing as the listing date", () => {
  assert.doesNotMatch(source("../extract-facebook-marketplace/index.ts"), /listed_date\s*:/);
});
