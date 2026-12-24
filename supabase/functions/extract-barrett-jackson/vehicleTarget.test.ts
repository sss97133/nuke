import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert@1";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { checkedIdentity, forcedVehicleId, ForcedVehicleMissing, InactiveVehicle, liveVehicleTarget, pickVehicleTarget, resolveVehicleTarget, updateCurrentVehicle } from "./vehicleTarget.ts";

const A = "0f8fad5b-d9cb-469f-a165-70867728950e";
const B = "7c9e6679-7425-40de-944b-e07fc1f90ae7";

Deno.test("a forced vehicle id wins over the queue, URL and VIN lookups", () => {
  assertEquals(pickVehicleTarget({ forced: A, queue: B, url: B, vin: B }), { kind: "forced", id: A });
});

Deno.test("a forced vehicle id never yields a new vehicle", () => {
  for (const others of [{}, { queue: null, url: null, vin: null }, { url: B }]) {
    const t = pickVehicleTarget({ forced: A, ...others });
    assertEquals(t.kind, "forced");
  }
});

Deno.test("a merged target answers with its keeper; a deleted one gives way to a live car only when the caller did not name it", async () => {
  const lot = { url: "https://example.com/lot", urls: ["https://example.com/lot"], vin: "1ABCD12E3FG100001" };
  const gone = { id: A, status: "inactive", deleted_at: "2026-03-10T00:00:00Z" };
  const merged = fakeVehicleDb([{ id: A, status: "merged", merged_into_vehicle_id: B }, { id: B, status: "active" }], { terminals: { [A]: B } });
  for (const kind of ["found", "forced"] as const) assertEquals(await liveVehicleTarget(merged.client, { kind, id: A }, lot), { kind, id: B });
  const held = fakeVehicleDb([gone, { id: B, status: null, vin: lot.vin }]);
  assertEquals(await liveVehicleTarget(held.client, { kind: "found", id: A }, lot), { kind: "found", id: B });
  assertEquals(held.revisions(), []);
  await assertRejects(() => liveVehicleTarget(held.client, { kind: "forced", id: A }, lot), InactiveVehicle);
  assertEquals(held.revisions().map((r) => [r.p_vehicle_id, r.p_detail.reason]), [[A, "lot_on_deleted_vehicle"]]);
  await assertRejects(() => liveVehicleTarget(fakeVehicleDb([gone], { failRead: "timeout" }).client, { kind: "found", id: A }, lot), Error, "unavailable");
});

Deno.test("without a forced id: queue, then URL, then VIN, else new", () => {
  assertEquals(pickVehicleTarget({ queue: A, url: B }), { kind: "found", id: A });
  assertEquals(pickVehicleTarget({ url: B, vin: A }), { kind: "found", id: B });
  assertEquals(pickVehicleTarget({ vin: A }), { kind: "found", id: A });
  assertEquals(pickVehicleTarget({}), { kind: "new" });
});

Deno.test("only a uuid vehicle_id forces a vehicle", () => {
  assertEquals(forcedVehicleId({ vehicle_id: A }), A);
  assertEquals(forcedVehicleId({ vehicle_id: A.toUpperCase() }), A);
  assertEquals(forcedVehicleId({ vehicle_id: "not-a-uuid" }), undefined);
  assertEquals(forcedVehicleId({ vehicle_id: 42 }), undefined);
  assertEquals(forcedVehicleId({}), undefined);
  assertEquals(forcedVehicleId(null), undefined);
});

