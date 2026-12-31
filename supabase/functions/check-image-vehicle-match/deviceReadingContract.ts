/** Disposable PG17 contract: the phone's own reading, through the production TypeScript and the actual
 * ingest_image_observation writer. The photo download is a local stub; no network and no model calls.
 * Invoked only by test_device_reading_writer.sql inside run-db-contracts.sh. */
import { retainDeviceSourceReading, supabaseSubjectStore } from "./subjectService.ts";

const database = Deno.env.get("PGDATABASE"), socket = Deno.env.get("PGHOST");
if (database !== "dm_refinement_device_reading_writer" || !(socket?.startsWith("/tmp/db-contracts.") || Deno.env.get("CI") === "true" && socket === "localhost" && Deno.env.get("PGUSER") === "postgres")) {
  throw new Error("requires the exact disposable local contract database/socket");
}
const psql = Deno.env.get("DB_CONTRACT_PSQL");
if (!psql?.startsWith("/") || !psql.endsWith("/psql")) throw new Error("requires the harness-selected installed psql binary");
const literal = (value: unknown) => value === null ? "NULL" : `'${String(value).replaceAll("'", "''")}'`;
async function sql(query: string): Promise<any> {
  const result = await new Deno.Command(psql!, { args: ["-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-c", query], stdout: "piped", stderr: "piped" }).output();
  if (!result.success) throw new Error(new TextDecoder().decode(result.stderr));
  const text = new TextDecoder().decode(result.stdout).trim(); return text ? JSON.parse(text) : null;
}
const allowedTables = new Set(["device_reading_scenario", "vehicle_images", "reattribution_audit", "image_observations", "emergent_vehicle_clusters"]);
const path = (row: any, field: string) => field.split(/->>?/).reduce((value, key) => value?.[key], row);
class Query {
  filters: Array<(row: any) => boolean> = []; orders: Array<[string, boolean]> = []; start = 0; end = Infinity;
  constructor(private table: string) { if (!allowedTables.has(table)) throw new Error(`unexpected table ${table}`); }
  select(_columns: string) { return this; }
  eq(field: string, value: unknown) { this.filters.push(row => path(row, field) === value); return this; }
  is(field: string, _value: null) { this.filters.push(row => path(row, field) == null); return this; }
  in(field: string, values: unknown[]) { this.filters.push(row => values.includes(path(row, field))); return this; }
  or(expression: string) {
    const namespace = expression.includes("device_privacy_v1") ? "device_privacy_v1" : "visual_subjects_v1";
    this.filters.push(row => row.superseded_by === null || row.confidence_basis?.[namespace]?.state === "withdrawn"); return this;
  }
  order(field: string, options: { ascending: boolean }) { this.orders.push([field, options.ascending]); return this; }
  limit(value: number) { this.end = this.start + value - 1; return this; }
  range(start: number, end: number) { this.start = start; this.end = end; return this; }
  single() { return this.then(result => ({ ...result, data: result.data.length === 1 ? result.data[0] : null }), reason => { throw reason; }); }
  then(resolve: (result: any) => any, reject: (reason: unknown) => any) {
    return sql(`SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]') FROM public.${this.table} t`).then((rows: any[]) => ({
      data: rows.filter(row => this.filters.every(test => test(row))).sort((a, b) => {
        for (const [field, ascending] of this.orders) if (a[field] !== b[field]) return (a[field] < b[field] ? -1 : 1) * (ascending ? 1 : -1);
        return 0;
      }).slice(this.start, this.end + 1), error: null,
    })).then(resolve, reject);
  }
}
const client = {
  from: (table: string) => new Query(table),
  async rpc(name: string, args: Record<string, any>) {
    if (name !== "ingest_image_observation") throw new Error(`unexpected RPC ${name}`);
    try {
      const parameters = Object.entries(args).map(([key, value]) => {
        if (!/^p_[a-z_]+$/.test(key)) throw new Error("unexpected argument");
        return `${key} => ${literal(typeof value === "object" && value !== null ? JSON.stringify(value) : value)}`;
      }).join(",");
      return { data: await sql(`SELECT to_jsonb(public.${name}(${parameters}))`), error: null };
    } catch (error) { return { data: null, error }; }
  },
};
function assert(value: unknown, message: string): asserts value { if (!value) throw new Error(message); }
function equal(a: unknown, b: unknown, message: string) { assert(JSON.stringify(a) === JSON.stringify(b), `${message}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`); }
const photos: Array<{ id: string; owner_id: string; bytes_hex: string }> = (await client.from("device_reading_scenario").select("*").order("n", { ascending: true })).data;
const owner = photos[0].owner_id;
const originals = new Map(photos.map(p => [p.id, Uint8Array.from(p.bytes_hex.match(/../g)!, h => parseInt(h, 16))]));
const live = new Map<string, any>((await client.from("vehicle_images").select("*")).data.map((row: any) => [row.id, row]));
globalThis.fetch = (async (url: any) => {
  await new Promise(done => setTimeout(done, 40));
  const id = [...live.values()].find(row => row.image_url === String(url))?.id;
  return new Response(originals.get(id)!, { headers: { "Content-Type": "image/jpeg" } });
}) as typeof fetch;

