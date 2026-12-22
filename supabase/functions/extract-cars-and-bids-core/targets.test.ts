import { retainedEndedCapture, sameLotEvent, unqueuedPage, batchFromTargets, repeatRetry, repeatRevision, reviseCab } from "./targets.ts";

const eq = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); };

// A chainable stand-in for supabase-js: records each call and resolves to the configured result.
function client(result: { data: unknown; error: unknown }, seen: { calls: [string, unknown[]][] }) {
  const q: any = {};
  for (const m of ["select", "in", "eq", "like", "order", "limit"]) q[m] = (...a: unknown[]) => { seen.calls.push([m, a]); return m === "limit" ? Promise.resolve(result) : q; };
  return { from: (t: string) => { seen.calls.push(["from", [t]]); return q; } };
}

Deno.test("an ended capture on file is a free hit and the lookup asks for successful ended pages of both URL spellings", async () => {
  const seen = { calls: [] as [string, unknown[]][] };
  const id = await retainedEndedCapture(client({ data: [{ id: "snap-1" }], error: null }, seen), "https://carsandbids.com/auctions/AbC12345/1988-bmw-m3/");
  eq(id, "snap-1");
  eq(seen.calls.find((c) => c[0] === "in"), ["in", ["listing_url", ["https://carsandbids.com/auctions/AbC12345/1988-bmw-m3", "https://carsandbids.com/auctions/AbC12345/1988-bmw-m3/"]]]);
  eq(seen.calls.find((c) => c[0] === "eq"), ["eq", ["success", true]]);
  eq(seen.calls.find((c) => c[0] === "like"), ["like", ["html", "%bid-bar  ended%"]]);
});

Deno.test("no ended capture, or an unreadable cache, means fetch (never block the lot)", async () => {
  eq(await retainedEndedCapture(client({ data: [], error: null }, { calls: [] }), "https://carsandbids.com/auctions/x/y"), null);
  eq(await retainedEndedCapture(client({ data: null, error: { message: "timeout" } }, { calls: [] }), "https://carsandbids.com/auctions/x/y"), null);
});

Deno.test("a repeat vehicle keeps each exact case-sensitive auction and never reuses its first event", () => {
  const first = { id: "1", source_listing_id: "Aa1", source_url: "https://carsandbids.com/auctions/Aa1/old" };
  const again = { id: "2", source_listing_id: null, source_url: "https://carsandbids.com/auctions/aa1/new" };
  eq(sameLotEvent([first], "aa1"), null);
  eq(sameLotEvent([first, again], "aa1"), "2");
  eq(sameLotEvent([first, again], "Aa1"), "1");
  for (const ambiguous of [[{ ...first, source_listing_id: "aa1" }], [first, { ...first, id: "3" }]]) {
    let refused = false;
    try { sameLotEvent(ambiguous, "Aa1"); } catch { refused = true; }
    eq(refused, true);
  }
});

Deno.test("manual filters cannot turn an oversized or failed look-up into a paid batch", async () => {
  const targets = Array.from({ length: 200 }, (_, id) => ({ id, listing_url: "https://carsandbids.com/auctions/X" + id + "/1990-coupe" }));
  let reads = 0;
  const db = (error: unknown) => ({ from: () => ({ select: () => ({ in: async (_col: string, urls: string[]) => {
    reads++;
    if (urls.length > 32) throw new Error("too many URL variants");
    return { data: error ? null : urls.filter(url => url.endsWith("/") && !url.includes("/X198/")).map(listing_url => ({ listing_url })), error };
  } }) }) });
  eq((await unqueuedPage(db(null), targets)).map(t => t.id), [198]);
  eq(reads, 13);
  let failed = false;
  try { await unqueuedPage(db({ message: "request too long" }), targets); } catch { failed = true; }
  eq(failed, true);
});

