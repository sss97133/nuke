import { strict as assert } from "node:assert";
import { ingestBatLive } from "./batLive.ts";
import fixture from "../_shared/batLiveEvents.fixture.json" with { type: "json" };
import { BatLiveBuffer, type BatLiveFrame } from "../_shared/batLiveEvents.ts";

const saved = [Deno.env.get("SUPABASE_URL"), Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")];
Deno.env.set("SUPABASE_URL", "https://db.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-key");
let handler: (req: Request) => Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (fn: typeof handler) => { handler = fn; };
await import("./index.ts");
Deno.serve = serve;

Deno.test("native bidder link reaches the existing source-bound RPC through the actual HTTP intake", async () => {
  Deno.env.set("SUPABASE_URL", "https://db.test");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-key");
  const original = globalThis.fetch;
  const monitor = "00000000-0000-0000-0000-000000000001";
  const vehicle = "00000000-0000-0000-0000-000000000002";
  const data: Record<string, any> = { ...fixture.events[3].data };
  delete data.high_bidder_username;
  const frame = { ...fixture.events[3], data, monitored_auction_id: monitor, transport: "public_pusher" };
  const calls: any[] = [];
  const respond = (value: unknown) => new Response(JSON.stringify(value), { headers: { "Content-Type": "application/json" } });
  globalThis.fetch = async (resource, init) => {
    const url = new URL(typeof resource === "string" ? resource : resource instanceof URL ? resource.href : resource.url);
    assert.equal(url.hostname, "db.test");
    if (url.pathname === "/rest/v1/rpc/bat_live_admission_bindings") {
      assert.deepEqual(JSON.parse(String(init?.body)), { p_monitor_ids: [monitor] });
      return respond([{ id: monitor, is_bat: true, vehicle_id: vehicle, external_auction_url: fixture.source_url,
        listing_url: fixture.source_url, origin_source: "bat_auctions_page", external_id: String(fixture.post_id) }]);
    }
    assert.equal(url.pathname, "/rest/v1/rpc/ingest_bat_live_events");
    calls.push(JSON.parse(String((init as { body?: unknown } | undefined)?.body)));
    return respond({ recorded: 1, duplicates: 0 });
  };
  const request = (f = frame) => new Request("https://db.test/functions/v1/ingest-observation", { method: "POST", headers: { Authorization: "Bearer test-key", "Content-Type": "application/json" }, body: JSON.stringify({ mode: "bat_live_events_v1", frames: [f], heartbeats: [] }) });
  try {
    const response = await handler(request());
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { success: true, recorded: 1, duplicates: 0 });
    assert.equal(calls.length, 1);
    const projected = calls[0].p_frames[0];
    assert.equal(projected.high_bidder, "JuergenJanzen");
    assert.equal(projected.vehicle_id, vehicle);
    assert.equal(projected.post_id, fixture.post_id);
    assert.equal(projected.kind, "listing");
    assert.equal(projected.clock_basis, "collector_receipt_time_publication_unknown");
    assert.deepEqual(JSON.parse(projected.raw_frame_json).data, data);
    assert.equal(projected.buyer, null);
    assert.equal(projected.sale_amount, null);
    assert.equal(projected.comment_row, null);
    assert.deepEqual(calls[0].p_heartbeats, []);
    assert.equal((await handler(request({ ...frame, data: { ...data, post_id: fixture.post_id + 1 } }))).status, 500);
    assert.equal(calls.length, 1);
  } finally {
    globalThis.fetch = original;
    for (const [i, key] of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"].entries()) {
      if (saved[i] === undefined) Deno.env.delete(key); else Deno.env.set(key, saved[i]!);
    }
  }
});

