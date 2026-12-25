// A chassis number shorter than 17 characters on a Bonhams lot. vehicles_vin_unique_short_v2 allows one unmerged row per
// (vin, make), and its refusal names no vehicle, so the lot was posted again on every pass of the walk (553 refused writes in
// the 24 hours to 2026-12-25 00:30Z). The holder is looked up here; the lot joins it only when year, make and model all agree:
// two cars can carry one short number, and one number can be two makes' (a car of another make is not a holder at all).
import { findVinHolder } from "../_shared/vinHolder.ts";
import { type Identity, identityConflict } from "../_shared/identityMatch.ts";

// deno-lint-ignore no-explicit-any
type Db = any;
export interface Holder { id: string; year: number | null; make: string | null; model: string | null; vin: string | null }

const norm = (s: unknown) => String(s ?? "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();

/** Words many models of one maker share. "356 coupe" and "911 coupe" agree on nothing. */
const SHARED_WORDS = new Set((
  "coupe roadster saloon sedan convertible cabriolet cabrio drophead fixedhead head fixed fhc dhc spider spyder barchetta targa tourer touring phaeton " +
  "limousine landaulet landaulette estate wagon shooting brake berlina berlinetta fastback hardtop hatchback pickup pick up truck van utility " +
  "torpedo runabout speedster racing race racer competition sports sport special project two three four five seven door seat seater passenger " +
  "series type model mark mk ii iii iv vi phase litre liter hp bhp cc engine engined speed manual automatic coachwork body bodied by the and with " +
  "style in to of for ex new left right hand drive lhd rhd"
).split(" "));

function modelNames(model: string): string[] {
  const all = norm(model).split(" ").filter((w) => w && !SHARED_WORDS.has(w));
  const long = all.filter((w) => w.length > 1);
  return long.length ? long : all.filter((w) => /[a-z]/.test(w)); // "Model T" is told from "Model A" by its letter
}

/** null when the lot is the holder's car; otherwise why it is not, or why that cannot be told. Unlike identityConflict, a missing year or model is no agreement. */
export function shortChassisConflict(holder: Identity, lot: Identity): string | null {
  const conflict = identityConflict(holder, lot);
  if (conflict) return conflict;
  for (const f of ["year", "make", "model"] as const) {
    if (!holder[f] || !lot[f]) return `${f} not stated on the ${lot[f] ? "vehicle" : "lot"}`;
  }
  const a = norm(holder.model), b = norm(lot.model);
  if (a === b) return null;
  const names = modelNames(b);
  return modelNames(a).some((w) => names.includes(w)) ? null : `model ${a} vs ${b}`;
}

/** The title's chassis number goes on after a space ("Chassis no. AR1900C 01713"): what was read is a type prefix, not one car's number. */
export function chassisCutShort(title: string | null | undefined, chassis: string | null | undefined): boolean {
  if (!title || !chassis) return false;
  const text = title.replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;|\u00a0/gi, " ").toUpperCase();
  const at = text.indexOf(chassis.toUpperCase());
  return at >= 0 && /^[\s*]+[A-Z]{0,3}\d[A-Z0-9*./-]*/.test(text.slice(at + chassis.length));
}

/** The one live vehicle of this make that holds the number, or null. Throws on a failed read: "nobody" would post the lot again. */
export async function shortChassisHolder(db: Db, vin: string, make: string | null | undefined): Promise<Holder | null> {
  if (!make) return null;
  const h = await findVinHolder(db, vin);
  if (h.kind === "error") throw new Error(`vin lookup failed: ${h.message}`);
  const ids = h.kind === "live" ? [h.id] : h.kind === "ambiguous" ? h.ids : [];
  if (!ids.length) return null;
  const { data, error } = await db.from("vehicles").select("id,year,make,model,vin").in("id", ids);
  if (error) throw new Error(`vin lookup failed: ${error.message}`);
  // A merged row's keeper may carry another number; it does not hold this one.
  const same = ((data ?? []) as Holder[]).filter((r) => norm(r.make) === norm(make) && r.vin?.toUpperCase() === vin.toUpperCase());
  return same.length === 1 ? same[0] : null;
}

/** The make in a vehicles_vin_unique_short_v2 refusal, as the database stored it (its triggers may change the lot's make); null for any other error. */
export function shortChassisClash(error: { message?: string; details?: string | null } | null | undefined): { make: string | null } | null {
  if (!/vehicles_vin_unique_short/i.test(error?.message ?? "")) return null;
  return { make: error?.details?.match(/\(vin, make\)=\([^,]*, (.*)\) already exists/i)?.[1] ?? null };
}
