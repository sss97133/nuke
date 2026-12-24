import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { answerFailure, BACKGROUND_FAILED, replyFirst, wantsBackground } from "./replyFirst.ts";

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status });

async function withRuntime(run: (held: Promise<unknown>[], logged: string[]) => Promise<void>) {
  const held: Promise<unknown>[] = [], logged: string[] = [], original = console.error;
  // deno-lint-ignore no-explicit-any
  const g = globalThis as any;
  g.EdgeRuntime = { waitUntil: (work: Promise<unknown>) => { held.push(work); } };
  console.error = (...args: unknown[]) => { logged.push(args.map(String).join(" ")); };
  try { await run(held, logged); } finally { delete g.EdgeRuntime; console.error = original; }
}

Deno.test("only the literal true opts in", () => {
  assertEquals(wantsBackground({ background: true }), true);
  for (const body of [{}, null, undefined, "background", [], { background: "true" }, { background: 1 }, { background: false }]) {
    assertEquals(wantsBackground(body), false);
  }
});

Deno.test("202 goes out before the work ends, and a good run logs nothing", () => withRuntime(async (held, logged) => {
  let finish!: (r: Response) => void, done = false;
  const answer = await replyFirst("job", () => new Promise<Response>((r) => { finish = r; }).then((r) => { done = true; return r; }), { receipt_id: "r1" }, { "X-Test": "1" });
  assertEquals([answer.status, answer.headers.get("X-Test"), done], [202, "1", false]);
  assertEquals(await answer.json(), { success: true, accepted: true, background: true, receipt_id: "r1" });
  finish(json({ success: true }));
  await held[0];
  assertEquals([done, logged], [true, []]);
}));

Deno.test("a thrown error, a non-2xx answer and success:false are each logged once, and never reject", () => withRuntime(async (held, logged) => {
  const works = [
    () => Promise.reject(new Error("boom")),
    () => { throw new Error("early"); },
    () => Promise.resolve(json({ success: false, error: "cursor read failed" }, 503)),
    () => Promise.resolve(json({ success: false, backoff: true })),
  ];
  for (const work of works) assertEquals((await replyFirst("job", work, {}, {})).status, 202);
  await Promise.all(held);
  assertEquals(logged.sort(), [
    `${BACKGROUND_FAILED} job HTTP 200: {"success":false,"backoff":true}`,
    `${BACKGROUND_FAILED} job HTTP 503: cursor read failed`,
    `${BACKGROUND_FAILED} job boom`,
    `${BACKGROUND_FAILED} job early`,
  ]);
}));

Deno.test("without a runtime that keeps work alive the caller gets the real answer", async () => {
  const answer = await replyFirst("job", () => Promise.resolve(json({ rows: 2 }, 207)), {}, {});
  assertEquals([answer.status, await answer.json()], [207, { rows: 2 }]);
  assertEquals(await answerFailure(new Response("not json", { status: 502 })), "HTTP 502: null");
});