Deno.test("only successful empty reads can fall through to a lower priority target", async () => {
  const no = () => Promise.resolve({ data: null, error: null });
  const bad = () => Promise.resolve({ data: null, error: "unavailable" });
  const found = () => Promise.resolve({ data: { id: A }, error: null });
  const queued = () => Promise.resolve({ data: { vehicle_id: B }, error: null });
  assertEquals(await resolveVehicleTarget(A, bad, bad, bad), { kind: "forced", id: A });
  assertEquals(await resolveVehicleTarget(undefined, queued, bad, bad), { kind: "found", id: B });
  assertEquals(await resolveVehicleTarget(undefined, no, found, bad), { kind: "found", id: A });
  assertEquals(await resolveVehicleTarget(undefined, no, no, found), { kind: "found", id: A });
  assertEquals(await resolveVehicleTarget(undefined, no, no, no), { kind: "new" });
  await assertRejects(() => resolveVehicleTarget(undefined, bad, found, found), Error, "queue lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, bad, found), Error, "URL lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, no, bad), Error, "VIN lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, no, () =>
    Promise.resolve({ data: { id: "" }, error: null })), Error, "VIN lookup");
});

Deno.test("a selected vehicle requires a readable identity before any lot or photo can attach", () => {
  const forced = pickVehicleTarget({ forced: A }), found = pickVehicleTarget({ url: A });
  assertThrows(() => checkedIdentity(forced, { data: null, error: null }), ForcedVehicleMissing);
  assertThrows(() => checkedIdentity(found, { data: null, error: null }), Error, "no longer available");
  assertThrows(() => checkedIdentity(forced, { data: null, error: "read failed" }), Error, "lookup unavailable");
  const row = { year: 1978, make: "Ford", sale_price: 13000, status: "active", deleted_at: null, merged_into_vehicle_id: null };
  assertEquals(checkedIdentity(found, { data: row, error: null }), row);
});

Deno.test("a retired match is refused even when the caller pinned a real id", () => {
  const missing = { status: "active" } as Parameters<typeof checkedIdentity>[1]["data"];
  assertThrows(() => checkedIdentity(pickVehicleTarget({ forced: A }), { data: missing, error: null }), Error, "lifecycle unavailable");
  for (const t of [pickVehicleTarget({ forced: A }), pickVehicleTarget({ queue: A }), pickVehicleTarget({ vin: A })]) {
    const current = { year: 1968, status: null, deleted_at: null, merged_into_vehicle_id: null };
    for (const change of [{ status: "merged" }, { status: "deleted" }, { deleted_at: "2026-10-17" }, { merged_into_vehicle_id: B }]) {
      const error = assertThrows(() => checkedIdentity(t, { data: { ...current, ...change }, error: null }), InactiveVehicle);
      assertEquals(error.vehicleId, A);
    }
    assertEquals(checkedIdentity(t, { data: current, error: null }), current);
    const live = { ...current, status: "discovered", is_public: false };
    assertEquals(checkedIdentity(t, { data: live, error: null }), live);
  }
});

Deno.test("the update and its VIN retry must both match a current row and return its id", async () => {
  const patches: Record<string, unknown>[] = [];
  let replies: { data: { id: string } | null; error: { code: string; message: string } | null }[] = [];
  const patch = (v: Record<string, unknown>) => {
    patches.push(v);
    return Promise.resolve(replies.shift()!);
  };
  const change = { vin: "EXAMPLE", color: "red" };
  const lost = { data: null, error: null }, ok = { data: { id: A }, error: null };
  const conflict = { data: null, error: { code: "23505", message: "duplicate vin" } };
  replies = [ok];
  await updateCurrentVehicle(A, change, patch);
  replies = [lost];
  await assertRejects(() => updateCurrentVehicle(A, change, patch), InactiveVehicle);
  replies = [conflict, lost];
  await assertRejects(() => updateCurrentVehicle(A, change, patch), InactiveVehicle);
  replies = [conflict, ok];
  assertEquals(await updateCurrentVehicle(A, change, patch), conflict.error);
  replies = [{ data: { id: B }, error: null }];
  await assertRejects(() => updateCurrentVehicle(A, change, patch), Error, "unexpected");
  replies = [{ data: null, error: { code: "57014", message: "cancelled" } }];
  await assertRejects(() => updateCurrentVehicle(A, change, patch), Error, "cancelled");
  assertEquals(patches, [change, change, change, { color: "red" }, change, { color: "red" }, change, change]);
});