Deno.test("scheduled requests respect the floor, distinguish contention, and refuse empty success", async () => {
  let remaining: number | null = null;
  let claims = 0, count = 10, failLookup = false, conflict = true;
  const db = {
    from: (table: string) => {
      eq(table, "import_queue");
      return {
        select: () => ({ eq: async () => ({ count }) }),
        insert: () => ({ select: () => ({ single: async () => {
          claims++;
          return { error: conflict ? { code: "23505", message: "import_queue_listing_url_key" } : { code: "42501" } };
        } }) }),
      };
    },
    rpc: async (name: string) => {
      eq(name, "cars_bids_unqueued_targets");
      if (failLookup) return { error: "timeout" };
      return { data: Array.from({ length: 21 }, (_, id) => ({ id, listing_url: "https://carsandbids.com/auctions/F" + id + "/coupe" })) };
    },
  };
  const old = globalThis.fetch;
  globalThis.fetch = async (input) => {
    eq(String(input), "https://api.firecrawl.dev/v2/team/credit-usage");
    return Response.json({ success: true, data: { remainingCredits: remaining } });
  };
  const run = () => batchFromTargets(db, "", "", "", { action: "batch_all_ended", min_balance: 1, limit: 80, max_total: 20000 });
  try {
    eq((await run()).stopped, "credit_balance_unreadable");
    remaining = 100;
    eq((await run()).stopped, "credit_floor_reached");
    remaining = 300;
    failLookup = true;
    eq((await run()).stopped, "target_lookup_failed");
    eq(claims, 0);
    failLookup = false;
    const dupes = await run();
    eq(dupes.stopped, "all_candidates_already_claimed");
    eq(dupes.success, false);
    eq(claims, 21);
    count = 19999;
    await run();
    eq(claims, 24);
    conflict = false;
    eq((await run()).stopped, "claim_failed");
    count = 20000;
    eq((await run()).stopped, "max_total_reached");
    eq(claims, 25);
  } finally { globalThis.fetch = old; }
});

Deno.test("schedule leaves time for capture and admission before claiming another lot", async () => {
  const clock = Date.now, old = globalThis.fetch;
  let t = 0, claims = 0;
  const db = {
    from: () => ({
      select: () => ({ eq: async () => ({ count: 10 }) }),
      insert: () => ({ select: () => ({ single: async () => {
        claims++;
        t += 60_000;
        return { error: { code: "23505", message: "import_queue_listing_url_key" } };
      } }) }),
    }),
    rpc: async () => ({ data: [1, 2].map(id => ({ id, listing_url: "https://carsandbids.com/auctions/A" + id + "/coupe" })) }),
  };
  Date.now = () => t;
  globalThis.fetch = async (input) => {
    eq(String(input), "https://api.firecrawl.dev/v2/team/credit-usage");
    return Response.json({ success: true, data: { remainingCredits: 300 } });
  };
  try {
    const result = await batchFromTargets(db, "", "", "", { action: "batch_all_ended" });
    eq(result.stopped, "time_budget");
    eq(claims, 1);
    eq("credits" in result && result.credits, 0);
  } finally { Date.now = clock; globalThis.fetch = old; }
});

