/** One-off: interior colour, pre-1981 chassis number and prose-confirmed mileage from the McCormick's lots already stored,
 * read by the same function the live intake uses (_shared/mccormickStated.ts). No page is fetched, no model is called.
 *   deno run --no-check --node-modules-dir=none --allow-all scripts/data/backfill-mccormick-stated.ts \
 *     --ids <ndjson of {id}> --state <file outside git> [--limit 100] [--only id,id] [--apply]
 * A car with several lots reads its latest one. Waits while auctions close. Without --apply it counts and writes nothing. */
import { createClient } from "npm:@supabase/supabase-js@2";
import { landStatedFields, saleEndDate } from "../../supabase/functions/_shared/mccormickStated.ts";
import { writeObservation } from "../../supabase/functions/_shared/observationWriter.ts";

const args = Deno.args;
const opt = (n: string, d = "") => { const i = args.indexOf(`--${n}`); return i < 0 ? d : args[i + 1]; };
const apply = args.includes("--apply"), limit = Number(opt("limit", "100")), stateFile = opt("state");
const url = Deno.env.get("SUPABASE_URL") || Deno.env.get("VITE_SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!url || !key || !stateFile || !(opt("ids") || opt("only"))) throw new Error("needs --ids or --only, --state, and the service key (dotenvx run)");
const db = createClient(url, key, { auth: { persistSession: false } });
const SOURCE = "006f01c3-e5fb-44f5-ab40-e55b0654de1c", CHUNK = 40, PARALLEL = 5;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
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

/** The latest dated lot's pages (results page first, then its detail page); an undated lot only when nothing is dated. */
function latestLot(rows: Row[]): Row[] {
  const lots = new Map<string, Row[]>();
  for (const r of rows) {
    const lot = r.structured_data;
    if (lot?.source_id && lot.raw_fields) lots.set(lot.source_id, [...(lots.get(lot.source_id) ?? []), lot]);
  }
  const day = (l: Row[]) => l.map((x) => saleEndDate(x.auction_dates_text)).find(Boolean) ?? "";
  const best = [...lots.values()].sort((a, b) => day(b).localeCompare(day(a)))[0] ?? [];
  return best.sort((a, b) => Number(Boolean(b.auction_dates_text)) - Number(Boolean(a.auction_dates_text)));
}

const end = Math.min(ids.length, at + (only ? ids.length : limit));
let failed = 0;
while (at < end) {
  while (apply && await read("yield", () => db.rpc("auction_close_yield", { p_job: "model-fold-tick" }))) {
    console.log(new Date().toISOString(), "auctions closing, waiting"); await sleep(120_000);
  }
  const part = ids.slice(at, Math.min(at + CHUNK, end));
  const [cars, rows] = await Promise.all([
    read<Row[]>("vehicles", () => db.from("vehicles").select("id").in("id", part).is("deleted_at", null).is("merged_into_vehicle_id", null)),
    read<Row[]>("vehicle_observations", () => db.from("vehicle_observations").select("id,vehicle_id,structured_data").eq("source_id", SOURCE)
      .eq("kind", "listing").eq("is_superseded", false).in("vehicle_id", part).limit(1000)),
  ]);
  if (rows.length === 1000) throw new Error("observation page full; lower CHUNK");
  let bad = 0;
  const land = async (car: Row, lots: Row[]) => {
    // deno-lint-ignore no-explicit-any
    const r = await landStatedFields(db, car.id, lots as any, { writer: "backfill-mccormick-stated", write: writeObservation, dryRun: !apply });
    for (const k of Object.keys(r.fields)) add(`stated_${k}`);
    if (r.vin_held_by) add("vin_held_by_another_profile");
    if (r.result) { add(r.result.duplicate ? "observation_already_there" : "observations"); add("columns_filled", r.result.gapFilled.length); }
    if (only) console.log(car.id, JSON.stringify({ fields: r.fields, held: r.vin_held_by, filled: r.result?.gapFilled }));
  };
  const todo = cars.map((c) => ({ car: c, lots: latestLot(rows.filter((r) => r.vehicle_id === c.id)) }));
  while (todo.length) {
    // Two profiles stating one number never run side by side: the second must see the first one's column.
    const vins = new Set<string>(), group: typeof todo = [];
    for (let i = 0; i < todo.length && group.length < PARALLEL;) {
      const vin = todo[i].lots.map((l) => l.vin).find(Boolean);
      if (vin && vins.has(vin)) { i++; continue; }
      if (vin) vins.add(vin);
      group.push(...todo.splice(i, 1));
    }
    await Promise.all(group.map(({ car, lots }) => land(car, lots).catch((e) => { bad++; add("failed"); console.log(car.id, String(e.message ?? e).slice(0, 200)); })));
  }
  add("cars", cars.length);
  failed = bad > CHUNK / 5 ? failed + 1 : 0;
  if (failed === 3) throw new Error(`stopped at ${at}: three bad chunks in a row`);
  at += part.length;
  if (apply && !only) await Deno.writeTextFile(stateFile, JSON.stringify({ at }));
}
console.log(JSON.stringify({ apply, at, ...total }));
