import { assert, assertEquals } from "jsr:@std/assert@1";
import {
  isWaitingCardsFeed,
  msUntilNextCraigslistPoll,
  otherCraigslistRunActive,
  OTHER_RUN_WINDOW_MS,
  readWaitingCards,
  waitingReadStopAt,
  waitingUrls,
  WAITING_CARDS_STRATEGY,
} from "./waitingCards.ts";
const equal = assertEquals;
import { type LedgerKnown, planIngests } from "./ledger.ts";

const a = "https://www.craigslist.org/view/d/tucson-1971-chevrolet-c10/aUck3wZD8bxwjcsNJeJhHF";
const b = "https://www.craigslist.org/view/d/reno-2008-honda-civic-lx/2utNZrU3K4VGp2Nv3DJStz";
const c = "https://www.craigslist.org/view/d/enid-2014-ford-fusion-se/fzn3LitFhWmW1bEsEv5nvh";

Deno.test("the database's order is kept: no score or page order is applied", () => {
  assertEquals(waitingUrls([{ url: b }, { url: a }, { url: c }]).urls, [b, a, c]);
});

Deno.test("rows that are not share URLs are dropped and counted, repeats once", () => {
  const r = waitingUrls([{ url: a }, { url: "https://tucson.craigslist.org/cto/d/x/7812345678.html" }, { url: null }, { url: a }, { url: b }]);
  assertEquals(r.urls, [a, b]);
  assertEquals(r.malformed, 2);
});

Deno.test("only its own strategy marks the feed", () => {
  assertEquals(isWaitingCardsFeed({ source_slug: "craigslist", search_criteria: { fetch_strategy: WAITING_CARDS_STRATEGY } }), true);
  assertEquals(isWaitingCardsFeed({ source_slug: "craigslist", search_criteria: { fetch_strategy: "firecrawl_html" } }), false);
  assertEquals(isWaitingCardsFeed({ source_slug: "craigslist", search_criteria: null }), false);
});

Deno.test("a failed read is an error and no URL, never a throw", async () => {
  const failing = { rpc: () => ({ abortSignal: () => Promise.resolve({ data: null, error: { message: "canceling statement due to statement timeout" } }) }) };
  const r = await readWaitingCards(failing, 3000);
  assertEquals(r.urls, []);
  assertEquals(r.receipt.error, "canceling statement due to statement timeout");
  const throwing = { rpc: () => { throw new Error("boom"); } };
  assertEquals((await readWaitingCards(throwing, 3000)).receipt.error, "boom");
  assertEquals((await readWaitingCards(failing, 100)).receipt.error, "no time left for the waiting-card read");
});

Deno.test("a read passes the window and reports the first card's live end", async () => {
  let asked: unknown = null;
  const db = { rpc: (_name: string, args: unknown) => { asked = args;
    return Promise.resolve({ data: [{ url: a, live_until: "2027-01-02T03:00:00Z" }, { url: b, live_until: "2027-01-02T04:00:00Z" }], error: null }); } };
  const r = await readWaitingCards(db, 3000, 50);
  assertEquals(asked, { p_limit: 50 });
  assertEquals(r.urls, [a, b]);
  assertEquals(r.receipt, { waiting: 2, malformed: 0, first_live_until: "2027-01-02T03:00:00Z", error: null });
});

Deno.test("the plan reads the window in its order and leaves a ledgered failure to its backoff", () => {
  const now = new Date("2027-01-02T00:00:00Z");
  const failed: LedgerKnown = { status: "failed", attempts: 1, max_attempts: 5, next_attempt_at: "2027-01-02T06:00:00Z" };
  const ledger = new Map([[a, failed]]);
  const plan = planIngests([a, b, c], new Set(), ledger, now, 20, null);
  assertEquals(plan.toIngest, [b, c]);
  assertEquals(plan.backoff, 1);
});

Deno.test("the run's stop time is fixed at its start: 20 s before the next poll-craigslist minute", () => {
  const at = (m: number, s: number) => Date.UTC(2027, 0, 2, 0, m, s);
  equal(msUntilNextCraigslistPoll(at(25, 0)), 300_000);
  equal(msUntilNextCraigslistPoll(at(28, 40)), 80_000);
  equal(waitingReadStopAt(at(28, 40)), at(29, 40));
  equal(waitingReadStopAt(at(29, 45)), at(29, 40), "a run that starts inside the margin reads nothing");
  // The stop does not move with the clock: a read that ends at 00:30:05 is still past the 00:29:40 stop.
  const stop = waitingReadStopAt(at(27, 0));
  assert(at(29, 39) < stop && at(30, 5) >= stop);
});

const runsClient = (answer: { data: unknown; error: unknown } | "throw") => {
  const seen: unknown[][] = [];
  const chain: Record<string, unknown> = {};
  for (const m of ["select", "eq", "neq", "gte", "contains", "limit"]) {
    chain[m] = (...args: unknown[]) => { seen.push([m, ...args]); return chain; };
  }
  chain.then = (ok: (v: unknown) => unknown, bad: (e: unknown) => unknown) =>
    answer === "throw" ? Promise.reject(new Error("boom")).then(ok, bad) : Promise.resolve(answer).then(ok, bad);
  return { client: { from: (t: string) => { seen.push(["from", t]); return chain; } }, seen };
};

Deno.test("another Craigslist run in progress holds the reader back; an unreadable answer holds it back too", async () => {
  const now = Date.UTC(2027, 0, 2, 0, 28, 30);
  const busy = runsClient({ data: [{ id: "other" }], error: null });
  equal(await otherCraigslistRunActive(busy.client, "mine", now), true);
  assert(busy.seen.some((c) => c[0] === "neq" && c[2] === "mine"), "its own receipt is left out");
  assert(busy.seen.some((c) => c[0] === "gte" && c[2] === new Date(now - OTHER_RUN_WINDOW_MS).toISOString()));
  equal(await otherCraigslistRunActive(runsClient({ data: [], error: null }).client, "mine", now), false);
  equal(await otherCraigslistRunActive(runsClient({ data: null, error: { message: "timeout" } }).client, "mine", now), true);
  equal(await otherCraigslistRunActive(runsClient("throw").client, "mine", now), true);
});
