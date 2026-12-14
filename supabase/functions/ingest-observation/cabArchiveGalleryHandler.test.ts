const fixture = "https://fixture.supabase.co";
const key = "sb_secret_cab_gallery_test";
const before = [Deno.env.get("SUPABASE_URL"), Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")];
Deno.env.set("SUPABASE_URL", fixture);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
let handler: (req: Request) => Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (fn: typeof handler) => { handler = fn; };
try { await import("./index.ts"); } finally { Deno.serve = serve; }

Deno.test("retained gallery intake accepts only service-bound selectors and refuses absent source material", async () => {
  const request = (body: unknown, apikey = key) => handler(new Request(fixture + "/functions/v1/ingest-observation", {
    method: "POST", headers: { "Content-Type": "application/json", apikey }, body: JSON.stringify(body),
  }));
  const old = globalThis.fetch;
  const calls: string[] = [];
  globalThis.fetch = async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    calls.push((init?.method ?? "GET") + " " + url.pathname);
    if (url.origin !== fixture || init?.method !== "GET") throw new Error("Unapproved fetch");
    return Response.json([]);
  };
  try {
    const selectors = { mode: "cab_archived_gallery_v1", snapshot_id: "11111111-2222-3333-4444-555555555555",
      source_observation_id: "22222222-3333-4444-5555-666666666666", dry_run: true };
    const statuses = [
      (await request(selectors, "invalid")).status,
      (await request({ ...selectors, dry_run: false, vehicle_id: selectors.snapshot_id })).status,
      (await request({ ...selectors, dry_run: undefined })).status,
      (await request(selectors)).status,
    ];
    if (statuses.join("/") !== "401/400/400/409" || calls.join() !== "GET /rest/v1/listing_page_snapshots") {
      throw new Error(JSON.stringify({ statuses, calls }));
    }
  } finally {
    globalThis.fetch = old;
    ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"].forEach((name, i) => {
      if (before[i] === undefined) Deno.env.delete(name);
      else Deno.env.set(name, before[i]!);
    });
  }
});
