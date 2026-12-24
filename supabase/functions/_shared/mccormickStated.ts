/** What a McCormick's lot page states that the listing gap-fill does not carry: the interior colour, a pre-1981 chassis
 * number, and a mileage whose unit the seller's own words supply. Used by the live intake (../ingest/mccormick.ts) and by
 * scripts/data/backfill-mccormick-stated.ts, so new and stored lots read the same way. No matching happens here: the
 * vehicle is already known, so a short chassis number is only ever a value on it, never the reason it was chosen. */
import type { McCormickLot } from "./mccormickParser.ts";
import type { ObservationInput, WriteResult } from "./observationWriter.ts";
import { reportHeldVin, vinBlocker } from "./vinHolder.ts";

type StatedLot = Pick<McCormickLot, "source_id" | "source_url" | "year" | "vin" | "description" | "raw_fields" | "auction_dates_text">;
export interface StatedFields { interior_color?: string; vin?: string; mileage?: number }

const MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];

/** Last day of the sale: "November 16-18, 2018", "November 16th, 17th and 18th 2012". Null when it is not one month's days. */
export function saleEndDate(text: string | null | undefined): string | null {
  const m = String(text ?? "").trim().match(/^([A-Za-z]+)\s+(\d[\d\sa-z,&-]*?)[\s,]+(\d{4})$/);
  const month = m ? MONTHS.indexOf(m[1].toLowerCase()) : -1;
  if (!m || month < 0) return null;
  const days = [...m[2].matchAll(/\d+/g)].map((d) => Number(d[0]));
  const date = new Date(Date.UTC(Number(m[3]), month, days.at(-1)!));
  return days.at(-1)! >= 1 && date.getUTCMonth() === month ? date.toISOString().slice(0, 10) : null;
}

