// Run: deno test supabase/functions/extract-facebook-marketplace/priceLanding.test.ts
// The asking-price landing for a landed Facebook listing, against a client that records every table
// call: a new vehicle logs its first reading in vehicle_price_history (source facebook_marketplace),
// an existing vehicle holding a different price is updated (the trigger logs the change), the same
// price is a no-op, and a failed write is reported, never thrown. Also: the listing observation
// carries listing_asking_price beside asking_price, the key the price readers claim on.
import { landFacebookAskingPrice } from "./priceLanding.ts";
import { writeListingObservation } from "./direct.ts";

function equal(actual: unknown, expected: unknown, note = "") {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${note} expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
  }
}
function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

interface Call { table: string; ops: Array<[string, unknown[]]> }
function fakeSupabase(handler: (call: Call) => { data?: unknown; error?: unknown }) {
  const calls: Call[] = [];
  const client = {
    from(table: string) {
      const call: Call = { table, ops: [] };
      calls.push(call);
      const builder: any = new Proxy({}, {
        get(_t, prop: string) {
          if (prop === "then") return (resolve: any, reject: any) => Promise.resolve(handler(call)).then(resolve, reject);
          return (...args: unknown[]) => {
            call.ops.push([prop, args]);
            return builder;
          };
        },
      });
      return builder;
    },
  };
  return { client, calls };
}
const op = (call: Call, name: string) => call.ops.find((o) => o[0] === name)?.[1];
const VEHICLE = "11111111-1111-4111-8111-111111111111";
const URL1 = "https://www.facebook.com/marketplace/item/1921502429213281/";
const ARGS = { vehicleId: VEHICLE, listingUrl: URL1, price: 22000, observedAt: "2026-12-02T12:00:00.000Z",
  facebookId: "1921502429213281", isNewVehicle: true };

Deno.test("a vehicle this landing created logs its first asking-price reading", async () => {
  const { client, calls } = fakeSupabase(() => ({ error: null }));
  const outcome = await landFacebookAskingPrice(client, ARGS);
  equal(outcome, "logged");
  equal(calls.length, 1);
  equal(calls[0].table, "vehicle_price_history");
  const row = op(calls[0], "insert")?.[0] as Record<string, unknown>;
  equal(row.vehicle_id, VEHICLE);
  equal(row.price_type, "asking");
  equal(row.value, 22000);
  equal(row.source, "facebook_marketplace");
  equal(row.as_of, ARGS.observedAt);
  equal(row.proof_type, "listing");
  equal(row.proof_url, URL1);
  equal(row.notes, "facebook marketplace item 1921502429213281");
});

Deno.test("an existing vehicle holding the same price is left alone", async () => {
  const { client, calls } = fakeSupabase((call) =>
    call.table === "vehicles" ? { data: { asking_price: 22000 }, error: null } : { error: null });
  const outcome = await landFacebookAskingPrice(client, { ...ARGS, isNewVehicle: false });
  equal(outcome, "unchanged");
  equal(calls.length, 1, "one read, no write");
  assert(!op(calls[0], "update"), "no vehicles update");
});

Deno.test("an existing vehicle holding a different price is updated; the trigger logs the change", async () => {
  const { client, calls } = fakeSupabase((call) =>
    call.table === "vehicles" && op(call, "maybeSingle") ? { data: { asking_price: 24000 }, error: null } : { error: null });
  const outcome = await landFacebookAskingPrice(client, { ...ARGS, isNewVehicle: false });
  equal(outcome, "changed");
  const upd = calls.find((c) => op(c, "update"));
  assert(upd, "vehicles update happened");
  equal(op(upd, "update")?.[0], { asking_price: 22000, price: 22000 });
});

Deno.test("a failed history insert reports error instead of throwing", async () => {
  const { client } = fakeSupabase(() => ({ error: { message: "boom" } }));
  equal(await landFacebookAskingPrice(client, ARGS), "error");
});

Deno.test("the listing observation carries listing_asking_price beside asking_price", async () => {
  let captured: any = null;
  const deps = {
    supabase: {},
    writeObservation: async (_supabase: any, input: any) => {
      captured = input;
      return { observationId: "obs-1", duplicate: false, errors: [] };
    },
  };
  const body: any = { facebook_id: "1921502429213281", price: 22000, parsed_year: 1979,
    parsed_make: "Chevrolet", parsed_model: "Blazer" };
  const result = await writeListingObservation(body, deps, VEHICLE);
  equal(result.status, "written");
  equal(captured.fields.asking_price, 22000);
  equal(captured.fields.listing_asking_price, 22000);
  equal(captured.source.sourceIdentifier, "1921502429213281");
});