// The phone's own clock: read well before the call, and never moved by these tests.
const phoneRead = new Date(Date.now() - 60 * 60_000).toISOString();
const receipt = (id: string, change = {}) => ({ method: "device_privacy_v1", purpose: "own_private_visual_subjects", policy_version: 1,
  owner_user_id: owner, source_sha256: live.get(id).file_hash, source_byte_length: originals.get(id)!.byteLength, observed_at: phoneRead,
  classifier_revision: 2, face_revision: 3, os_major: 26, classifier_completed: true, face_completed: true, pixels_eligible: true,
  clutter: false, personal: false, prominent_face: false, is_vehicle: true, max_core_confidence: 0.8, total_vehicle_confidence: 0.8,
  face_threshold: 0.045, labels: [{ identifier: "car", confidence: 0.8 }], decode: { contract: "imageio_thumbnail_512_v1", max_pixel: 512,
    orientation_applied: true, input_sha256: "b".repeat(64), width: 1, height: 1, byte_length: 4 }, ...change });
const request = (ids: string[], change: Record<string, any> = {}): any => ({ user_id: owner, image_ids: ids,
  expected_source_hashes: Object.fromEntries(ids.map(id => [id, live.get(id).file_hash])),
  identity_run_id: crypto.randomUUID(), identity_method_version: "vehicle-identity-context-fold-v3:vision-1",
  observations: ids.map(id => ({ image_id: id, read_at: phoneRead, is_vehicle: true, is_document: false, labels: ["car"], vin_candidates: [] })),
  device_privacy_receipts: Object.fromEntries(ids.map(id => [id, receipt(id, change[id])])) });
const store = supabaseSubjectStore(client);
const written = async (id: string) => (await client.from("image_observations").select("*").eq("image_id", id)).data as any[];
const [first, a, b, c, d, e, newer] = photos.map(p => p.id);

// The read stamped before the download is what the function sent before; the actual writer refuses it.
const early = await retainDeviceSourceReading(store, request([first]), new Date()) as any;
equal([early.status, early.refusal_detail], ["refused", "subject_privacy_storage_failed"], "a capture newer than its read stays refused");
equal((await written(first)).length, 0, "the refused read wrote nothing");
const kept = await retainDeviceSourceReading(store, request([first])) as any;
equal([kept.status, kept.persisted_image_ids], ["reading_retained", [first]], "the same photo is kept once the read follows the capture");
const envelope = (await written(first)).find(row => row.observed_by === "device_privacy_v1").confidence_basis.device_privacy_v1.envelope;
assert(Date.parse(envelope.inputs[0].captured_at) <= Date.parse(envelope.read_at), "the kept read follows its capture");
equal(envelope.native.observed_at, phoneRead, "the phone's observation time is kept as sent");

// The writer names the clock as its reason when only the capture time is later than the read.
const late = structuredClone(envelope); late.inputs[0].captured_at = new Date(Date.parse(late.read_at) + 1).toISOString();
const refusedLate = await client.rpc("ingest_image_observation", { p_image_id: first, p_vehicle_id: null, p_role: "part", p_confidence: 0,
  p_observed_by: "device_privacy_v1", p_agent_version: "device_privacy_v1", p_layer_version: {}, p_is_high_confidence_subject: false,
  p_confidence_basis: { device_privacy_v1: { envelope: late, state: "active" } } });
assert(String(refusedLate.error).includes("lacks an exact captured original"), "one millisecond late is refused by the writer itself");

const three = await retainDeviceSourceReading(store, request([a, b, c])) as any;
equal([three.status, three.persisted_image_ids], ["reading_retained", [a, b, c]], "three photos with three receipts");
for (const id of [a, b, c]) equal((await written(id)).map(row => row.observed_by).sort(), ["device_privacy_v1", "visual_subject_reading_v1"], "one receipt and one reading each");

const mixed = await retainDeviceSourceReading(store, request([d, newer, e], { [newer]: { os_major: 27 } })) as any;
equal([mixed.status, mixed.refused_image_ids], ["refused", [newer]], "the held photo is named");
for (const id of [d, newer, e]) equal((await written(id)).length, 0, "the refused group wrote nothing");
const mates = await retainDeviceSourceReading(store, request([d, e])) as any;
equal([mates.status, mates.persisted_image_ids], ["reading_retained", [d, e]], "its group-mates are kept when sent without it");
console.log("PASS phone reading -> actual writer: late capture refused, read after capture kept, three receipts kept, held photo named");
