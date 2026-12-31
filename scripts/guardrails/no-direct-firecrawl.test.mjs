import assert from "node:assert/strict";
import test from "node:test";
import { check, DOOR } from "./no-direct-firecrawl.mjs";

const OLD = "await fetch('https://api.firecrawl.dev/v1/scrape', {";
const one = (rel, text, known = {}) => check([{ rel, text }], known);

test("a new direct call fails, on any address and through the SDK", () => {
  for (const t of [OLD, 'const u = "https://api.firecrawl.dev/v2/scrape";', "`https://api.firecrawl.dev/v2/crawl`",
    'import F from "npm:@mendable/firecrawl-js";', "new FirecrawlApp({ apiKey })"]) assert.equal(one("a/index.ts", t).length, 1, t);
});
test("the metered file and the free balance read pass", () => {
  assert.deepEqual(one(DOOR, OLD), []);
  assert.deepEqual(one("a/index.ts", "fetch('https://api.firecrawl.dev/v2/team/credit-usage')"), []);
  assert.deepEqual(one("a/index.ts", "await firecrawlScrape({ url })"), []);
});
test("a listed file keeps its count, cannot add one, and cannot be repointed to a working address", () => {
  const known = { "a/index.ts": 1 };
  assert.deepEqual(one("a/index.ts", OLD, known), []);
  assert.equal(one("a/index.ts", `${OLD}\n${OLD}`, known).length, 2);
  for (const t of [OLD.replace("v1", "v2"), OLD.replace("/scrape", "/scrape/../../v2/scrape"), `fetch(old ? "https://api.firecrawl.dev/v1/scrape" : "https://x.firecrawl.dev/v2/scrape")`])
    assert.match(one("a/index.ts", t, known)[0], /working address/, t);
});
test("a listed file that was fixed or removed has to leave the list", () => {
  assert.match(one("a/index.ts", "", { "a/index.ts": 1 })[0], /remove the entry/);
  assert.match(check([], { "a/index.ts": 1 })[0], /no such file/);
});