Deno.test("mixed collector batch reaches one canonical RPC with each lot bound to its own parent", async () => {
  Deno.env.set("SUPABASE_URL", "https://db.test");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-key");
  const original = globalThis.fetch;
  const targets = [1, 2].map(i => ({ id: `00000000-0000-0000-0000-${String(i).padStart(12, "0")}`,
    vehicle_id: `00000000-0000-0000-0000-${String(i + 2).padStart(12, "0")}`,
    post: fixture.post_id + i, url: `https://bringatrailer.com/listing/synthetic-lot-${i}/` }));
  const calls: any[] = [];
  const respond = (value: unknown) => Response.json(value);
  globalThis.fetch = async (resource, init) => {
    const url = new URL(typeof resource === "string" ? resource : resource instanceof URL ? resource.href : resource.url);
    assert.equal(url.hostname, "db.test");
    if (url.pathname === "/rest/v1/rpc/bat_live_admission_bindings") {
      assert.deepEqual(JSON.parse(String(init?.body)), { p_monitor_ids: targets.map(t => t.id) });
      return respond(targets.map(t => ({ id: t.id, is_bat: true, vehicle_id: t.vehicle_id,
        external_auction_url: t.url, listing_url: t.url, origin_source: "bat_auctions_page", external_id: t.post })).reverse());
    }
    assert.equal(url.pathname, "/rest/v1/rpc/ingest_bat_live_events");
    calls.push(JSON.parse(String((init as { body?: unknown } | undefined)?.body)));
    return respond({ recorded: 2, duplicates: 0 });
  };
  const heartbeats = targets.map(t => ({ monitored_auction_id: t.id,
    session_id: "00000000-0000-0000-0000-000000000010", at: "2026-10-21T19:00:00Z",
    connected: true, pending: 0, oldest_received_at: null, error: null }));
  const queue = new BatLiveBuffer(async frames => {
    const response = await handler(new Request("https://db.test/functions/v1/ingest-observation?collector_run_id=00000000-0000-0000-0000-000000000010&collector_seq=1&trace_native=1", {
      method: "POST", headers: { Authorization: "Bearer test-key", "Content-Type": "application/json" },
      body: JSON.stringify({ mode: "bat_live_events_v1", frames, heartbeats }),
    }));
    assert.equal(response.status, 200);
  });
  try {
    targets.forEach(t => queue.push({ ...fixture.events[3], monitored_auction_id: t.id,
      data: { ...fixture.events[3].data, post_id: t.post }, transport: "public_pusher" } as BatLiveFrame));
    await queue.flush();
    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].p_frames.map((f: any) => [f.monitored_auction_id, f.vehicle_id, f.post_id]),
      targets.map(t => [t.id, t.vehicle_id, t.post]));
    assert.deepEqual(calls[0].p_heartbeats, heartbeats);
    assert.equal(queue.pending, 0);
  } finally {
    globalThis.fetch = original;
    for (const [i, key] of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"].entries()) {
      if (saved[i] === undefined) Deno.env.delete(key); else Deno.env.set(key, saved[i]!);
    }
  }
});

Deno.test("admission refuses incomplete or ambiguous bindings and preserves database failure categories", async () => {
  const valid = [1, 2].map(n => ({
    id: `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`,
    vehicle_id: `10000000-0000-0000-0000-${String(n).padStart(12, "0")}`,
    external_auction_url: fixture.source_url, listing_url: fixture.source_url,
    is_bat: true, origin_source: "bat_auctions_page", external_id: String(fixture.post_id + n),
  }));
  const heartbeats = valid.map(m => ({ monitored_auction_id: m.id, session_id: crypto.randomUUID(),
    at: "2026-12-21T18:07:00.000Z", connected: true, pending: 0, oldest_received_at: null, error: null }));
  const body = { mode: "bat_live_events_v1", frames: [], heartbeats };
  const submit = (data: unknown, error: unknown = null) => ingestBatLive({
    rpc(name: string) {
      assert.equal(name, "bat_live_admission_bindings", "a refused lookup must not reach the writer");
      return Promise.resolve({ data, error });
    },
  }, body);
  for (const rows of [null, [], [valid[0]], [valid[0], valid[0]], [valid[1], { ...valid[0], id: crypto.randomUUID() }]]) {
    await assert.rejects(() => submit(rows), /bat_monitor_unavailable/);
  }
  for (const change of [{ is_bat: false }, { origin_source: null }, { external_id: "0" },
    { external_id: "1.1" }, { listing_url: "https://bringatrailer.com/listing/other/" }]) {
    await assert.rejects(() => submit([valid[0], { ...valid[1], ...change }]), /bat_source_binding_unavailable/);
  }
  await assert.rejects(() => submit(null, { code: "57014" }), { category: "transient" });
  await assert.rejects(() => submit(null, { code: "22P02" }), { category: "semantic" });
});
