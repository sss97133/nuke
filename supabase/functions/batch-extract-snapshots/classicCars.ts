// What a stored classiccars.com listing page may fill on a vehicle. The page is read by extract-classiccars/extract.ts;
// this maps that reading to batch-extract-snapshots' field names. Checked on 80 stored pages, 2026-12-22.
import { extractFromHtml } from "../extract-classiccars/extract.ts";
import { isPlaceholderMileage } from "../_shared/odometer.ts";
import { withoutPadding } from "../_shared/paddedSerial.ts";
import { redactContact } from "../extract-ebay-motors/deletedMembers.ts";

/** A chassis number, or null. Dealers put their stock number in the VIN field ("AMS38085", "AAH-3813") and pad or mask it
 * ("0000000000CBL0454", "HS1-30L577AAAAAAA", "18379XXXX"). vehicle_parse_repair_queue removes the stock numbers; this must
 * not put them back. A 1981 or later car carries a 17-character VIN; an older one any chassis number that passes. */
export function chassisNumber(raw: string | null, year: number | null, stockNumber: string | null = null): string | null {
  const v = (withoutPadding(raw, year) ?? "").trim().toUpperCase();
  if (!v || !/\d/.test(v)) return null;
  const bare = (s: string) => s.replace(/[^A-Z0-9]/g, "").replace(/^0+/, "");
  if (stockNumber && bare(v) === bare(stockNumber.toUpperCase())) return null;
  if (/^0*[A-Z]{3}-?\d{3,5}$/.test(v) || /^0{5,}/.test(v) || /([A-Z])\1{3,}$/.test(v)) return null;
  // Seventeen ones pass every length and check-digit test (27 of the first 3,406 pages re-read state them); a counting run is typed the same way.
  if (/(.)\1{6,}/.test(v) || /^\d*1234567\d*$/.test(v)) return null;
  if (/^[A-HJ-NPR-Z0-9]{17}$/.test(v)) return v;
  if (year === null || year >= 1981) return null;
  return bare(v).length >= 5 && v.length < 17 ? v : null;
}

/** Fields for the vehicle and the listing observation. {} when the page holds no listing (a search or removed page).
 * The asking price is asking_price, never sale_price. "Engine Size" ("V-8") is the cylinder layout. The page's bodyType
 * is its "Trim Level" ("Custom XLT", "Premium Pkg."), so it is read as trim and no body style is claimed.
 * Sellers type phone numbers and e-mail addresses into the write-up. The vehicle row and the observation are both readable
 * signed out, so every text field goes through redactContact (SQL: text_redact_contact); the stored page keeps the words.
 * The VIN, the stock number and the photo URL are identifiers, not prose, and a ten-digit one is not a phone number:
 * the car's own chassis number stays in the write-up too. */
export function parseClassicCarsHtml(html: string, url: string): Record<string, unknown> {
  let page: ReturnType<typeof extractFromHtml>;
  try { page = extractFromHtml(html, url); } catch { return {}; }
  const a = page.attributes;
  const miles = page.mileage !== null && page.mileage >= 10 && !isPlaceholderMileage(page.mileage) ? Math.round(page.mileage) : null;
  const vin = chassisNumber(page.vin, page.year, a["Stock Number"] ?? null);
  const fields: Record<string, unknown> = {
    year: page.year, make: page.make, model: page.model, trim: a["Trim Level"] ?? null,
    vin, vin_field_as_listed: vin ? null : page.vin,
    mileage: miles, engine_type: page.engine, transmission: page.transmission, drivetrain: a["Drive Train"] ?? null,
    color: page.exterior_color, interior_color: page.interior_color, description: page.description,
    primary_image_url: page.image_urls[0] ?? null,
    asking_price: page.price, title_status: page.title_status, listing_location: page.location,
    stock_number: a["Stock Number"] ?? null, engine_history: a["Engine History"] ?? null,
    restoration_history: a["Restoration History"] ?? null, interior_material: a["Seat Material"] ?? null,
  };
  const identifiers = new Set(["vin", "vin_field_as_listed", "stock_number", "primary_image_url"]);
  const redact = (s: string) => (vin && /^\d{10}$/.test(vin) ? s.split(vin).map(redactContact).join(vin) : redactContact(s));
  return Object.fromEntries(Object.entries(fields).filter(([, v]) => v !== null && v !== "")
    .map(([k, v]) => [k, typeof v === "string" && !identifiers.has(k) ? redact(v) : v]));
}
