// What a stored or live Bonhams lot states about its car: the chassis number on its own catalogue line, and the
// specification block (specBlock.ts). Used by extract-bonhams-typesense for new lots and by
// scripts/data/backfill-bonhams-stated.ts for the ones already held, so both read the same way. The vehicle is already
// known here: a chassis number is a value on it, never the reason it was chosen. Tested in statedLot.test.ts.
import { normalizeVin } from "../_shared/normalizeVehicle.ts";
import { PLACEHOLDER_MILEAGES, toMiles } from "../_shared/odometer.ts";
import type { ObservationInput, WriteResult } from "../_shared/observationWriter.ts";
import { chassisFromLotUrl, isBonhamsNonVehicleLot } from "./lotPage.ts";
import { parseBonhamsSpecs } from "./specBlock.ts";

const LABEL = /^\s*(?:(?:chassis|frame)\s+no\.?|VIN\.?)\s*:?\s*(\S.*?)\s*$/i;
/** As printed: capitals, digits and separators. A sentence, "to be advised" or "Frame no. X" has a lower-case letter. */
const NUMBER = /^[A-Z0-9][A-Z0-9 ./-]{3,24}$/;
const key = (v: string) => v.toUpperCase().replace(/[^A-Z0-9]/g, "");

/** The number on the entry's own "Chassis no." line, as printed. Two different lines name neither. */
export function chassisLine(text: string | null | undefined): string | null {
  const found = new Map<string, string>();
  for (const line of (text ?? "").replace(/\u00a0/g, " ").split(/\r?\n/)) {
    const v = line.match(LABEL)?.[1].replace(/[.,;*]+$/, "").trim();
    if (v) found.set(key(v), v);
  }
  const only = found.size === 1 ? [...found.values()][0] : null;
  return only && NUMBER.test(only) ? only : null;
}

/** The value for vehicles.vin, or null. Short pre-war numbers stay testimony (normalizeVin's 6-character floor), and so
 * does a short number on a 1981+ car, where it is an incomplete VIN. */
export function chassisForVin(printed: string | null, year: number | null): string | null {
  const v = normalizeVin(printed);
  if (!v || !year || (v.match(/\d/g) ?? []).length < 3 || /^(.)\1+$/.test(v)) return null;
  return year >= 1981 && v.length !== 17 ? null : v;
}

export interface BonhamsLot {
  id: string; url: string | null; title: string | null; text: string | null; year: number | null;
  sale_date: string | null; catalog_text?: string | null; footnotes?: string | null;
}
export interface BonhamsStated { vin?: string; engine_type?: string; transmission?: string; mileage?: number }

/** One lot's statements. `printed` keeps the chassis number exactly as the catalogue gives it. */
export function statedLot(lot: BonhamsLot): { fields: BonhamsStated; printed: string | null } {
  if (!lot.text || isBonhamsNonVehicleLot({ title: lot.title, catalogText: lot.catalog_text ?? lot.text, footnotes: lot.footnotes, year: lot.year })) {
    return { fields: {}, printed: null };
  }
  const printed = chassisLine(lot.text);
  const fromUrl = chassisFromLotUrl(lot.url);
  // The lot's own address repeats the number; where both are given and differ, neither is used.
  const agrees = !printed || !fromUrl || key(fromUrl).startsWith(key(printed)) || key(printed).startsWith(key(fromUrl));
  const specs = parseBonhamsSpecs(lot.text);
  const clean = (v: string | null) => v?.replace(/\s*\(see (?:text|below|footnotes?)\)/i, "").trim() || null;
  const miles = specs.odometer && lot.sale_date ? toMiles(specs.odometer) : null;
  const fields = {
    vin: agrees ? chassisForVin(printed, lot.year) : null,
    engine_type: clean(specs.engine),
    transmission: clean(specs.transmission),
    mileage: miles && !PLACEHOLDER_MILEAGES.has(specs.odometer!.value) ? miles : null,
  };
  return { fields: Object.fromEntries(Object.entries(fields).filter(([, v]) => v != null)), printed };
}

