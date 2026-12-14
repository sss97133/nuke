import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { firecrawlMap, firecrawlScrape } from "./firecrawl.ts";
import { meterAllowance } from "./firecrawlMeter.ts";

type Call = [string, Record<string, unknown>];
const stub = (answers: Record<string, { data?: unknown; error?: { message: string } | null }>, calls: Call[] = []) => ({
  rpc: (fn: string, args: Record<string, unknown>) => { calls.push([fn, args]); return Promise.resolve(answers[fn] ?? { data: null, error: { message: "no stub" } }); },
});

Deno.test("a scrape needs an allowance of at least one credit; an unreadable or unmapped one is a no", async () => {
  assertEquals((await meterAllowance("https://ksl.com/x", stub({ firecrawl_allowance_for_url: { data: "3" } }))).allowed, true);
  assertEquals((await meterAllowance("https://ksl.com/x", stub({ firecrawl_allowance_for_url: { data: 0 } }))).allowed, false);
  assertEquals((await meterAllowance("https://ksl.com/x", stub({ firecrawl_allowance_for_url: { data: 5, error: { message: "boom" } } }))).allowed, false);
  assertEquals((await meterAllowance("https://ksl.com/x", stub({}))).allowed, false);
});

Deno.test("firecrawlScrape denies at no allowance without reaching Firecrawl and records nothing", async () => {
  const calls: Call[] = [];
  const realFetch = globalThis.fetch;
  let fetched = 0;
  globalThis.fetch = (() => { fetched++; return Promise.resolve(new Response("{}")); }) as typeof fetch;
  try {
    const r = await firecrawlScrape({ url: "https://www.mecum.com/lots/1/", formats: ["html"] },
      { apiKey: "test", meterClient: stub({ firecrawl_allowance_for_url: { data: 0 } }, calls) });
    assertEquals(r.error, "firecrawl_allowance_exhausted");
    assertEquals(r.success, false);
    assertEquals(fetched, 0);
    assertEquals(calls.map((c) => c[0]), ["firecrawl_allowance_for_url"]);
  } finally { globalThis.fetch = realFetch; }
});

Deno.test("firecrawlScrape asks first and records one credit after, for a success and for a failure", async () => {
  for (const ok of [true, false]) {
    const calls: Call[] = [];
    const realFetch = globalThis.fetch;
    globalThis.fetch = (() => Promise.resolve(ok
      ? new Response(JSON.stringify({ success: true, data: { html: "<html>lot</html>" } }), { status: 200 })
      : new Response("nope", { status: 400 }))) as typeof fetch;
    try {
      const r = await firecrawlScrape({ url: "https://carsandbids.com/auctions/abc/x", formats: ["html"] },
        { apiKey: "test", maxAttempts: 1, caller: "extract-test", meterClient: stub({ firecrawl_allowance_for_url: { data: 4 }, firecrawl_record_url_spend: { data: 1 } }, calls) });
      assertEquals(r.success, ok);
      assertEquals(calls.map((c) => c[0]), ["firecrawl_allowance_for_url", "firecrawl_record_url_spend"]);
      assertEquals(calls[1][1].p_credits, 1);
      assertEquals(calls[1][1].p_lane, "extract-test");
      assertEquals(calls[1][1].p_url, "https://carsandbids.com/auctions/abc/x");
    } finally { globalThis.fetch = realFetch; }
  }
});

Deno.test("firecrawlScrape records five credits for a scrape with an LLM extract", async () => {
  const calls: Call[] = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (() => Promise.resolve(new Response(JSON.stringify({ success: true, data: { rawHtml: "<html>lot</html>", extract: { vin: "x" } } }), { status: 200 }))) as typeof fetch;
  try {
    const r = await firecrawlScrape({ url: "https://www.pcarmarket.com/auction/x", formats: ["rawHtml", "extract"], extract: { schema: {} } },
      { apiKey: "test", maxAttempts: 1, caller: "import-pcarmarket-listing", meterClient: stub({ firecrawl_allowance_for_url: { data: 9 }, firecrawl_record_url_spend: { data: 1 } }, calls) });
    assertEquals(r.data.html, "<html>lot</html>");
    assertEquals(calls[1][1].p_credits, 5);
    assertEquals(calls[1][1].p_lane, "import-pcarmarket-listing");
  } finally { globalThis.fetch = realFetch; }
});

Deno.test("firecrawlMap is gated and metered like a scrape", async () => {
  const realFetch = globalThis.fetch;
  let fetched = 0;
  globalThis.fetch = (() => { fetched++; return Promise.resolve(new Response(JSON.stringify({ success: true, links: ["https://carsandbids.com/a"] }), { status: 200 })); }) as typeof fetch;
  try {
    const denied: Call[] = [];
    const r0 = await firecrawlMap("https://example.org/", { apiKey: "test", meterClient: stub({ firecrawl_allowance_for_url: { data: 0 } }, denied) });
    assertEquals(r0.error, "firecrawl_allowance_exhausted");
    assertEquals(fetched, 0);
    const calls: Call[] = [];
    const r1 = await firecrawlMap("https://carsandbids.com/", { apiKey: "test", maxAttempts: 1, caller: "onboard-source",
      meterClient: stub({ firecrawl_allowance_for_url: { data: 2 }, firecrawl_record_url_spend: { data: 1 } }, calls) });
    assertEquals(r1.success, true);
    assertEquals(calls.map((c) => c[0]), ["firecrawl_allowance_for_url", "firecrawl_record_url_spend"]);
    assertEquals(calls[1][1].p_lane, "onboard-source");
  } finally { globalThis.fetch = realFetch; }
});

