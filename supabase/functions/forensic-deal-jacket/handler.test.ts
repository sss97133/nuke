/**
 * What a dealer's paper leaves behind, run with:
 *   deno test --node-modules-dir=none --allow-env --allow-read supabase/functions/forensic-deal-jacket/handler.test.ts
 *
 * A car is open to anyone and a dealer's paper is not. So the car gets a pointer (which photo, when) and no price, cost, name or stock number; the whole
 * reading goes on the photo, and a photo somebody sent in is closed to strangers before that. What a page anyone can open shows stays open, and so does a
 * photo on which nothing but the car was read. The database says which it is, and a photo it gives no answer for closes. Every id, name and amount here is
 * made up; every remote call is a stub.
 */

import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const SECRET = "sb_secret_test_forensic_01";
const IMAGE = "11111111-0000-4000-8000-000000000001";
const CAR = "22222222-0000-4000-8000-000000000002";
Deno.env.set("SUPABASE_URL", "https://example.supabase.co");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", SECRET);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: SECRET }));

const paper = {
  deal_header: { stock_number: "STK-77", sold_date: "2020-01-02", buyer_name: "Pat Example" },
  vehicle: { year: 1973, make: "Ford", model: "Bronco" },
  acquisition: { purchase_cost: 41234 },
  sale: { sale_price: 61234 },
  reconditioning: { total: 1234, line_items: [{ line_number: 1, description: "paint", amount: 1234, vendor_name: "Example Paint" }] },
  profit: { total_cost: 42468, reported_profit: 18766 },
  investments: [{ investor_name: "Sam Example", investment_amount: 5000 }],
};

const calls: { what: string; body: any }[] = [];
const asked: { what: string; body: any }[] = [];
let photo: Record<string, unknown> = {};
/** What does not work this time: a call as it stands in `calls`, or a question. */
let broken: string[] = [];
/** What the database answers: is_public_page and classify_image_origin, as far as these photos go. */
const answers: Record<string, (body: any) => unknown> = {
  is_public_page: ({ p_url }) => /^https:\/\/(auction\.example\.com|bringatrailer\.com)\//.test(p_url ?? ""),
  classify_image_origin: ({ p_source, p_url }) => (["bat", "ebay"].includes(p_source) || /bringatrailer|mecum|barrett-jackson/i.test(p_url ?? "") ? "listing" : "unknown"),
};
globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  const method = init?.method ?? (input instanceof Request ? input.method : "GET");
  const raw = init?.body ?? (input instanceof Request ? await input.text() : "");
  const what = `${method} ${url.pathname.replace("/rest/v1/", "")}`;
  const body = raw ? JSON.parse(String(raw)) : null;
  const question = what.replace("POST rpc/", "");
  if (method !== "GET") (question in answers ? asked : calls).push({ what: question in answers ? question : what, body });
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
  if (broken.includes(what) || broken.includes(question)) return json({ message: "refused" }, 400);
  if (question in answers) return json(answers[question](body));
  if (url.pathname === "/rest/v1/rpc/set_image_sensitivity") return json({ updated: 1 });
  if (url.pathname === "/rest/v1/vehicle_images" && method === "GET") {
    if (!url.searchParams.get("id")) return json([photo]);
    // Only what is asked for comes back, as the database does it.
    const cols = (url.searchParams.get("select") ?? "").split(",");
    if (broken.includes("GET one photo") && cols.includes("source_url")) return json({ message: "refused" }, 400);
    return json(Object.fromEntries(cols.map((c) => [c, photo[c] ?? null])));
  }
  if (url.pathname === "/rest/v1/vehicles" && method === "GET") return json({ origin_metadata: { kept: "as it was", deal_jacket_forensics: { sale_price: 9 } } });
  return json([]);
}) as typeof fetch;

let handler: (req: Request) => Promise<Response>;
const serve = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (fn: typeof handler) => { handler = fn; };
try { await import("./index.ts"); } finally { Deno.serve = serve; }

const post = (body: unknown) =>
  handler(new Request("https://example.supabase.co/functions/v1/forensic-deal-jacket", {
    method: "POST", headers: { Authorization: `Bearer ${SECRET}`, "Content-Type": "application/json" }, body: JSON.stringify(body),
  }));

const manual = { mode: "manual", image_id: IMAGE, vehicle_id: CAR, extraction: paper };
const again = { mode: "revalidate", vehicle_id: CAR };
const reading = (result: unknown) => ({ ai_extractions: [{ type: "forensic_deal_jacket", result }, { type: "other", kept: true }] });
const read = reading(paper);
const ONE = "33333333-0000-4000-8000-000000000003";

/** A photo in our own storage, with whatever else is said of it. */
const own = (more: Record<string, unknown> = {}) => ({
  id: IMAGE, image_url: "https://example.supabase.co/storage/v1/object/public/x/y.jpg", vehicle_id: CAR, source: "user_upload", source_url: null, is_external: false,
  documented_by_user_id: null, ...read, ...more,
});
const STORED = ["PATCH vehicle_images", "PATCH vehicles"];
const CLOSED_FIRST = ["POST rpc/set_image_sensitivity", ...STORED];