/** A car's lots, newest sale first: each value comes from the newest lot that states it. Two different chassis numbers
 * across its lots mean the lots may not be one car, so nothing is taken. */
export function statedCar(lots: BonhamsLot[]): { lot: BonhamsLot; fields: BonhamsStated; printed: string | null; conflict: boolean } | null {
  const read = lots.map((lot) => ({ lot, ...statedLot(lot) })).sort((a, b) => String(b.lot.sale_date ?? "").localeCompare(String(a.lot.sale_date ?? "")));
  if (!read.length) return null;
  const numbers = new Set(read.map((r) => r.printed && key(r.printed)).filter(Boolean));
  if (numbers.size > 1) return { lot: read[0].lot, fields: {}, printed: null, conflict: true };
  const best = read.find((r) => Object.keys(r.fields).length) ?? read[0];
  return { lot: best.lot, fields: best.fields, printed: best.printed, conflict: false };
}

// deno-lint-ignore no-explicit-any
type Db = any;
export interface StatedLanding { fields: BonhamsStated; vin_held_by: string | null; conflict: boolean; result: WriteResult | null }

/** One specification observation for the lot; only blank columns fill. A number another live profile holds stays out of
 * the columns (one refused VIN would lose the whole update) and is kept in the observation's raw data. */
export async function landStatedCar(db: Db, vehicleId: string, lots: BonhamsLot[], opts: {
  writer: string; write: (db: Db, input: ObservationInput) => Promise<WriteResult>; dryRun?: boolean;
}): Promise<StatedLanding> {
  const car = statedCar(lots);
  if (!car || !Object.keys(car.fields).length) return { fields: {}, vin_held_by: null, conflict: car?.conflict ?? false, result: null };
  const { lot, printed } = car, fields: BonhamsStated = { ...car.fields };
  const now = await db.from("vehicles").select("id,vin,engine_type,transmission,mileage").eq("id", vehicleId).maybeSingle();
  if (now.error || !now.data) throw new Error("bonhams_stated_vehicle_read_failed");
  const blank = (k: string) => now.data[k] == null || String(now.data[k]).trim() === "";
  let heldBy: string | null = null;
  const vin = fields.vin;
  if (vin && blank("vin")) {
    const other = await db.from("vehicles").select("id").eq("vin", vin).neq("id", vehicleId).or("status.is.null,status.neq.merged").limit(1);
    if (other.error) throw new Error("bonhams_stated_vin_lookup_failed");
    heldBy = other.data?.[0]?.id ?? null;
    if (heldBy) delete fields.vin;
  }
  const names = Object.keys(fields) as (keyof BonhamsStated)[];
  const fill = names.filter(blank);
  const shown = Object.fromEntries(fill.map((k) => [k, fields[k]])) as BonhamsStated;
  if ((!fill.length && !heldBy) || opts.dryRun) return { fields: shown, vin_held_by: heldBy, conflict: false, result: null };
  const result = await opts.write(db, {
    writer: opts.writer, vehicleId, fields: fields as Record<string, unknown>, testimonyOnly: names.filter((k) => !fill.includes(k)),
    ...(heldBy ? { evidenceOnly: { vin } } : {}),
    observationKind: "specification", extractionMethod: "bonhams_stated_v1",
    // The identifier names the lot: the writer's content hash has no vehicle in it. Trust is the source's registered 0.90.
    source: { platform: "bonhams", url: lot.url, trustScore: 0.9, sourceIdentifier: `stated:${lot.id}` },
    ...(lot.sale_date && Date.parse(lot.sale_date) <= Date.now() ? { observedAt: lot.sale_date } : {}),
    citationExcerpt: [printed && `Chassis no. ${printed}`, fields.engine_type, fields.transmission, fields.mileage && `${fields.mileage} miles`].filter(Boolean).join("; "),
    rawData: { lot_id: lot.id, ...(printed ? { chassis_as_printed: printed } : {}), ...(heldBy ? { vin, vin_held_by: heldBy } : {}) },
  } as ObservationInput);
  if (result.errors.length) throw new Error(`bonhams_stated_write_failed: ${result.errors[0]}`);
  return { fields: shown, vin_held_by: heldBy, conflict: false, result };
}
