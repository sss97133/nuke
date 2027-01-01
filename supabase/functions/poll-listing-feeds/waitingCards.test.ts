import { assertEquals } from "jsr:@std/assert@1";
import { isWaitingCardsFeed, readWaitingCards, waitingUrls, WAITING_CARDS_STRATEGY } from "./waitingCards.ts";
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
