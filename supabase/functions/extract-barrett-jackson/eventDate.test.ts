import { capturedSaleDay, docketEventYear } from "./eventDate.ts";
import { auctionReading, episodeSoldAt } from "./episode.ts";

function equal(actual: string | null | undefined, expected: string | null) {
  if (actual !== expected) throw new Error(`Expected ${expected}, received ${actual}`);
}

const slug = "1956-ford-f-100-custom-pickup-278917";
const url = "https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/" + slug;
const result = { status: "Sold", sale_price: 99000, lot_number: "676.1", vin: "TEST1956" };
const event = { start_date: "2024-10-10", end_date: "2024-10-13", slug: "scottsdale-fall-2024", event_id: "sale" };
const lot = {
  slug, event_slug: event.slug, event_id: event.event_id, item_id: "278917", lot_number: result.lot_number,
  price: "$$99,000.00", is_sold: true, is_canceled: false, vin: result.vin,
  run_datetime: "2024-10-12T15:00:00", run_date: "Saturday - October 12, 2024",
};

function push(chunk: string) {
  return "<script>self.__next_f.push(" + JSON.stringify([1, chunk]) + ")</script>";
}

function frame(changes: Record<string, unknown> = {}, window: Record<string, unknown> = {}) {
  const props = { event: { attributes: { ...event, ...window } }, vehicle: { attributes: { ...lot, ...changes } } };
  return "9:" + JSON.stringify(["$", "$L2a", "Pickup", props]) + "\n";
}

function day(html: string, link = url, item = result) {
  return capturedSaleDay(html, link, item, new Date("2024-11-06T16:00:00Z"));
}

Deno.test("the block day reaches both event readers even with a promotion and an opening on other days", () => {
  const row = frame({ full_description: "x".repeat(4096) });
  const html = push('7:{"start_date":"2026-04-16"}\n8:{"start_date":"2024-01-15"}\n' + row.slice(0, 765))
    + push(row.slice(765));
  const when = day(html, url.replace("https://", "https://www.") + "/?utm_source=lot");
  equal(when, "2024-10-12");
  equal(episodeSoldAt(result.status, when), "2024-10-12T00:00:00.000Z");
  equal(auctionReading(result.status, result.sale_price, when)?.auction_end_date, "2024-10-12T00:00:00.000Z");
});

Deno.test("same-year openings, ads, markup and broken frames cannot date a sale", () => {
  for (const html of ['{"start_date":"2024-01-20"}', push('a:{"start_date":"2024-10-10"}\n'), frame(),
    push(frame().slice(0, -6)), push('9:["$",null,null,{"vehicle":null}]\n')]) {
    equal(day(html), null);
  }
  equal(day(push(frame()), "https://barrett-jackson.com/Events/Event/Details/x"), null);
  equal(day(push(frame()), url.replace("278917", "63904")), null);
  equal(day(push(frame()), url.replace(".com", ".com.example")), null);
});

Deno.test("docket URL, item, lot, event and sale terms must all describe that result", () => {
  for (const changes of [{ event_id: "other" }, { event_slug: "scottsdale-2024" }, { item_id: "63904" },
    { slug: "1956-ford-thunderbird-63904" }, { lot_number: "676" }, { lot_number: "Preview" },
    { vin: "OTHER" }, { price: "$$27,000.00" }, { price: "$$99,000.97" }, { price_decimal: 27000 },
    { price: "$$99,000.00 extra" }, { is_sold: false }, { is_sold: "true" }, { is_canceled: true }]) {
    equal(day(push(frame(changes))), null);
  }
  for (const status of ["Not Sold", "Upcoming", "Withdrawn"]) {
    equal(day(push(frame()), url, { ...result, status }), null);
  }
  equal(day(push(frame({ lot_number: "Preview" })), url, { ...result, lot_number: "Preview" }), null);
});

Deno.test("malformed calendar values, contradictory labels, ineligible days and time shifts are withheld", () => {
  for (const run_datetime of [null, 7, { toString: null }, "2024-10-12", "2024-10-12T24:00:00", "2024-10-12T23:00:00Z",
    "2024-10-09T14:00:00", "2024-10-14T16:00:00", "2024-10-11T12:00:00"]) {
    equal(day(push(frame({ run_datetime }))), null);
  }
  const span = { start_date: "2023-01-01", end_date: "2025-12-31" };
  for (const run_datetime of ["2024-02-31T12:00:00", "2024-12-14T19:00:00", "2023-10-12T15:00:00"]) {
    equal(day(push(frame({ run_datetime, run_date: null }, span))), null);
  }
  equal(day(push(frame({}, { end_date: "2024-11-31" }))), null);
  equal(day(push(frame({ run_date: "Friday - October 12, 2024" }))), null);
});

Deno.test("identical repeated records are harmless and conflicting records stay undated even with the same Flight ID", () => {
  const other = frame({ run_datetime: "2024-10-13T23:00:00", run_date: "Sunday - October 13, 2024" });
  equal(day(push(frame() + frame())), "2024-10-12");
  equal(day(push(other + frame())), null);
  equal(day(push(frame() + other)), null);
  equal(day(push(frame({ slug: "other-1" }) + frame())), "2024-10-12");
});

Deno.test("a padded local day and a late run stay on the printed date", () => {
  const changes = { run_date: "Friday - October 04, 2024", run_datetime: "2024-10-04T23:30:00" };
  equal(day(push(frame(changes, { start_date: "2024-10-03" }))), "2024-10-04");
});

Deno.test("the docket year reads from multi-word event slugs", () => {
  equal(docketEventYear("https://www.barrett-jackson.com/scottsdale-fall-2025/docket/vehicle/x-1"), "2025");
  equal(docketEventYear("https://barrett-jackson.com/las-vegas-2017/docket/vehicle/2009-bmw-z4-211077"), "2017");
  equal(docketEventYear("https://barrett-jackson.com/scottsdale-march-2021/docket/vehicle/x"), "2021");
});

Deno.test("an event slug that names its year first dates its lots too", () => {
  equal(docketEventYear("https://www.barrett-jackson.com/2026-scottsdale/docket/vehicle/x-1"), "2026");
  equal(docketEventYear("https://www.barrett-jackson.com/2020-fall-auction-at-westworld-of-scottsdale/docket/vehicle/x-1"), "2020");
  equal(docketEventYear("https://www.barrett-jackson.com/showroom/docket/vehicle/1969-chevrolet-camaro-1"), null);
  const row = frame({ event_slug: "2024-scottsdale-fall" }, { slug: "2024-scottsdale-fall" });
  equal(day(push(row), url.replace("scottsdale-fall-2024", "2024-scottsdale-fall")), "2024-10-12");
});
