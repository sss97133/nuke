// deno test --allow-read supabase/functions/mcp-connector/advisor/comps_retry_test.ts
// A comparable-sales query that times out is asked again as it was, not widened to every model of the make.
import { handleEvaluateListing } from "./evaluate_listing.ts";

function assert(cond: boolean, msg: string): asserts cond {
  if (!cond) throw new Error(msg);
}

const comps = [205000, 209000, 212000, 216000, 218000].map((p, i) => ({
  vehicle_id: null,
  yr: 1991,
  mk: "Porsche",
  mdl: "911 Turbo",
  sale_price: p,
  listing_url: `https://bringatrailer.com/listing/1991-porsche-911-turbo-${i + 20}/`,
  platform: "bat",
  sold_date: `2026-0${i + 1}-01`,
}));
const timeout = { message: "canceling statement due to statement timeout" };

/** Answers the nth comps call with answers[n] (the last one repeats) and records the model each call asked for. */
async function check(answers: Array<{ data: unknown; error: unknown }>) {
  const models: unknown[] = [];
  const chain = (): unknown => {
    const p: Record<string, unknown> = {};
    for (const m of ["select", "eq", "in", "ilike", "is", "not", "or", "order", "limit"]) p[m] = () => p;
    p.maybeSingle = () => Promise.resolve({ data: null, error: null });
    p.then = (res: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null }).then(res);
    return p;
  };
  const db = {
    from: () => chain(),
    rpc: (name: string, args: Record<string, unknown>) => {
      if (name !== "get_comps_combined") return Promise.resolve({ data: [], error: null });
      models.push(args.p_model);
      return Promise.resolve(answers[Math.min(models.length, answers.length) - 1]);
    },
  };
  const until = Math.floor(Date.now() / 1000) + 9 * 86400;
  const html = `<html><head><meta property="og:title" content="1991 Porsche 911 Turbo">
<script type="application/ld+json">{"@type":"Product","name":"1991 Porsche 911 Turbo","description":"5-speed","image":["https://bringatrailer.com/wp-content/uploads/a.jpg"],"offers":{"price":120000}}</script></head>
<body><span class="listing-available-countdown" data-until="${until}"></span>Place Bid</body></html>`;
  const realFetch = globalThis.fetch;
  globalThis.fetch = ((input: RequestInfo | URL) =>
    String(input).includes("bringatrailer.com/listing")
      ? Promise.resolve(new Response(html, { status: 200 }))
      : Promise.reject(new Error("no network in test"))) as typeof fetch;
  try {
    const res = await handleEvaluateListing(
      { sb: () => db, callEdgeApi: () => Promise.resolve({ data: [] }) },
      { url: "https://bringatrailer.com/listing/1991-porsche-911-turbo-105/" },
    );
    return { models, verdict: String((res.structuredContent as unknown as Record<string, unknown>).verdict) };
  } finally {
    globalThis.fetch = realFetch;
  }
}

Deno.test("a timed-out comps query is asked again unchanged and its answer used", async () => {
  const { models, verdict } = await check([{ data: null, error: timeout }, { data: comps, error: null }]);
  assert(models.length === 2 && models[0] === models[1] && models[0] != null, JSON.stringify(models));
  assert(/similar cars sold for/.test(verdict), verdict);
});

Deno.test("an answer is not asked for twice", async () => {
  const { models } = await check([{ data: comps, error: null }]);
  assert(models.length === 1, JSON.stringify(models));
});

Deno.test("an empty answer still widens at once, and a second failure still reaches the wider question", async () => {
  const empty = await check([{ data: [], error: null }]);
  assert(empty.models.length >= 2 && empty.models.at(-1) === null && empty.models[0] !== empty.models[1], JSON.stringify(empty.models));
  const down = await check([{ data: null, error: timeout }]);
  assert(down.models[0] === down.models[1] && down.models.at(-1) === null, JSON.stringify(down.models));
});
