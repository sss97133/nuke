import { retainedEndedCapture, sameLotEvent, unqueuedPage, batchFromTargets, repeatRetry, repeatRevision, recaptureCab, reviseCab } from "./targets.ts";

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
        select: () => ({ eq: async () => ({ count }), not: () => ({ eq: async () => ({ count: 0 }) }) }),
        insert: () => ({ select: () => ({ single: async () => {
          claims++;
          return { error: conflict ? { code: "23505", message: "import_queue_listing_url_key" } : { code: "42501" } };
        } }) }),
      };
    },
    rpc: async (name: string) => {
      if (name === "claim_cars_bids_control_retry") return { data: [] };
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
      select: () => ({ eq: async () => ({ count: 10 }), not: () => ({ eq: async () => ({ count: 0 }) }) }),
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

// Exercise the real scheduled loop on retained pages. Every call, including
// the credit check, is local to this test. Any scrape would fail the test.
Deno.test("control retries reuse only ordinary slots and a stale close stops the batch", async () => {
  const net = globalThis.fetch, timer = globalThis.setTimeout;
  const lot = (id: number) => ({ id, listing_url: "https://carsandbids.com/auctions/Id" + id + "/coupe" });
  const primary = pin.snapshot_id;
  const output = {
    success: true, snapshot_id: primary, observation_id: pin.vehicle_id, vehicle_id: crypto.randomUUID(),
    result: { outcome: "sold", amount: 8000, ended_at: "2025-01-03T19:50:00Z" },
    completeness: { photos_claimed: 4, photos_landed: 4, comments_claimed: 0, comments_landed: 0, bids_claimed: 2, bids_landed: 2 },
  };
  let mode = "", available = 103, used: number | null = 0;
  let loads: string[] = [], fresh: number[] = [], closed: any[] = [], claims: string[] = [];
  let unexpected: string[] = [];
  const db = {
    rpc: async (name: string, args: any) => {
      if (name === "cars_bids_unqueued_targets") return { data: [1, 2, 3, 4].map(lot) };
      if (name === "claim_cars_bids_control_retry") {
        claims.push(args.p_worker);
        if (mode === "error") return { error: "timeout" };
        if (mode === "bad") return { data: [{ ...lot(10), queue_id: "bad" }] };
        if (mode === "empty") return { data: [] };
        return { data: [{ ...lot(10 * claims.length), queue_id: primary }] };
      }
      if (name === "finish_cars_bids_control_retry") {
        closed.push(args);
        return mode === "stale" ? { error: "stale" } :
          { data: args.p_receipt.kind === "failed" ? "held" : (mode === "partial" ? "partial" : "landed_whole") };
      }
      unexpected.push(name);
      return { error: "unexpected" };
    },
    from: (table: string) => {
      if (table === "listing_page_snapshots") {
        const q: any = {};
        for (const op of ["select", "in", "eq", "like", "order"]) q[op] = () => q;
        q.limit = async () => mode === "unreadable" && fresh.length === 0 ? { error: "timeout" } : { data: [{ id: primary }] };
        return q;
      }
      eq(table, "import_queue");
      return {
        select: () => ({ eq: async () => ({ count: 1000 }), not: (...args: any[]) => {
          eq(args, ["revision_detail->cab_control_retry_v1", "is", null]);
          return { eq: async () => ({ count: used }) };
        } }),
        insert: (input: any) => {
          fresh.push(input.raw_data.target_id);
          return { select: () => ({ single: async () => ({ data: { id: crypto.randomUUID() } }) }) };
        },
        update: () => ({ eq: async () => ({ error: null }) }),
      };
    },
  };
  globalThis.setTimeout = new Proxy(timer, { apply(_fn, _receiver, args) { args[0](); return 1; } });
  globalThis.fetch = async (input, init) => {
    if (String(input).endsWith("/v2/team/credit-usage")) return Response.json({ success: true, data: { remainingCredits: available } });
    if (String(input) !== "https://stub.invalid/functions/v1/extract-cars-and-bids-core") {
      unexpected.push(String(input));
      throw Error("unplanned request");
    }
    const p = JSON.parse(String(init?.body));
    eq([p.retained_only, p.retained_snapshot_id, p.require_ended, p.skip_image_match], [true, primary, true, true]);
    loads.push(p.url);
    const changed = mode === "wrong" && p.url === lot(10).listing_url;
    return Response.json({ ...output, listing_url: changed ? lot(20).listing_url : p.url });
  };
  const run = async (scenario: string, max_total = 20000) => {
    mode = scenario;
    fresh = []; closed = []; loads = []; claims = [];
    return await batchFromTargets(db, "https://stub.invalid", "", "", { action: "batch_all_ended", max_total });
  };
  try {
    const full = await run("full");
    eq(loads, [10, 1, 20].map(id => lot(id).listing_url));
    eq(fresh, [1]);
    eq(new Set(claims).size, 2);
    eq(closed.map(c => c.p_worker), claims);
    eq(closed.map(c => [c.p_id, c.p_receipt.kind]), [[primary, "landed"], [primary, "landed"]]);
    eq("credits" in full && [full.control_retries, full.control_whole, full.credits, full.cache_hits], [2, 2, 0, 3]);
    const partial = await run("partial");
    eq("control_partial" in partial && [partial.control_partial, partial.control_whole], [2, 0]);
    eq((await run("stale")).stopped, "retry_receipt_failed");
    eq([loads.length, closed.length, fresh.length], [1, 1, 0]);
    for (const bad of ["bad", "error"]) {
      eq((await run(bad)).stopped, "retry_claim_failed");
      eq([loads.length, fresh.length], [0, 0]);
    }
    for (const failure of ["wrong", "unreadable"]) {
      const bad = await run(failure);
      eq(bad.success, false);
      eq([closed[0].p_receipt.kind, claims.length], ["failed", 1]);
    }
    await run("empty");
    eq([claims.length, fresh], [1, [1, 2, 3]]);
    available = 101;
    await run("floor");
    eq([claims.length, fresh], [0, [1]]);
    available = 5000;
    for (used of [null, 177, -1]) eq((await run("count")).stopped, "retry_count_unreadable");
    used = 175;
    eq((await run("total", 1175)).stopped, "max_total_reached");
    eq(claims.length, 0);
    await run("one", 1176);
    eq([claims.length, fresh], [0, [1]]);
    await run("last", 1178);
    eq([claims.length, fresh], [1, [1, 2]]);
    used = 176;
    await run("done", 1179);
    eq([claims.length, fresh], [0, [1, 2, 3]]);
    eq(unexpected, []);
  } finally { globalThis.fetch = net; globalThis.setTimeout = timer; }
});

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

Deno.test("a due lot with an ended page on file is read from that page, and a refusal leaves a revision item instead of a silent retry", async () => {
  const url = "https://carsandbids.com/auctions/AbC12345/1988-bmw-m3", old = globalThis.fetch;
  const run = async (status: number, out: unknown) => {
    const sent: any[] = [], revisions: any[] = [];
    globalThis.fetch = ((_: unknown, init: RequestInit) => {
      sent.push(JSON.parse(String(init.body)));
      return Promise.resolve(new Response(JSON.stringify(out), { status }));
    }) as typeof fetch;
    const db = { ...client({ data: [{ id: "snap-1" }], error: null }, { calls: [] }), rpc: (name: string, a: unknown) => { revisions.push([name, a]); return Promise.resolve({ error: null }); } };
    try { return { ...await recaptureCab(db, "https://db.test", "key", "fc", { urls: [url] }) as any, sent, revisions }; } finally { globalThis.fetch = old; }
  };
  const good = await run(200, { success: true, snapshot_id: "snap-1", vehicle_id: "car", result: { outcome: "sold" } });
  eq([good.success, good.sent, good.revisions.length], [true, [{ url, retained_only: true, retained_snapshot_id: "snap-1" }], 0]);
  eq([good.results[0].fetched, good.results[0].cache_hit, good.results[0].result], [false, true, { outcome: "sold" }]);
  const held = await run(409, { success: false, refused: "listing_conflict", error: "C&B close conflicts with a dated sale", vehicle_id: "other-car" });
  eq([held.success, held.revisions.length, held.revisions[0][0]], [false, 1, "record_revision_item"]);
  const r = held.revisions[0][1];
  eq([r.p_url, r.p_reason, r.p_next_action, r.p_snapshot_id, r.p_vehicle_id], [url, "unlinked_capture", "wait", "snap-1", null]);
  const broke = await run(500, { success: false, error: "duplicate key value violates unique constraint" });
  eq([broke.revisions[0][1].p_reason, broke.revisions[0][1].p_next_action], ["duplicate_key", "relink"]);
});
