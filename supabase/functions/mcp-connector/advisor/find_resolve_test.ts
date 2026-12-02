// deno test --allow-read supabase/functions/mcp-connector/advisor/find_resolve_test.ts
import {
  isRetiredFindAssetRow,
  mergedIntoVehicleId,
  pendingSurvivorIds,
  settleFindAssetRows,
  stripFindAssetIdentity,
} from "./find_resolve.ts";

function assert(cond: boolean, msg: string): asserts cond {
  if (!cond) throw new Error(msg);
}

const garage = {
  id: "20d21fb0-4651-4469-a0ba-e751309a1e54",
  listing_url: "https://bringatrailer.com/listing/1973-pontiac-firebird-26/",
  status: "active",
  deleted_at: null,
  merged_into_vehicle_id: null,
};
const ingest = {
  id: "25e1e6dc-f19c-48a5-9d7d-ef07c04f20bc",
  listing_url: "https://bringatrailer.com/listing/1973-pontiac-firebird-26",
  status: "merged",
  deleted_at: null,
  merged_into_vehicle_id: garage.id,
};
const deleted = {
  id: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
  status: "active",
  deleted_at: "2026-12-01T00:00:00Z",
  merged_into_vehicle_id: null,
};

Deno.test("URL lookup skips merged and deleted rows", () => {
  assert(isRetiredFindAssetRow(ingest), "merged ingest should be retired");
  assert(isRetiredFindAssetRow(deleted), "soft-deleted should be retired");
  assert(!isRetiredFindAssetRow(garage), "live garage should be kept");
  const settled = settleFindAssetRows([ingest, deleted, garage, garage]);
  assert(settled.length === 1 && settled[0].id === garage.id, JSON.stringify(settled.map((r) => r.id)));
});

Deno.test("URL lookup follows merged_into_vehicle_id when only the ingest row is present", () => {
  assert(mergedIntoVehicleId(ingest) === garage.id, "pointer");
  const pending = pendingSurvivorIds([ingest], []);
  assert(pending.length === 1 && pending[0] === garage.id, pending.join(","));
  const settled = settleFindAssetRows([ingest, garage]);
  assert(settled.length === 1 && settled[0].id === garage.id, "survivor only");
  assert(pendingSurvivorIds([ingest], [garage.id]).length === 0, "already fetched");
});

Deno.test("identity columns are stripped from the public find_asset row", () => {
  const stripped = stripFindAssetIdentity(ingest);
  assert(!("status" in stripped), "status");
  assert(!("deleted_at" in stripped), "deleted_at");
  assert(!("merged_into_vehicle_id" in stripped), "merged_into");
  assert(stripped.id === ingest.id, "id kept");
});
