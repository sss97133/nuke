// The real handler with a reader's classification that carries a full VIN: whose car does the photo file on when the VIN's
// holder is live, merged or deleted? attribute_testimony refuses here, so nothing after the filing runs.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { vehicleRest } from "../_shared/fakeVehicleRest.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_photo_held_vin_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.delete("SUPABASE_SECRET_KEYS");

const VIN = "1HGCM82633A004352"; // the published check-digit example
const DEAD = "22222222-2222-4222-8222-222222222222", LIVE = "11111111-1111-4111-8111-111111111111", IMAGE = "10000000-0000-4000-8000-000000000001";
const image_url = `${base}/image.jpg`;
let db = fakeVehicleDb([]), row: any, filings: any[] = [];
const vehicles = vehicleRest(() => db, (req) => { throw new Error(`unexpected request ${req.method} ${req.url}`); });
globalThis.fetch = (async (input: any, init?: any) => {
  const req = new Request(input, init), path = new URL(req.url).pathname.replace("/rest/v1/", "");
  if (path === "vehicles" || path === "rpc/vehicle_merge_terminal") return await vehicles(req);
  if (path === "vehicle_images") {
    if (req.method === "GET") return Response.json(req.headers.get("accept")?.includes("vnd.pgrst.object") ? row : [row]);
    Object.assign(row, await req.json(), { updated_at: new Date().toISOString() });
    return Response.json([row]);
  }
  if (path === "rpc/attribute_testimony") { filings.push(await req.json()); return Response.json({ success: false, error: "fixture_refusal" }); }
  return Response.json(path.startsWith("rpc/") ? null : []);
}) as typeof fetch;
let handler!: (req: Request) => Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import("./index.ts");
(Deno as any).serve = serve;

async function photo(vehicleRows: any[], terminals: Record<string, string | null> = {}) {
  db = fakeVehicleDb(vehicleRows, { terminals });
  filings = [];
  row = { id: IMAGE, image_url, vehicle_id: null, user_id: null, updated_at: "2026-11-01T12:00:00Z", ai_scan_metadata: {}, is_external: true };
  const res = await handler(new Request(`${base}/functions/v1/photo-pipeline-orchestrator`, { method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ image_id: IMAGE, image_url, vehicle_id: null, reader: "fixture", classification_raw: { image_type: "vin_plate", image_medium: "photograph",
      confidence: 0.95, is_automotive: true, description: "A VIN plate.", vin_detected: VIN, vehicle_hints: {}, vehicle_fields: [], text_lines: [{ text: VIN, confidence: 0.95 }] } }) }));
  const body = await res.json();
  assertEquals([res.status, body.success], [200, true], JSON.stringify(body));
  return filings.map((f) => [f.p_target_vehicle_id, f.p_signal]);
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

test("a photographed VIN files the photo on the live vehicle that holds it", async () => {
  assertEquals(await photo([{ id: LIVE, vin: VIN, status: "active" }]), [[LIVE, "vin_in_frame"]]);
});
test("a VIN only a deleted vehicle holds files the photo nowhere", async () => {
  assertEquals(await photo([{ id: DEAD, vin: VIN, status: "inactive", deleted_at: "2026-03-10T00:00:00Z" }]), []);
});
test("a VIN on a merged vehicle files the photo on its keeper", async () => {
  assertEquals(await photo([{ id: DEAD, vin: VIN, status: "merged", merged_into_vehicle_id: LIVE }, { id: LIVE, status: "active" }], { [DEAD]: LIVE }), [[LIVE, "vin_in_frame"]]);
});
