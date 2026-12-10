import { assertEquals } from "jsr:@std/assert";
import { docketApiUrl, docketLotDay, docketLotImages, docketLotPrice, docketLotStatus, docketLotUrl, parseDocketPage } from "./docketApi.ts";

const NOW = new Date("2026-12-09T15:00:00Z");
// Trimmed from /api/previous-docket-results?slug=2026-palm-beach, read 2026-12-09.
const SOLD = { title: "1988 BMW 325i CONVERTIBLE", year: "1988", make: "BMW", model: "325I", is_sold: true, is_canceled: false,
  lot_number: "1", price: "$12,650.00", run_datetime: "2026-04-16T11:00:00", event_slug: "2026-palm-beach",
  slug: "1988-bmw-325i-convertible-298564", main_image_url: "https://x/a.jpeg",
  images: [{ image_url: "https://x/b.jpeg", is_main_advertising: false }, { image_url: "https://x/a.jpeg", is_main_advertising: true }] };
// Trimmed from /api/docket?slug=2027-scottsdale: numbered, not sold, no run day yet.
const UPCOMING = { title: "1984 HONDA TRAIL CT110 MOTORCYCLE", is_sold: false, lot_number: "1", price: "0", price_decimal: 0,
  run_datetime: null, event_slug: "2027-scottsdale", slug: "1984-honda-trail-ct110-motorcycle-304779" };

Deno.test("docket API URLs", () => {
  assertEquals(docketApiUrl("results", "2026-palm-beach", 2, 25),
    "https://www.barrett-jackson.com/api/previous-docket-results?page=2&type=Vehicles&size=25&slug=2026-palm-beach");
  assertEquals(docketApiUrl("docket", "2027-scottsdale", 1, 25),
    "https://www.barrett-jackson.com/api/docket?page=1&type=Vehicles&size=25&slug=2027-scottsdale&validateLot=1");
});

Deno.test("lot URL, day, price, images", () => {
  assertEquals(docketLotUrl(SOLD), "https://www.barrett-jackson.com/2026-palm-beach/docket/vehicle/1988-bmw-325i-convertible-298564");
  assertEquals(docketLotUrl({ event_slug: "a/b", slug: "x" }), null);
  assertEquals(docketLotDay(SOLD, NOW), "2026-04-16");
  assertEquals(docketLotDay({ run_datetime: "2027-01-24T10:00:00" }, NOW), null);
  assertEquals(docketLotPrice(SOLD), 12650);
  assertEquals(docketLotPrice(UPCOMING), null);
  assertEquals(docketLotImages(SOLD), ["https://x/a.jpeg", "https://x/b.jpeg"]);
});

Deno.test("status: an upcoming docket lot is never a no-sale; future sold is not believed", () => {
  assertEquals(docketLotStatus(SOLD, "results", NOW), "Sold");
  assertEquals(docketLotStatus(UPCOMING, "docket", NOW), "Upcoming");
  assertEquals(docketLotStatus({ ...UPCOMING, run_datetime: "2026-04-17T10:00:00" }, "results", NOW), "Not Sold");
  assertEquals(docketLotStatus({ ...SOLD, is_canceled: true }, "results", NOW), "Withdrawn");
  assertEquals(docketLotStatus({ ...SOLD, run_datetime: "2027-01-24T10:00:00" }, "results", NOW), "Upcoming");
  assertEquals(docketLotStatus({ ...UPCOMING, lot_number: "Preview" }, "results", NOW), "Upcoming");
});

Deno.test("parseDocketPage", () => {
  const p = parseDocketPage(JSON.stringify({ data: [{ attributes: SOLD }], meta: { pagination: { page: "1", pageCount: 203, pageSize: "3", total: 609 } } }));
  assertEquals([p?.lots.length, p?.pageCount, p?.total], [1, 203, 609]);
  assertEquals(parseDocketPage("<html>Attention Required</html>"), null);
});
