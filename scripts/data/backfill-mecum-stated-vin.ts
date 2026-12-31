/** One-off: the VIN or serial a stored Mecum lot page states (post.vinSerial), for cars whose vin is blank. The page is the
 * body already in listing_page_snapshots; nothing is fetched. Only the VIN is taken: never the engine or frame number.
 *   deno run --no-check --node-modules-dir=none --allow-all scripts/data/backfill-mecum-stated-vin.ts \
 *     --cars <ndjson of {id,url,snap,path,fetched_at}> --state <file outside git> [--out <ndjson>] [--limit 500] [--apply]
 * A page whose year or make is not the car's writes nothing. A number another car holds lands as evidence only, which files
 * the pair for the held-VIN reader when it is a full VIN. Waits while auctions close. Without --apply it reads and counts. */
import { createClient } from "npm:@supabase/supabase-js@2";
import { writeObservation } from "../../supabase/functions/_shared/observationWriter.ts";
import { decodeSnapshotStorageText } from "../../supabase/functions/_shared/snapshotStorageBody.ts";
import { sameIdentityValue } from "../../supabase/functions/extract-mecum/identityFill.ts";
import { mecumLotKey } from "../../supabase/functions/extract-mecum/lotUrl.ts";
import { postFromFlight } from "../../supabase/functions/extract-mecum/rscPost.ts";
import { realVin } from "../../supabase/functions/extract-mecum/statedVin.ts";

const args = Deno.args;
const opt = (n: string, d = "") => { const i = args.indexOf(`--${n}`); return i < 0 ? d : args[i + 1]; };
const apply = args.includes("--apply"), limit = Number(opt("limit", "500")), stateFile = opt("state"), outFile = opt("out");
const url = Deno.env.get("SUPABASE_URL") || Deno.env.get("VITE_SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!url || !key || !stateFile || !opt("cars")) throw new Error("needs --cars, --state and the service key (dotenvx run)");
const db = createClient(url, key, { auth: { persistSession: false } });
const CHUNK = 40, PARALLEL = 5;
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
const cars: Row[] = (await Deno.readTextFile(opt("cars"))).split("\n").filter(Boolean).map((l) => JSON.parse(l));
let at = 0;
try { at = JSON.parse(await Deno.readTextFile(stateFile)).at; } catch (e) { if (!(e instanceof Deno.errors.NotFound)) throw e; }
const total: Record<string, number> = {};
const add = (k: string, n = 1) => { total[k] = (total[k] ?? 0) + n; };
// Two names of one maker: the page prints the badge, the vehicle row our canonical make.
const MAKER: Record<string, string> = { datsun: "nissan", "american motors": "amc" };
const maker = (m: string) => MAKER[m.trim().toLowerCase()] ?? m;
const term = (post: Row, k: string): string | null => post?.[k]?.edges?.[0]?.node?.name ?? null;

/** The lot object of either page generation, the same two places parseNextData reads. */
function lotPost(html: string): Row | null {
  const m = html.match(/<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]*?)<\/script>/);
  if (!m) return postFromFlight(html);
  try { return JSON.parse(m[1])?.props?.pageProps?.post ?? null; } catch { return null; }
}

async function stated(c: Row): Promise<Row> {
  const body = await read<Blob>("snapshot body", () => db.storage.from("listing-snapshots").download(c.path));
  const post = lotPost(await decodeSnapshotStorageText(new Uint8Array(await body.arrayBuffer()), c.path));
  if (!post) return { skip: "page_without_lot" };
  const vin = realVin(post.vinSerial);
  if (!vin) return { skip: post.vinSerial ? "placeholder" : "page_states_none", raw: post.vinSerial };
  const title = /^(\d{4})\s+(\S+)/.exec(post.title ?? "");
  return { vin, year: term(post, "lotYears") ?? title?.[1], make: term(post, "makes") ?? title?.[2], title: post.title };
}