const repeatUrl = "https://carsandbids.com/auctions/AbCd1234/1993-ford-ranger";
const pin = { snapshot_id: "00000000-0000-0000-0000-000000000001", vehicle_id: "00000000-0000-0000-0000-000000000002",
  // SHA-256 of the fixture bytes "abc".
  html_sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" };
const pinned = { url: repeatUrl, retained_only: true, retained_snapshot_id: pin.snapshot_id,
  require_ended: true, skip_image_match: true, repeat_pin: pin };

Deno.test("only a matching fresh archive receipt permits the scheduled retained retry", async () => {
  const output = { ...pin, listing_url: repeatUrl, refused: "repeat_retained_required" };
  eq(await repeatRetry(repeatUrl, "abc", 409, output), pinned);
  eq(await repeatRetry(repeatUrl, "abc", 200, output), null);
  eq(await repeatRetry(repeatUrl, "abc", 409, { ...output, refused: "listing_conflict" }), null);
  for (const patch of [{ snapshot_id: null }, { vehicle_id: "" }, { listing_url: repeatUrl.toLowerCase() }, { html_sha256: "0".repeat(64) }]) {
    const held = await repeatRetry(repeatUrl, "abc", 409, { ...output, ...patch }).then(() => false, () => true);
    eq(held, true);
  }
});

Deno.test("a second-pass refusal is held with the exact receipt and no disputed parent or paid retry", () => {
  const held = { refused: "listing_conflict", error: "Unproven C&B repeat auction" };
  const retry = repeatRevision(repeatUrl, pin);
  eq(retry?.next, "reparse_retained");
  eq(retry?.vehicleId, pin.vehicle_id);
  const review = repeatRevision(repeatUrl, pin, held);
  eq(review?.next, "wait");
  eq(review?.vehicleId, null);
  eq(review?.snapshotId, pin.snapshot_id);
  eq(review?.detail, { repeat_pin: pin, ...held });
  eq(repeatRevision(repeatUrl, pin, { ...held, refused: "different_car" }), null);
});

Deno.test("a repeat revision honors the claimed vehicle, digest and snapshot without any URL-only or paid fallback", async () => {
  const original = globalThis.fetch;
  const item = { id: "queue", ...pin, listing_url: repeatUrl, revision_missing: ["repeat_sale"] };
  const sent: any[] = [];
  let detail: any = { repeat_pin: pin };
  let reply: any = {};
  const actions: any[] = [];
  const db = {
    from(table: string) {
      eq(table, "import_queue");
      return { select() { return this; }, eq() { return this; }, single: () => ({ data: { revision_detail: detail } }) };
    },
    rpc(name: string, args: any) {
      if (name === "claim_revision_items") return { data: [item] };
      actions.push([name, args.p_next_action ?? args.p_outcome]);
      return {};
    },
  };
  globalThis.fetch = async (target, options) => {
    eq(String(target), "https://test.invalid/functions/v1/extract-cars-and-bids-core");
    sent.push(JSON.parse(String(options?.body)));
    return Response.json(reply, { status: reply.success ? 200 : 409 });
  };
  const run = () => reviseCab(db, "https://test.invalid", "fixture", { limit: 1 });
  try {
    reply = { error: "no_retained_capture" };
    await run();
    eq(sent.pop(), pinned);
    eq(actions.pop(), ["release_revision_item", "wait"]);
    reply = { success: true, created: false, vehicle_id: pin.vehicle_id, snapshot_id: pin.snapshot_id,
      observation_id: "receipt", repeat_event_id: "new", result: { outcome: "sold" },
      completeness: { photos_landed: 1, photos_claimed: 1, bids_landed: 1, bids_claimed: 1, comments_landed: 0, comments_claimed: 0 } };
    await run();
    eq(sent.pop(), pinned);
    eq(actions.pop(), ["resolve_revision_item", "landed_whole"]);
    reply.result = { outcome: "reserve_not_met", amount: 12000 };
    await run();
    eq(sent.pop(), pinned);
    eq(actions.pop(), ["resolve_revision_item", "landed_whole"]);
    reply.result.buyer = "unexpected";
    await run();
    eq(sent.pop(), pinned);
    eq(actions.pop(), ["release_revision_item", "wait"]);
    reply.result = { outcome: "sold" };
    reply.snapshot_id = "another";
    await run();
    eq(sent.pop(), pinned);
    eq(actions.pop(), ["release_revision_item", "wait"]);
    for (detail of [{}, { repeat_pin: { ...pin, vehicle_id: "other" } }, { repeat_pin: { ...pin, snapshot_id: "other" } }]) {
      await run();
      eq(actions.pop(), ["release_revision_item", "wait"]);
    }
    eq(sent, []);
  } finally { globalThis.fetch = original; }
});
