/** One-off: a VIN that Bonhams or McCormick's stated and another vehicle held was kept only in the observation's raw block
 * (raw.vin, raw.vin_held_by). This lands it as the pending field_evidence row the writer now writes itself, which files
 * the pair for the held-VIN reader (migration 20261223140000). No page is fetched and no vehicle column is written.
 *   deno run --no-check --node-modules-dir=none --allow-all scripts/data/land-held-vin-evidence.ts --ids <ndjson of {id}> [--from 0] [--limit 5000] [--apply]
 * --file-only skips the landing and files pairs for VIN evidence the named vehicles already carry (any source).
 * Safe to repeat: the evidence key and the pair key both ignore a second copy. Without --apply it only counts. */
import { createClient } from "npm:@supabase/supabase-js@2";
import { withWriterHeader, writeFieldEvidence } from "../../supabase/functions/_shared/observationWriter.ts";

const args = Deno.args;
const opt = (n: string, d = "") => { const i = args.indexOf(`--${n}`); return i < 0 ? d : args[i + 1]; };
const apply = args.includes("--apply"), fileOnly = args.includes("--file-only"), from = Number(opt("from", "0")), limit = Number(opt("limit", "5000"));
const url = Deno.env.get("SUPABASE_URL") || Deno.env.get("VITE_SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!url || !key || !opt("ids")) throw new Error("needs --ids and the service key (dotenvx run)");
const db = withWriterHeader(createClient(url, key, { auth: { persistSession: false } }), "land-held-vin-evidence");
const SOURCES: Record<string, { platform: string; trustScore: number }> = {
  bonhams_stated_v1: { platform: "bonhams", trustScore: 0.9 }, mccormick_stated_v1: { platform: "mccormicks", trustScore: 0.5 },
};
const ids: string[] = (await Deno.readTextFile(opt("ids"))).split("\n").filter(Boolean).map((l) => JSON.parse(l).id).slice(from, from + limit);
const n = { cars: 0, held: 0, seventeen: 0, evidence_new: 0, pairs_filed: 0 };
const CHUNK = 100, PARALLEL = 4;
// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

async function chunk(part: string[]) {
  if (fileOnly) {
    n.cars += part.length;
    if (!apply) return;
    const { data, error } = await db.rpc("file_held_vin_pairs", { p_vehicles: part });
    if (error) throw new Error(`file_held_vin_pairs: ${error.message}`);
    n.pairs_filed += Number(data);
    return;
  }
  const { data, error } = await db.from("vehicle_observations")
    .select("vehicle_id,source_url,extraction_method,vin:extraction_metadata->raw->>vin,held:extraction_metadata->raw->>vin_held_by")
    .in("vehicle_id", part).eq("kind", "specification").in("extraction_method", Object.keys(SOURCES)).eq("is_superseded", false).limit(1000);
  if (error) throw new Error(`vehicle_observations: ${error.message}`);
  if (data.length === 1000) throw new Error("observation page full; lower CHUNK");
  n.cars += part.length;
  for (const r of (data as Row[]).filter((r) => r.vin && r.held)) {
    n.held++;
    if (r.vin.length === 17) n.seventeen++;
    if (apply) n.evidence_new += (await writeFieldEvidence(db, r.vehicle_id, { ...SOURCES[r.extraction_method], url: r.source_url }, { vin: r.vin }, r.extraction_method)).length;
  }
}
for (let i = 0; i < ids.length; i += CHUNK * PARALLEL) {
  await Promise.all(Array.from({ length: PARALLEL }, (_, k) => ids.slice(i + k * CHUNK, i + (k + 1) * CHUNK)).filter((p) => p.length).map(chunk));
}
console.log(JSON.stringify({ apply, from, ...n }));