export function statedInterior(raw: string | undefined): string | null {
  const v = String(raw ?? "").replace(/\s+/g, " ").trim();
  if (!/^[A-Za-z0-9 .,&/'-]{3,40}$/.test(v) || !/[A-Za-z]{3}/.test(v)) return null;
  if (/^(?:N\/?A|TB[AD]|TMU|SAME|NONE|UNK(?:NOWN)?|OTHER|SEE\b.*|YES|NO)$/i.test(v)) return null;
  return v === v.toUpperCase() ? v.toLowerCase().replace(/(^|[^a-z'])([a-z])/g, (_, a, b) => a + b.toUpperCase()) : v;
}

/** A chassis number from before the 17-character standard. A short number on a 1981+ car is an incomplete VIN: not taken. */
export function statedChassisNumber(vin: string | null, year: number | null): string | null {
  const v = String(vin ?? "").toUpperCase();
  if (!year || year >= 1981 || !/^[A-HJ-NPR-Z0-9]{5,16}$/.test(v)) return null;
  if (/TB[AD]|UNK|SPCN|N[0O]NE|T[I1]TLE|EXEMPT|KIT/.test(v) || (v.match(/\d/g) ?? []).length < 3 || /^(.)\1+$/.test(v)) return null;
  return v;
}

/** The page's Mileage cell has no unit, so it is miles only when the seller's text gives the same number in miles. */
export function statedMiles(cell: string | undefined, description: string | null): number | null {
  const raw = String(cell ?? "").trim();
  if (!/^(?:\d{1,3}(?:,\d{3})+|\d+)$/.test(raw)) return null;
  const n = Number(raw.replace(/,/g, ""));
  if (!Number.isSafeInteger(n) || n < 1 || n > 999_999) return null;
  const said = String(description ?? "").replace(/\s+/g, " ")
    .matchAll(/(?<![\d,.])(\d{1,3}(?:,\d{3})+|\d+)\s*(?:(?:original|actual|documented|true|low|one owner|believed|to be)\s+){0,3}miles?\b(.{0,45})/gi);
  for (const [, num, after] of said) {
    if (Number(num.replace(/,/g, "")) !== n) continue;
    if (/^\W*(?:since|ago|per|from|away|on (?:a |the |its |this )?(?:new|fresh|re|engine|motor|build|trans|tire|crate))/i.test(after)) continue;
    return n;
  }
  return null;
}

export function statedFields(lots: StatedLot[]): StatedFields {
  const first = <T>(read: (lot: StatedLot) => T | null) => lots.map(read).find((v) => v !== null) ?? undefined;
  const out: StatedFields = {
    interior_color: first((l) => statedInterior(l.raw_fields["Interior Color"])),
    vin: first((l) => statedChassisNumber(l.vin, l.year)),
    // An odometer reading needs its day, and only the results page prints the sale's dates.
    mileage: lots.some((l) => saleEndDate(l.auction_dates_text)) ? first((l) => statedMiles(l.raw_fields.Mileage, l.description)) : undefined,
  };
  return Object.fromEntries(Object.entries(out).filter(([, v]) => v !== undefined));
}

// deno-lint-ignore no-explicit-any
type Db = any;
export interface StatedLanding { fields: StatedFields; vin_held_by: string | null; result: WriteResult | null }

/** One specification observation per lot; only blank columns fill. A number another live profile holds stays out of `fields`
 * (the column's unique index would refuse the whole update) and is kept in the observation's raw data. */
export async function landStatedFields(db: Db, vehicleId: string, lots: StatedLot[], opts: {
  writer: string; write: (db: Db, input: ObservationInput) => Promise<WriteResult>; dryRun?: boolean;
}): Promise<StatedLanding> {
  const fields = statedFields(lots);
  const none = { fields, vin_held_by: null, result: null };
  if (!Object.keys(fields).length) return none;
  const car = await db.from("vehicles").select("id,interior_color,vin,mileage").eq("id", vehicleId).maybeSingle();
  if (car.error || !car.data) throw new Error("mccormicks_stated_vehicle_read_failed");
  const blank = (k: string) => car.data[k] == null || String(car.data[k]).trim() === "";
  let heldBy: string | null = null, holderDeleted = false;
  const statedVin = fields.vin;
  if (statedVin && blank("vin")) {
    const other = await vinBlocker(db, vehicleId, statedVin).catch(() => { throw new Error("mccormicks_stated_vin_lookup_failed"); });
    heldBy = other?.id ?? null;
    holderDeleted = other?.deleted ?? false;
    if (heldBy) delete fields.vin;
  }
  const names = Object.keys(fields);
  const fill = names.filter(blank);
  if ((!fill.length && !heldBy) || opts.dryRun) return { fields: Object.fromEntries(fill.map((k) => [k, fields[k as keyof StatedFields]])), vin_held_by: heldBy, result: null };
  const lot = lots.find((l) => fields.vin && l.vin === fields.vin) ?? lots[0];
  const sold = lots.map((l) => saleEndDate(l.auction_dates_text)).find(Boolean);
  const cells = ["Interior Color", "Vin No.", "Mileage"].map((k) => [k, lots.map((l) => l.raw_fields[k]).find(Boolean)]).filter(([, v]) => v);
  const result = await opts.write(db, {
    writer: opts.writer, vehicleId, fields: fields as Record<string, unknown>, testimonyOnly: names.filter((k) => !fill.includes(k)),
    ...(heldBy ? { evidenceOnly: { vin: statedVin } } : {}),
    observationKind: "specification", extractionMethod: "mccormick_stated_v1",
    // The identifier names the lot: the writer's content hash has no vehicle in it. Trust is the source's registered 0.50.
    source: { platform: "mccormicks", url: lot.source_url, trustScore: 0.5, sourceIdentifier: `stated:auctionid:${lot.source_id}` },
    ...(sold ? { observedAt: `${sold}T00:00:00Z` } : {}),
    citationExcerpt: cells.map(([k, v]) => `${k}: ${v}`).join("; "),
    rawData: { stated: Object.fromEntries(cells), ...(heldBy ? { vin: statedVin, vin_held_by: heldBy } : {}) },
  } as ObservationInput);
  if (result.errors.length) throw new Error(`mccormicks_stated_write_failed: ${result.errors[0]}`);
  if (heldBy && holderDeleted) await reportHeldVin(db, { url: lot.source_url, raised_by: opts.writer, vin: statedVin!, heldBy, vehicle_id: vehicleId });
  return { fields, vin_held_by: heldBy, result };
}