Deno.test('only original-byte requests use v2; both byte and existing HTML routes retain the allowance and spend gate', async () => {
  const realFetch = globalThis.fetch;
  try {
    for (const format of ['rawBase64', 'rawHtml']) {
      const calls: Call[] = []; const requests: any[] = [];
      globalThis.fetch = (async (input, init) => {
        requests.push({ url: String(input), body: JSON.parse(String(init?.body)) });
        return new Response(JSON.stringify({ success: true, data: format === 'rawBase64'
          ? { rawBase64: 'aW1hZ2U=', metadata: { contentType: 'image/jpeg', statusCode: 200 } }
          : { rawHtml: '<html>retained</html>' } }), { status: 200 });
      }) as typeof fetch;
      const result = await firecrawlScrape({ url: 'https://images-prod.oreillyauto.com/exact.jpg', formats: [format] },
        { apiKey: 'fixture', maxAttempts: 1, meterClient: stub({ firecrawl_allowance_for_url: { data: 1 }, firecrawl_record_url_spend: { data: 1 } }, calls) });
      assertEquals(result.success, true);
      assertEquals(requests[0].url, format === 'rawBase64' ? 'https://api.firecrawl.dev/v2/scrape' : 'https://api.firecrawl.dev/v1/scrape');
      assertEquals(requests[0].body.formats, [format]);
      assertEquals(calls.map(c => c[0]), ['firecrawl_allowance_for_url', 'firecrawl_record_url_spend']);
      assertEquals(calls[1][1].p_credits, 1);
      if (format === 'rawBase64') assertEquals(result.raw.data.rawBase64, 'aW1hZ2U=');
    }
  } finally { globalThis.fetch = realFetch; }
});

Deno.test('original-byte transport bounds oversized Content-Length and chunked envelopes before JSON parsing', async () => {
  const realFetch = globalThis.fetch;
  try {
    for (const header of [true, false]) {
      let cancelled = false; const calls: Call[] = [];
      globalThis.fetch = (async () => new Response(new ReadableStream({
        pull(controller) { controller.enqueue(new Uint8Array(1_000_000)); },
        cancel() { cancelled = true; },
      }), { headers: header ? { 'content-length': '21000001' } : {} })) as typeof fetch;
      const result = await firecrawlScrape({ url: 'https://images-prod.oreillyauto.com/exact.jpg', formats: ['rawBase64'] },
        { apiKey: 'fixture', maxAttempts: 1, meterClient: stub({ firecrawl_allowance_for_url: { data: 1 }, firecrawl_record_url_spend: { data: 1 } }, calls) });
      assertEquals(result.success, false);
      assertEquals(result.error, 'Firecrawl original-byte response too large');
      assertEquals(cancelled, true);
      assertEquals(calls.filter(c => c[0] === 'firecrawl_record_url_spend').length, 1);
    }
  } finally { globalThis.fetch = realFetch; }
});

Deno.test('fresh v2 pages keep actions, bypass stale cached results, and count one metered scrape', async () => {
  const original = globalThis.fetch;
  const calls: Call[] = [];
  const actions = [{ type: 'click', selector: '.gallery-preview .all' }];
  const payload = { url: 'https://carsandbids.com/auctions/37D7O1q0/example', formats: ['html', 'markdown'], actions };
  try {
    globalThis.fetch = async (url, init) => {
      assertEquals(String(url), 'https://api.firecrawl.dev/v2/scrape');
      assertEquals(JSON.parse(String(init?.body)), { ...payload, maxAge: 0 });
      return Response.json({ success: true, data: { html: '<div>closed</div>' } });
    };
    const result = await firecrawlScrape(payload, { apiKey: 'test', freshV2: true, maxAttempts: 1,
      meterClient: stub({firecrawl_allowance_for_url:{data:1},firecrawl_record_url_spend:{data:1}}, calls) });
    assertEquals(result.data.html, '<div>closed</div>');
    assertEquals(calls.map(c=>c[0]), ['firecrawl_allowance_for_url','firecrawl_record_url_spend']);
    assertEquals(calls[1][1].p_credits, 1);
  } finally { globalThis.fetch = original; }
});

Deno.test('v2 balance requires a successful response with a valid numeric balance', async () => {
  const { firecrawlRemainingCredits } = await import('./firecrawl.ts');
  const original = globalThis.fetch;
  try {
    for (const [status, success, value] of [[410,true,500],[200,false,500],[200,true,null],[200,true,'500'],[200,true,-1]] as const) {
      globalThis.fetch = async () => Response.json({ success, data: { remainingCredits: value } }, { status });
      assertEquals(Number.isNaN(await firecrawlRemainingCredits('test')), true);
    }
    globalThis.fetch = async () => Response.json({ success: true, data: { remainingCredits: 1 } });
    assertEquals(await firecrawlRemainingCredits('test'), 1);
  } finally { globalThis.fetch = original; }
});
