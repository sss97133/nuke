// A failed "which comments do we hold" lookup writes nothing, and the queue row that asked stays retryable, with a limit.
// Both real handlers, stubbed network.
function eq(a: unknown, b: unknown, what: string) {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`);
}
const KEY = "sb_secret_test_held_lookup";
const VEHICLE = "10000000-0000-4000-8000-000000000001";
const LOT = "https://bringatrailer.com/listing/test-lot/";
Deno.env.set("SUPABASE_URL", "https://db.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", KEY);
type Handler = (req: Request) => Promise<Response>;
const handlers: Handler[] = [];
const serve = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (fn: Handler) => { handlers.push(fn); };
try {
  await import("./index.ts");
  await import("../process-import-queue/index.ts");
} finally { Deno.serve = serve; }
const [readComments, runQueue] = handlers;

const page = `<html>${" ".repeat(1200)}<script>{"comments":[{"id":7,"type":"comment","content":"Nice car","authorName":"someone","timestamp":1766500000}],"x":1}</script></html>`;
type Write = { method: string; path: string; body: any };

async function call(handler: Handler, body: unknown, answer: (path: string, method: string, url: URL) => Response | undefined) {
  const writes: Write[] = [];
  const realFetch = globalThis.fetch, realTimeout = globalThis.setTimeout;
  // The reader pauses 1-3 s before it asks BaT.
  globalThis.setTimeout = ((fn: () => void, ms?: number) => realTimeout(fn, ms && ms >= 1000 && ms <= 3000 ? 0 : ms)) as typeof setTimeout;
  globalThis.fetch = async (input: any, init?: any) => {
    const req = new Request(input, init), url = new URL(req.url);
    const text = req.method === "GET" ? "" : await req.text();
    if (req.method !== "GET") writes.push({ method: req.method, path: url.pathname, body: text ? JSON.parse(text) : null });
    return answer(url.pathname, req.method, url) ?? Response.json([]);
  };
  try {
    const res = await handler(new Request("https://edge.test/", { method: "POST",
      headers: { Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" }, body: JSON.stringify(body) }));
    return { status: res.status, body: await res.json(), writes };
  } finally { globalThis.fetch = realFetch; globalThis.setTimeout = realTimeout; }
}

const read = (held: () => Response) => call(readComments, { auction_url: LOT, vehicle_id: VEHICLE }, (path, method) => {
  if (path === "/listing/test-lot/") return new Response(page);
  if (path === "/rest/v1/auction_comments" && method === "GET") return held();
});
const commentWrites = (writes: Write[]) => writes.filter((w) => w.path === "/rest/v1/auction_comments").length;

Deno.test({ name: "a failed held-comment lookup is an error and writes no comments", sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const failed = await read(() => Response.json({ message: "canceling statement due to statement timeout", code: "57014" }, { status: 500 }));
  eq(failed.status, 500, "status");
  eq(failed.body.error, "Comment replay lookup failed: canceling statement due to statement timeout", "error");
  eq(commentWrites(failed.writes), 0, "comment writes");
  // The same page with an answered lookup does write, so the zero above is the stop and not an unread page.
  eq(commentWrites((await read(() => Response.json([]))).writes), 1, "comment writes when none are held");
  eq(commentWrites((await read(() => Response.json([{ bat_comment_id: 7 }]))).writes), 0, "comment writes when it is held");
} });

async function queueRow(attempts: number, fallback: Response) {
  const { writes } = await call(runQueue, { batch_size: 1 }, (path) => {
    if (path === "/rest/v1/rpc/claim_import_queue_batch") return Response.json([{ id: "q1", listing_url: LOT, attempts }]);
    if (path === "/functions/v1/extract-bat-core") return Response.json({ success: true, created_vehicle_ids: [VEHICLE], comments_written: 0 });
    if (path === "/functions/v1/extract-auction-comments") return fallback;
    if (path === "/rest/v1/vehicles") return Response.json([{ id: VEHICLE }]);
  });
  const row = writes.filter((w) => w.path === "/rest/v1/import_queue" && w.method === "PATCH").at(-1)!.body;
  return { status: row.status, retry: row.next_attempt_at != null };
}
Deno.test({ name: "the queue row retries after a failed comment read, up to its limit", sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const failed = () => Response.json({ error: "Comment replay lookup failed: connection reset" }, { status: 500 });
  eq(await queueRow(1, failed()), { status: "pending", retry: true }, "first attempt");
  eq(await queueRow(5, failed()), { status: "failed", retry: false }, "last attempt");
  eq(await queueRow(1, Response.json({ success: true })), { status: "complete", retry: false }, "answered");
} });