async function land(c: Row, car: Row, s: Row) {
  const vin = s.vin.toUpperCase().replace(/\s+/g, "");
  if (!s.year || !s.make || !car.year || !car.make) return "identity_unknown";
  if (!sameIdentityValue("year", car.year, s.year)) return "year_differs";
  if (!sameIdentityValue("make", maker(car.make), maker(s.make))) return "make_differs";
  const other = await read<Row[]>("vin holder", () => db.from("vehicles").select("id,make")
    .in("vin", [...new Set([vin, s.vin.trim(), vin.replace(/[^A-Z0-9]/g, "")])]).neq("id", c.id)
    .or("status.is.null,status.neq.merged").limit(5));
  // Short serials repeat across makes (the unique index is vin + make); a full VIN names one car.
  const held = other.some((o) => vin.length >= 11 || sameIdentityValue("make", o.make ?? "", car.make));
  if (apply) {
    const r = await writeObservation(db, {
      writer: "backfill-mecum-stated-vin", vehicleId: c.id, fields: held ? {} : { vin }, ...(held ? { evidenceOnly: { vin } } : {}),
      observationKind: "specification", extractionMethod: "mecum_stated_vin_v1", observedAt: c.fetched_at,
      // A merge leaves snapshot-keyed rows behind and refuses a duplicate that holds one, so a held car names its page in raw.
      ...(held ? {} : { sourceSnapshotId: c.snap }),
      source: { platform: "mecum", url: c.url, trustScore: 0.8, sourceIdentifier: `stated-vin:${mecumLotKey(c.url)}` },
      citationExcerpt: `VIN / Serial: ${s.vin}`, rawData: { vin_as_printed: s.vin, snapshot_id: c.snap, title: s.title, ...(held ? { vin, vin_held_by: other[0].id } : {}) },
    });
    if (r.errors.length) throw new Error(r.errors[0]);
    if (r.evidenceIds.length) add("evidence_rows", r.evidenceIds.length);
    if (r.gapFilled.includes("vin")) add("columns_filled");
  }
  return `${held ? "held" : "free"}_${vin.length === 17 ? "17" : "short"}`;
}

const end = Math.min(cars.length, at + limit);
let failed = 0;
while (at < end) {
  while (apply && await read("yield", () => db.rpc("auction_close_yield", { p_job: "model-fold-tick" }))) {
    console.log(new Date().toISOString(), "auctions closing, waiting"); await sleep(120_000);
  }
  const part = cars.slice(at, Math.min(at + CHUNK, end));
  const now = new Map((await read<Row[]>("vehicles", () => db.from("vehicles").select("id,vin,year,make").in("id", part.map((c) => c.id))
    .is("deleted_at", null).is("merged_into_vehicle_id", null))).map((v) => [v.id, v]));
  let bad = 0;
  const seen = new Set<string>(), later: [Row, Row, Row][] = [];
  const settle = async (c: Row, car: Row, s: Row) => {
    let what: string;
    try { what = await land(c, car, s); } catch (e) { bad++; what = "failed"; console.log(c.id, String((e as Error).message ?? e).slice(0, 200)); }
    add(what);
    if (outFile) await Deno.writeTextFile(outFile, JSON.stringify({ id: c.id, what, vin: s.vin, page: `${s.year} ${s.make}`, car: `${car.year} ${car.make}`, url: c.url }) + "\n", { append: true });
  };
  for (let i = 0; i < part.length; i += PARALLEL) {
    await Promise.all(part.slice(i, i + PARALLEL).map(async (c) => {
      const car = now.get(c.id);
      if (!car || car.vin) return add(car ? "has_vin_now" : "gone");
      let s: Row;
      try { s = await stated(c); } catch (e) { bad++; add("read_failed"); console.log(c.id, String((e as Error).message ?? e).slice(0, 200)); return; }
      if (s.skip) return add(s.skip);
      // Two cars stating one number never run side by side: the second must see the first one's column.
      const v = s.vin.toUpperCase().replace(/\s+/g, "");
      if (seen.has(v)) { later.push([c, car, s]); return; }
      seen.add(v);
      await settle(c, car, s);
    }));
  }
  for (const l of later) await settle(...l);
  add("cars", part.length);
  failed = bad > CHUNK / 5 ? failed + 1 : 0;
  if (failed === 3) throw new Error(`stopped at ${at}: three bad chunks in a row`);
  at += part.length;
  if (apply) await Deno.writeTextFile(stateFile, JSON.stringify({ at }));
}
console.log(JSON.stringify({ apply, at, ...total }));