for (const [name, body] of [["a paper read elsewhere", manual], ["a paper scored again", again]] as const) {
  /** What the function did with a photo, and what it answered. In a list of photos one that fails is reported and the others go on. */
  const run = async (p: Record<string, unknown>, ...fails: string[]) => {
    calls.length = asked.length = 0;
    photo = p;
    broken = fails;
    // deno-lint-ignore no-explicit-any
    const res = await post(body === manual ? { ...manual, extraction: (p as any).ai_extractions[0].result } : body);
    broken = [];
    const out = await res.json();
    return { did: calls.map((c) => c.what), failed: body === manual ? (res.status === 500 && out.success === false && out.error) : out.results.error, status: res.status };
  };

  Deno.test(`${name}: the photo closes, then takes the reading, and the car gets a pointer`, async () => {
    assertEquals(await run(own()), { did: CLOSED_FIRST, failed: body === manual ? false : undefined, status: 200 });
    const [closed, reading, car] = calls.map((c) => c.body);
    assertEquals([closed.p_image_ids, closed.p_sensitive, closed.p_sensitive_type], [[IMAGE], true, "document"]);
    // deno-lint-ignore no-explicit-any
    assertEquals(reading.ai_extractions.map((e: any) => e.type), ["other", "forensic_deal_jacket"]);
    assertEquals(reading.ai_extractions[1].result, paper);
    assertEquals(Object.keys(car), ["origin_metadata"]);
    assertEquals(Object.keys(car.origin_metadata), ["kept", "deal_jacket_forensics"]);
    assertEquals(Object.keys(car.origin_metadata.deal_jacket_forensics), ["image_id", "analyzed_at"]);
    assertEquals(car.origin_metadata.deal_jacket_forensics.image_id, IMAGE);
    for (const word of ["61234", "41234", "18766", "Pat", "Sam", "STK-77"]) assert(!JSON.stringify(car).includes(word), word);
  });

  Deno.test(`${name}: a photo sent in by its link closes too, although it is marked as external`, async () => {
    assertEquals((await run(own({ image_url: "https://photos.example.net/paper.jpg", source: "ai_ingest", is_external: true }))).did, CLOSED_FIRST);
    assertEquals(asked, [
      { what: "is_public_page", body: { p_url: null } },
      { what: "is_public_page", body: { p_url: "https://photos.example.net/paper.jpg" } },
      { what: "classify_image_origin", body: { p_source: "ai_ingest", p_url: null } },
    ]);
  });

  Deno.test(`${name}: a photo somebody sent in closes, whatever its file or its source word is called`, async () => {
    const named = "https://example.supabase.co/storage/v1/object/public/x/Mecum_settlement.jpg";
    for (const p of [own({ image_url: named, source: "ai_ingest" }), own({ image_url: named, documented_by_user_id: ONE }), own({ source: "ebay", documented_by_user_id: ONE }), own({ source: "bat", documented_by_user_id: ONE })]) {
      assertEquals((await run(p)).did, CLOSED_FIRST);
    }
  });

  Deno.test(`${name}: a photo on which nothing but the car was read stays open, and one word or amount more closes it`, async () => {
    const empty = { vehicle: { year: 1973, make: "Ford", odometer: 51234 }, deal_header: { buyer_name: null, stock_number: " " }, sale: { sale_price: 0 }, investments: [], trade_in: null, raw_notes: "",
      math_verification: { profit_math_correct: false, discrepancies: ["no sums on it"] } };
    assertEquals((await run(own(reading(empty)))).did, STORED);
    for (const more of [{ deal_header: { buyer_name: "Pat Example" } }, { reconditioning: { line_items: [{ amount: 1 }] } }, { raw_notes: "paid" }]) {
      assertEquals((await run(own(reading({ ...empty, ...more })))).did, CLOSED_FIRST);
    }
  });

  Deno.test(`${name}: what a public page shows stays open, whether we keep a copy or not`, async () => {
    for (const p of [own({ source: "import", source_url: "https://auction.example.com/lot/7", documented_by_user_id: ONE }), own({ source: "bat" }), own({ source: "import", image_url: "https://bringatrailer.com/wp-content/y.jpg", is_external: true })]) {
      assertEquals((await run(p)).did, STORED);
    }
  });

  Deno.test(`${name}: a photo nobody can tell anything about closes`, async () => {
    assertEquals((await run(own({ source: "bat", source_url: "https://auction.example.com/lot/7" }), "is_public_page", "classify_image_origin")).did, CLOSED_FIRST);
  });

  Deno.test(`${name}: nothing is stored when the photo cannot be read or closed, and no pointer when the reading was not stored`, async () => {
    for (const [fails, did, why] of [
      ["GET one photo", [], "could not be read"],
      ["POST rpc/set_image_sensitivity", CLOSED_FIRST.slice(0, 1), "could not be closed"],
      ["PATCH vehicle_images", CLOSED_FIRST.slice(0, 2), "was not stored"],
    ] as const) {
      const out = await run(own(), fails);
      assertEquals(out.did, [...did], fails);
      assert(String(out.failed).includes(why), `${fails}: ${out.failed}`);
    }
  });
}
