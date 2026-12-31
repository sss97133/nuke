/**
 * What a read document leaves on the car, run with:
 *   deno test --no-check --node-modules-dir=none --allow-env --allow-read supabase/functions/link-document-entities/handler.test.ts
 *
 * A car is open to anyone and the paper is not. The car gets a pointer (which document, when) and what the paper says about the car itself. The price, the
 * names and the stock number go to ingest-observation under the paper's own source, whose label decides who reads them. Every id, name and amount here is
 * made up; every remote call is a stub.
 */

import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const SECRET = "sb_secret_test_link_01";
const CAR = "22222222-0000-4000-8000-000000000002";
const DOCUMENT = "33333333-0000-4000-8000-000000000003";
Deno.env.set("SUPABASE_URL", "https://example.supabase.co");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", SECRET);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: SECRET }));

// deno-lint-ignore no-explicit-any
const calls: { what: string; body: any }[] = [];
globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  const method = init?.method ?? (input instanceof Request ? input.method : "GET");
  const raw = init?.body ?? (input instanceof Request ? await input.text() : "");
  if (method !== "GET") calls.push({ what: `${method} ${url.pathname.replace("/rest/v1/", "")}`, body: raw ? JSON.parse(String(raw)) : null });
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
  if (url.pathname === "/functions/v1/ingest-observation") return json({ observation_id: "44444444-0000-4000-8000-000000000004" });
  if (url.pathname === "/rest/v1/vehicles" && method === "GET") {
    return json(url.searchParams.get("select") === "origin_metadata" ? { origin_metadata: { kept: "as it was" } } : [{ id: CAR }]);
  }
  return json([]);
}) as typeof fetch;

let handler: (req: Request) => Promise<Response>;
const serve = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (fn: typeof handler) => { handler = fn; };
try { await import("./index.ts"); } finally { Deno.serve = serve; }

for (const document of [DOCUMENT, undefined]) {
  Deno.test(`a dealer's sheet, ${document ? "filed" : "not filed"} as a deal document`, async () => {
    calls.length = 0;
    const res = await handler(new Request("https://example.supabase.co/functions/v1/link-document-entities", {
      method: "POST", headers: { Authorization: `Bearer ${SECRET}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        queue_id: "q", deal_document_id: document, document_type: "deal_jacket", storage_path: "papers/x.jpg",
        extraction_data: { extracted_data: {
          vin: "2U87X3N100001", year: 1973, make: "Pontiac", model: "Firebird", color: "red", odometer: 50123,
          sale_price: 61234, stock_number: "STK-77", buyer_name: "Pat Example", seller_name: "Sam Example", sold_date: "2020-01-02",
        } },
      }),
    }));
    assertEquals(res.status, 200);
    await res.body?.cancel();
    const cars = calls.filter((c) => c.what.endsWith(" vehicles"));
    assertEquals(cars.map((c) => c.what), ["PATCH vehicles"]);
    const car = cars[0].body;
    assertEquals(Object.keys(car).sort(), ["color", "mileage", "origin_metadata", "vin", "vin_source"]);
    assertEquals(Object.keys(car.origin_metadata), ["kept", "deal_jacket_ocr"]);
    assertEquals(Object.keys(car.origin_metadata.deal_jacket_ocr), ["deal_jacket"]);
    assertEquals(Object.keys(car.origin_metadata.deal_jacket_ocr.deal_jacket), document ? ["extracted_at", "deal_document_id"] : ["extracted_at"]);
    for (const word of ["61234", "Pat", "Sam", "STK-77", "2020-01-02"]) assert(!JSON.stringify(car).includes(word), word);
    // Nothing is lost: the paper's own source takes them.
    const filed = calls.filter((c) => c.what === "POST /functions/v1/ingest-observation").map((c) => c.body);
    assert(filed.some((o) => o.source_slug === "deal-jacket-ocr" && o.structured_data.sale_price === 61234 && o.structured_data.buyer_name === "Pat Example"), "the paper's observation");
  });
}
