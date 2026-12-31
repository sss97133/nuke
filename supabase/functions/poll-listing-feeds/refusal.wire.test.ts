// The whole poll of one feed with every request answered here: nothing leaves this file. Firecrawl has a key and an allowance.
import { createIntakeBudget, intakeThrottle } from "./ledger.ts";

Deno.env.set("SUPABASE_URL", "https://fixture.supabase.co");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "fixture-key");
Deno.env.set("FIRECRAWL_API_KEY", "fixture-key");
const page = `<html>${"text ".repeat(400)}</html>`;
let site: () => Response = () => new Response(page);
let asked: string[] = [], feedRow: any = null;
const real = globalThis.fetch, serve = Deno.serve;
globalThis.fetch = (async (input: any, init: any) => {
  const u = new URL(input instanceof Request ? input.url : String(input));
  if (u.hostname === "classiccars.com" || u.hostname === "cars.ksl.com") { asked.push("site"); return site(); }
  if (u.hostname === "api.firecrawl.dev") { asked.push("firecrawl"); return Response.json({ success: true, data: { html: page, markdown: "text" } }); }
  if (u.hostname !== "fixture.supabase.co") throw new Error(`unexpected request to ${u.hostname}`);
  if (u.pathname.includes("/rpc/firecrawl_allowance")) return Response.json(5);
  if (u.pathname.endsWith("/listing_feeds") && init?.method === "PATCH") feedRow = JSON.parse(init.body);
  return Response.json(u.pathname.includes("/rpc/") ? null : []);
}) as typeof fetch;
(Deno as any).serve = () => {};
const { pollFirecrawlHtmlFeed } = await import("./index.ts");
(Deno as any).serve = serve;
const { createClient } = await import("https://esm.sh/@supabase/supabase-js@2.45.4");

async function poll(source_slug: string, feed_url: string, answer: () => Response) {
  site = answer; asked = []; feedRow = null;
  const db = createClient("https://fixture.supabase.co", "fixture-key", { auth: { persistSession: false } });
  await pollFirecrawlHtmlFeed(db, { id: "f", source_slug, display_name: "fixture", feed_url, error_count: 0, poll_interval_minutes: 60,
    search_criteria: { fetch_strategy: "firecrawl_html", prefer_direct_fetch: true, listing_url_regex: "https://classiccars\\.com/listings/view/\\d+" } },
    createIntakeBudget(intakeThrottle({}), Date.now()));
  return { asked: asked.join(","), row: feedRow };
}
function equal(a: unknown, b: unknown) { if (a !== b) throw new Error(`${a} is not ${b}`); }
const options = { sanitizeOps: false, sanitizeResources: false };
const CC = "https://classiccars.com/listings/find?sort=recent&p=1";

Deno.test({ name: "after a 403 the poll ends: no second plain request and none through Firecrawl", ...options, async fn() {
  const r = await poll("classiccars", CC, () => new Response("no", { status: 403 }));
  equal(r.asked, "site"); equal(r.row.last_error, "blocked by site: HTTP 403 on the plain request"); equal(r.row.error_count, 1);
} });
Deno.test({ name: "a block page under status 200 ends it too", ...options, async fn() {
  const r = await poll("classiccars", CC, () => new Response(`<html><title>Access denied</title>${"text ".repeat(400)}</html>`));
  equal(r.asked, "site"); equal(r.row.last_error, "blocked by site: block page on the plain request");
} });
Deno.test({ name: "a page that did not load is no refusal and keeps its fallback", ...options, async fn() {
  const r = await poll("classiccars", CC, () => new Response("down", { status: 500 }));
  equal(r.asked.endsWith("firecrawl"), true); equal(r.asked.startsWith("site,site"), true);
} });
Deno.test({ name: "KSL alone goes on to its own allowance", ...options, async fn() {
  const r = await poll("ksl", "https://cars.ksl.com/search", () => new Response("no", { status: 403 }));
  equal(r.asked, "site,firecrawl");
} });
Deno.test("put the real fetch back", () => { globalThis.fetch = real; });
