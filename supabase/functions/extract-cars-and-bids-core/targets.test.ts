import { retainedEndedCapture, sameLotEvent, unqueuedPage, batchFromTargets } from "./targets.ts";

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
