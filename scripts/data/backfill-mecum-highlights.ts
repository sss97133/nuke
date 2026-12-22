/** One-off: read the highlights line already stored in each Mecum car's description ("5.0L, 18,060 Miles") into its spec
 * columns. No page is fetched and no model is called; new lots already land parsed (extract-mecum/highlights.ts).
 *   deno run --no-check --node-modules-dir=none --allow-all scripts/data/backfill-mecum-highlights.ts \
 *     --ids <ndjson of {id}> --state <file outside git> [--limit 100] [--only id,id] [--apply]
 * Each car gets one observation citing its lot, dated to the end of that lot's sale; only blank columns are filled, a
 * column that already holds a value is left as it is. A column holding the whole line as an engine is corrected first
 * (correct_vehicle_text_field keeps the old value). Waits while auctions close. Without --apply it counts and writes nothing. */
import { createClient } from "npm:@supabase/supabase-js@2";
import { highlightsFromDescription, parseLotHighlights } from "../../supabase/functions/extract-mecum/highlights.ts";
import { mecumLotKey } from "../../supabase/functions/extract-mecum/lotUrl.ts";
import { writeObservation } from "../../supabase/functions/_shared/observationWriter.ts";

const args = Deno.args;
const opt = (n: string, d = "") => { const i = args.indexOf(`--${n}`); return i < 0 ? d : args[i + 1]; };
const apply = args.includes("--apply"), limit = Number(opt("limit", "100")), stateFile = opt("state");
const url = Deno.env.get("SUPABASE_URL") || Deno.env.get("VITE_SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!url || !key || !stateFile || !(opt("ids") || opt("only"))) throw new Error("needs --ids or --only, --state, and the service key (dotenvx run)");
const db = createClient(url, key, { auth: { persistSession: false } });
const WRITER = "backfill-mecum-highlights", CHUNK = 50, PARALLEL = 5;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const blank = (v: unknown) => v === null || v === undefined || String(v).trim() === "";
// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

async function read<T>(what: string, run: () => PromiseLike<{ data: T | null; error: { message: string } | null }>): Promise<T> {
  for (let t = 0; ; t++) {
    const { data, error } = await run();
    if (!error) return data as T;
    if (t === 3) throw new Error(`${what}: ${error.message}`);
    await sleep(5000 * (t + 1));
  }
}

const only = opt("only") ? opt("only").split(",") : null;
const ids: string[] = only ?? (await Deno.readTextFile(opt("ids"))).split("\n").filter(Boolean).map((l) => JSON.parse(l).id);
let at = 0;
if (!only) try { at = JSON.parse(await Deno.readTextFile(stateFile)).at; } catch (e) { if (!(e instanceof Deno.errors.NotFound)) throw e; }
const total: Record<string, number> = {};
const add = (k: string, n = 1) => { total[k] = (total[k] ?? 0) + n; };

async function correct(car: Row, field: string, value: string | null, line: string, lot: string) {
  add(`correct_${field}`);
  if (!apply) { car[field] = value; return; }
  const { data, error } = await db.rpc("correct_vehicle_text_field", {
    p_vehicle_id: car.id, p_field: field, p_expected: car[field], p_value: value,
    p_source: { type: "listing", ref: lot, title: `Mecum lot highlights: ${line}`, asserted_by: WRITER },
    p_reason: "The column held the lot's whole highlights line or a number from the model name, not this value.",
  });
  if (error || data?.status !== "corrected") throw new Error(`correct ${field}: ${error?.message ?? data?.status}`);
  car[field] = value;
}

async function land(car: Row, sales: Map<string, string>) {
  const line = highlightsFromDescription(car.description);
  const lot = car.discovery_url || car.listing_url;
  if (!line || !lot) { add("no_line"); return; }
  const h = parseLotHighlights(line);
  for (const f of ["engine_type", "engine_size"]) {
    const held = car[f];
    if (!blank(held) && held !== h.engine && line.startsWith(held) && parseLotHighlights(held).engine !== held) await correct(car, f, h.engine, line, lot);
  }
  // "BMW 325ci" was read as 325 cubic inches.
  const badge = String(car.model ?? "").match(/^(\d{3})ci\b/i)?.[1];
  if (badge && car.engine_displacement === badge && h.displacement) await correct(car, "engine_displacement", h.displacement, line, lot);

  const soldOn = sales.get(`${car.id}|${mecumLotKey(lot)}`);
  const fields: Row = Object.fromEntries(Object.entries({
    engine_type: h.engine, engine_size: h.engine, engine_displacement: h.displacement, horsepower: h.horsepower,
    transmission: h.transmission, mileage: soldOn ? h.mileage : null,
  }).filter(([, v]) => v !== null));
  if (h.mileage !== null && !soldOn) add("mileage_without_sale_date");
  if (!Object.keys(fields).length) { add("nothing_stated"); return; }
  const held = Object.keys(fields).filter((k) => !blank(car[k]));
  for (const k of Object.keys(fields)) if (!held.includes(k)) add(`blank_${k}`);
  if (held.length === Object.keys(fields).length) { add("already_full"); return; }
  add("to_land");
  if (!apply) return;
  const r = await writeObservation(db, {
    writer: WRITER, vehicleId: car.id, fields, testimonyOnly: held, observationKind: "specification",
    // The identifier keeps two lots with the same words apart: the content hash has no vehicle in it.
    source: { platform: "mecum", url: lot, trustScore: 0.7, sourceIdentifier: `highlights:${mecumLotKey(lot)}` },
    extractionMethod: "mecum_highlights_v1", observedAt: soldOn ? `${soldOn}T00:00:00Z` : undefined, citationExcerpt: line,
  });
  if (r.errors.length) throw new Error(r.errors[0]);
  add(r.duplicate ? "observation_already_there" : "observations");
  add("columns_filled", r.gapFilled.length);
}

const end = Math.min(ids.length, at + (only ? ids.length : limit));
let failed = 0;
while (at < end) {
  while (apply && await read("yield", () => db.rpc("auction_close_yield", { p_job: "model-fold-tick" }))) {
    console.log(new Date().toISOString(), "auctions closing, waiting"); await sleep(120_000);
  }
  const part = ids.slice(at, Math.min(at + CHUNK, end));
  const [cars, events] = await Promise.all([
    read<Row[]>("vehicles", () => db.from("vehicles").select("id,model,description,discovery_url,listing_url,engine_type,engine_size,engine_displacement,horsepower,transmission,mileage").in("id", part).is("deleted_at", null)),
    read<Row[]>("vehicle_events", () => db.from("vehicle_events").select("vehicle_id,source_url,ends:metadata->>sale_ends_on").eq("source_platform", "mecum").in("vehicle_id", part)),
  ]);
  const sales = new Map(events.filter((e) => e.source_url && /^\d{4}-\d{2}-\d{2}$/.test(e.ends ?? "") && Date.parse(e.ends) <= Date.now()).map((e) => [`${e.vehicle_id}|${mecumLotKey(e.source_url)}`, e.ends]));
  let bad = 0;
  for (let i = 0; i < cars.length; i += PARALLEL) {
    await Promise.all(cars.slice(i, i + PARALLEL).map((c) => land(c, sales).catch((e) => { bad++; add("failed"); console.log(c.id, String(e.message ?? e).slice(0, 200)); })));
  }
  add("cars", cars.length);
  failed = bad > CHUNK / 5 ? failed + 1 : 0;
  if (failed === 3) throw new Error(`stopped at ${at}: three bad chunks in a row`);
  at += part.length;
  if (apply && !only) await Deno.writeTextFile(stateFile, JSON.stringify({ at }));
  if ((at / CHUNK) % 20 === 0) console.log(new Date().toISOString(), at, JSON.stringify(total));
}
console.log(JSON.stringify({ apply, at, ...total }));
