// A Barrett-Jackson event can span several days. Only its particular sold
// vehicle can date a sale. The event window is useful for validation.
import { flightText } from "../_shared/joopiterLot.ts";
import { BJ_ORIGIN, docketLotDay, docketLotPrice, docketLotUrl } from "./docketApi.ts";

/** The year of the event a docket URL names, first or last (/scottsdale-fall-2025/, /2026-scottsdale/), or null. */
export function docketEventYear(url: string): string | null {
  return url.match(/barrett-jackson\.com\/(?:[a-z-]+-)?((?:19|20)\d\d)(?:-[a-z-]+)?\/docket\//i)?.[1] ?? null;
}

interface Result {
  status: string | null;
  lot_number: string | null;
  sale_price: number | null;
  vin: string | null;
}

function calendarDay(day: unknown): day is string {
  return typeof day === "string" && /^\d{4}-\d\d-\d\d$/.test(day)
    && Number.isFinite(Date.parse(day)) && new Date(day).toISOString().slice(0, 10) === day;
}

function printedDate(day: string): string {
  const d = new Date(day);
  const weekday = d.toLocaleDateString("en-US", { timeZone: "UTC", weekday: "long" });
  return weekday + " - " + d.toLocaleDateString("en-US", { timeZone: "UTC", dateStyle: "long" });
}

/** Join the lot and event in one Flight record. The listing's other dates,
 * including its publication day and ads for other sales, are never evidence.
 * Preserve the local calendar day printed by the venue. */
export function capturedSaleDay(html: string, url: string, result: Result, now = new Date()): string | null {
  const year = docketEventYear(url);
  if (!year || result.status !== "Sold" || !result.lot_number || !/^\d+(?:\.\d+)?$/.test(result.lot_number)
    || !result.sale_price) return null;
  const path = url.match(/^https?:\/\/(?:www\.)?barrett-jackson\.com(\/[a-z0-9-]+\/docket\/vehicle\/[a-z0-9-]+)\/?(?:[?#].*)?$/i)?.[1];
  if (!path) return null;

  let found: string | null = null;
  // Inspect each record, including repeats. A map by Flight ID could mask a conflict.
  for (const line of flightText(html).split("\n")) {
    if (!line.includes('"vehicle"') || !/^[0-9a-f]+:\[/.test(line)) continue;
    let row;
    try {
      row = JSON.parse(line.slice(line.indexOf(":") + 1));
    } catch {
      continue;
    }
    const props = row[3];
    const a = props?.vehicle?.attributes;
    if (row[0] !== "$" || !a || typeof a.slug !== "string" || typeof a.event_slug !== "string"
      || docketLotUrl(a) !== BJ_ORIGIN + path) continue;
    const event = props.event?.attributes;
    if (!event || event.slug !== a.event_slug || typeof a.event_id !== "string" || !a.event_id || event.event_id !== a.event_id
      || typeof a.item_id !== "string" || !/^\d+$/.test(a.item_id) || !a.slug.endsWith("-" + a.item_id)
      || a.is_sold !== true || a.is_canceled !== false || a.lot_number !== result.lot_number
      || typeof a.price !== "string" || !/^[$]{1,2}(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.00)?$/.test(a.price)
      || docketLotPrice({ price: a.price }) !== result.sale_price
      || (a.price_decimal != null && a.price_decimal !== result.sale_price)
      || (result.vin && (typeof a.vin !== "string" || a.vin.toUpperCase() !== result.vin.toUpperCase()))) return null;

    if (typeof a.run_datetime !== "string") return null;
    const day = docketLotDay(a, now);
    if (!calendarDay(day) || !day.startsWith(year + "-")
      || !/^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d$/.test(a.run_datetime)
      || !calendarDay(event.start_date) || !calendarDay(event.end_date)
      || day < event.start_date || day > event.end_date
      || (a.run_date != null && (typeof a.run_date !== "string" || a.run_date.replace(/ 0(\d),/, " $1,") !== printedDate(day)))
      || (found && found !== day)) return null;
    found = day;
  }
  return found;
}
