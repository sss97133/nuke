// A Firecrawl cost is stated only for a scrape that was sent; the one ledger is firecrawl_spend_log, written by firecrawl.ts.
Deno.env.set("SUPABASE_URL", "https://synthetic.supabase.co");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "synthetic-key");
Deno.env.set("FIRECRAWL_API_KEY", "synthetic-key");
const { archiveFetch } = await import("./archiveFetch.ts");

// One stub for the file: the meter keeps its database client, and with it the fetch it was made with.
let allowance = 0, seen: { to: string; body: any }[] = [];
globalThis.fetch = (async (input: any, init: any) => {
  const u = new URL(input instanceof Request ? input.url : String(input));
  const raw = init?.body ?? null, body = typeof raw === "string" ? JSON.parse(raw) : null;
  seen.push({ to: u.hostname === "api.firecrawl.dev" ? "firecrawl" : u.pathname.split("/").pop()!, body });
  if (u.hostname === "api.firecrawl.dev") return Response.json({ success: true, data: { html: `<html>${"part ".repeat(400)}</html>`, markdown: "part" } });
  if (u.pathname.endsWith("/firecrawl_allowance_for_url")) return Response.json(allowance);
  if (u.pathname.endsWith("/firecrawl_record_url_spend")) return Response.json(1);
  return Response.json(init?.method === "POST" ? { id: "00000000-0000-4000-8000-000000000003" } : []);
}) as typeof fetch;

async function run(credits: number) {
  allowance = credits; seen = [];
  const result = await archiveFetch("https://parts.example.com/sku/1", { platform: "synthetic-parts", useFirecrawl: true, skipCache: true, callerName: "cost-test" });
  const count = (to: string) => seen.filter((s) => s.to === to).length;
  return { result, count, snapshotCost: seen.find((s) => s.to === "listing_page_snapshots" && s.body)?.body?.metadata?.cost_cents };
}
function equal(a: unknown, b: unknown, what: string) { if (a !== b) throw new Error(`${what}: ${a} is not ${b}`); }

Deno.test({ name: "a scrape the allowance refused is not sent and states no cost", sanitizeOps: false, sanitizeResources: false, async fn() {
  const r = await run(0);
  equal(r.count("firecrawl"), 0, "requests to Firecrawl"); equal(r.count("firecrawl_record_url_spend"), 0, "spend rows");
  equal(r.count("api_usage_logs"), 0, "phantom log rows"); equal(r.result.costCents, 0, "cost"); equal(r.snapshotCost, 0, "cost on the capture");
  equal(r.result.error, "firecrawl_allowance_exhausted", "reason");
} });
Deno.test({ name: "a scrape that was sent is recorded once, in the spend log", sanitizeOps: false, sanitizeResources: false, async fn() {
  const r = await run(1);
  equal(r.count("firecrawl"), 1, "requests to Firecrawl"); equal(r.count("firecrawl_record_url_spend"), 1, "spend rows");
  equal(r.count("api_usage_logs"), 0, "phantom log rows"); equal(r.result.costCents, 1, "cost"); equal(r.snapshotCost, 1, "cost on the capture");
} });
