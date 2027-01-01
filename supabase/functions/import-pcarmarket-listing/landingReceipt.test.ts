import { pcmLandingReceipt } from "./landingReceipt.ts";
const vehicle = "11111111-1111-4111-8111-111111111111";
const episode = "22222222-2222-4222-8222-222222222222";
const snapshot = "33333333-3333-4333-8333-333333333333";
const returned = { success: true, vehicle_id: vehicle, event_id: episode, episode_vehicle_id: vehicle };
Deno.test("PCarMarket lands only a written same-car episode with its retained capture", () => {
  const r = pcmLandingReceipt(true, 200, returned, snapshot);
  if (r.kind !== "landed" || r.eventId !== episode || r.vehicleId !== vehicle) throw new Error(JSON.stringify(r));
  const noEvent = pcmLandingReceipt(true, 200, { success: true, vehicle_id: vehicle }, snapshot);
  if (noEvent.kind !== "failed") throw new Error(JSON.stringify(noEvent));
  const noSnapshot = pcmLandingReceipt(true, 200, returned, null);
  if (noSnapshot.kind !== "held" || noSnapshot.reason !== "unlinked_capture") throw new Error(JSON.stringify(noSnapshot));
});
Deno.test("PCarMarket 200 vehicle-only responses never certify auction delivery", () => {
  const failed = pcmLandingReceipt(true, 200, { ...returned, event_id: null, event_write_error: "duplicate key" }, snapshot);
  if (failed.kind !== "failed" || !failed.message.includes("duplicate key")) throw new Error(JSON.stringify(failed));
  const refused = pcmLandingReceipt(true, 200, { ...returned, episode_refused: { reason: "episode_vin_contradicts_page" }, event_write_error: "VIN contradicts" }, snapshot);
  if (refused.kind !== "held" || refused.next !== "relink") throw new Error(JSON.stringify(refused));
  const unknown = pcmLandingReceipt(true, 200, { success: true, vehicle_id: vehicle, result_not_stated: true }, snapshot);
  if (unknown.kind !== "held" || unknown.next !== "wait") throw new Error(JSON.stringify(unknown));
});
Deno.test("PCarMarket identity holds and a different episode owner survive a successful write", () => {
  for (const out of [{ ...returned, vin_held: true }, { ...returned, vin_held_by_vehicle_id: episode }, { ...returned, url_held_by_vehicle_id: episode }, { ...returned, episode_vehicle_id: episode }]) {
    const r = pcmLandingReceipt(true, 200, out, snapshot);
    if (r.kind !== "held" || r.next !== "relink") throw new Error(JSON.stringify(r));
  }
  const refused = pcmLandingReceipt(false, 409, { success: false, refused: "different_car" }, snapshot);
  if (refused.kind !== "failed" || !refused.message.includes("409")) throw new Error(JSON.stringify(refused));
});

import { reviseRetained } from "../_shared/revisionWorker.ts";
Deno.test("retained reparse releases an identity hold to relink instead of resolving landed_whole", async () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const db = { rpc: async (fn: string, args: Record<string, unknown>) => {
    calls.push({ fn, args });
    return fn === "claim_revision_items" ? { data: [{ id: "revision", listing_url: "https://pcarmarket.com/auction/fixture", snapshot_id: snapshot, vehicle_id: vehicle }] } : { data: null };
  } };
  const out = await reviseRetained(db, { sourceName: "PCARMARKET", worker: "fixture", limit: 1, reparse: async () => ({ ok: false, nextAction: "relink", detail: { reason: "episode_vin_contradicts_page" } }) });
  if (out.landed_whole !== 0 || out.released !== 1 || calls.length !== 2 ||
      calls[1].fn !== "release_revision_item" || calls[1].args.p_next_action !== "relink") throw new Error(JSON.stringify({ out, calls }));
});

Deno.test("an independent unfiled VIN pair stays in its own retry lane", () => {
  const r = pcmLandingReceipt(false, 500, { ...returned, success: false, pair_not_filed: "field evidence insert failed", vin_held_by_vehicle_id: episode }, snapshot);
  if (r.kind !== "held" || r.next !== "retry" || r.detail.reason !== "vin_pair_not_filed") throw new Error(JSON.stringify(r));
});
