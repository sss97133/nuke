import { parseSsrPage, plausibleAuctionInstant, vinByLabel } from "./ssrPage.ts";
import { settleSlice, withoutRefused } from "./targets.ts";

const page = (band: string, extra = "") =>
  `<title>1996 Porsche 993 Turbo — Sold | PCARMARKET</title><img src="https://assets.basta.app/a/images/1?width=1000&amp;quality=75"/><meta property="og:url" content="https://www.pcarmarket.com/results/x"/>` +
  `<p>Bids</p><p class="a"><svg><path/></svg>9</p>` +
  `<div class="x"><span class="flex h-6 items-center"><span class="whitespace-nowrap font-semibold">${band}</span></span><p data-slot="text" class="z">$127,000</p></div>` +
  `<h2>Car Details</h2><dl><div class="contents"><dt class="a">Year</dt><dd class="b">1996</dd></div><div><dt>Make</dt><dd>Porsche</dd></div>` +
  `<div><dt>Model</dt><dd>911 Turbo</dd></div><div><dt>VIN</dt><dd>WP0AC2995TS375612</dd></div><div><dt>Mileage Shown</dt><dd>37,300 mi</dd></div>` +
  `<div><dt>Ended</dt><dd><span>Mar 15, 2019, 8:30 PM</span></dd></div></dl>` +
  `<ul><li class="x"><span class="truncate font-medium text-xs">amy</span><time dateTime="2019-03-15T20:29:00Z" class="s">x</time></div><span class="p"><span class="font-bold text-xs uppercase tracking-wide opacity-80">Sold</span><span class="b">$127,000</span></span></li></ul>${extra}`;

Deno.test("Sold label means sold price", () => {
  const l = parseSsrPage(page("Sold"))!;
  if (l.auctionOutcome !== "sold" || l.salePrice !== 127000) throw new Error(JSON.stringify(l));
  if (l.year !== 1996 || l.vin !== "WP0AC2995TS375612" || l.mileage !== 37300 || l.bidCount !== 9) throw new Error(JSON.stringify(l));
  if (l.auctionEndDate !== "2019-03-15T20:30:00.000Z") throw new Error(String(l.auctionEndDate));
  if (l.images.length !== 1 || l.images[0].includes("?")) throw new Error(JSON.stringify(l.images));
});

Deno.test("Final bid label is a high bid, never a sale", () => {
  const l = parseSsrPage(page("Final bid"))!;
  if (l.auctionOutcome !== "reserve_not_met" || l.salePrice !== 127000) throw new Error(JSON.stringify(l));
});

Deno.test("a page without Car Details is null", () => {
  if (parseSsrPage("<title>Rolex</title>") !== null) throw new Error("expected null");
});

Deno.test("entities decode in one pass", () => {
  const l = parseSsrPage(page("Sold").replace("<title>1996", "<title>1996 &amp;lt; Rock &amp; Roll"))!;
  if (!l.title.includes("&lt; Rock & Roll")) throw new Error(l.title);
});

Deno.test("bid history rows carry user, time, kind and amount", () => {
  const l = parseSsrPage(page("Sold"))!;
  if (JSON.stringify(l.bids) !== JSON.stringify([{ user: "amy", at: "2019-03-15T20:29:00Z", amount: 127000, kind: "sold" }])) throw new Error(JSON.stringify(l.bids));
});

Deno.test("Bid to label (2026-10 onward) is a high bid on an ended lot, never a sale", () => {
  const l = parseSsrPage(page("Bid to"))!;
  if (l.auctionOutcome !== "reserve_not_met" || l.salePrice !== 127000 || l.auctionLive) throw new Error(JSON.stringify(l));
});

Deno.test("Current bid is an open lot: its Ending clock is read past the calendar button", () => {
  const html = page("Current bid").replace("<dt>Ended</dt><dd><span>Mar 15, 2019, 8:30 PM</span></dd>",
    `<dt class="py-1 font-bold">Ending</dt><dd class="m-0"><span class="flex"><span><span>Mar 15, 2019, 8:02 PM</span></span><button type="button">Add to calendar</button></span></dd>`);
  const l = parseSsrPage(html)!;
  if (!l.auctionLive || l.auctionOutcome !== "ended_unknown" || l.salePrice !== undefined) throw new Error(JSON.stringify(l));
  if (l.auctionEndDate !== "2019-03-15T20:02:00.000Z") throw new Error(String(l.auctionEndDate));
  if (l.currentBid !== 127000) throw new Error(String(l.currentBid));
});

Deno.test("only an open lot has a current bid", () => {
  for (const label of ["Sold", "Final bid", "Bid to"]) {
    if (parseSsrPage(page(label))!.currentBid !== undefined) throw new Error(label);
  }
});

Deno.test("an end clock PCARMARKET cannot have is refused, not clamped", () => {
  const now = Date.parse("2026-12-09T00:00:00Z");
  for (const bad of ["2437-07-19T00:00:00Z", "2265-01-01T00:00:00Z", "2036-10-27T00:00:00Z", "1884-04-23T00:00:00Z", "1987-10-02T00:00:00Z", "nope"]) {
    if (plausibleAuctionInstant(bad, now) !== undefined) throw new Error(bad);
  }
  if (plausibleAuctionInstant("2026-10-08T18:58:00Z", now) !== "2026-10-08T18:58:00.000Z") throw new Error("ok clock refused");
  const l = parseSsrPage(page("Sold").replace("Mar 15, 2019", "Jul 19, 2437"))!;
  if (l.auctionEndDate !== undefined) throw new Error(String(l.auctionEndDate));
});

Deno.test("settle slice rotates through every candidate across 10-minute slots", () => {
  const rows = Array.from({ length: 10 }, (_, i) => i);
  const seen = new Set<number>();
  for (let slot = 0; slot < 4; slot++) for (const r of settleSlice(rows, 3, slot * 600_000)) seen.add(r);
  if (seen.size !== 10) throw new Error(String([...seen]));
  if (settleSlice([], 3).length !== 0 || settleSlice(rows, 0).length !== 0 || settleSlice([1], 6).length !== 1) throw new Error("bounds");
});

// Trimmed from lot pages read 2026-12-30: the page's own record sits among its neighbours'.
const record = (lot: string, unit: string) =>
  `{id:"1",saleId:"2",slugFullPath:"pcar/${lot}/item-name",itemNumber:1,status:"ITEM_CLOSED",itemResult:"WON",title:"t",currency:"${unit}",currentBid:12700000,totalBids:9}`;

Deno.test("the currency is the one this lot's own record states", () => {
  const code = (extra: string) => parseSsrPage(page("Sold", `<script>${extra}</script>`))!.currency;
  if (code(record("other", "EUR") + record("x", "USD")) !== "USD") throw new Error("own record");
  if (code(record("x", "USD") + record("x", "USD")) !== "USD") throw new Error("repeated record");
  if (code(record("other", "USD")) !== undefined) throw new Error("a neighbour's currency is not this lot's");
  if (code(record("x", "USD") + record("x", "CAD")) !== undefined) throw new Error("records that disagree");
  if (code("") !== undefined) throw new Error("nothing stated, nothing assumed");
});

Deno.test("miles are the stated number, never a digit of the remark after it", () => {
  const cases: [string, number | undefined][] = [["48,808 (5-digit)", 48808], ["48,808 mi (5-digit odometer)", 48808], ["48,361 mi (TMU)", 48361],
    ["250,000 mi (TMU)", 250000], ["(TMU)", undefined], ["48,808 mi, 5-digit odometer", 48808], ["5-digit odometer: 48,808", 48808], ["37,300 mi", 37300], ["", undefined]];
  for (const [stated, miles] of cases) {
    const got = parseSsrPage(page("Sold").replace("37,300 mi", stated))!.mileage;
    if (got !== miles) throw new Error(`${stated}: ${got}`);
  }
});

Deno.test("a VIN is read from the visible text next to its label, and from nowhere else", () => {
  const cases: [string, string | undefined][] = [
    ["<p>VIN: <b>WP0AC2995TS375612</b></p>", "WP0AC2995TS375612"], ["<dt>Chassis No.</dt><dd>9111310128</dd>", "9111310128"], ["<p>Chassis number 124379N618377.</p>", "124379N618377"],
    [`<script>{"vin":"PVPK12BVMYVGHX"}</script>`, undefined], ["<script>var vinX7Y5CDDT4P9ZA=1</script>", undefined], [`<img alt="x" data-vin="WP0AC2995TS375612">`, undefined],
    ["<p>Chassis FEATURES include a cage</p>", undefined], ["<p>The chassis was restored in 2011</p>", undefined], ["<p>VIN 123456789</p>", undefined], ["<p>VIN 000000</p>", undefined],
    ["<p>Bovin WP0AC2995TS375612</p>", undefined], ["<!-- VIN WP0AC2995TS375612 -->", undefined], ["<p>VIN WP0AC2995TS375612EXTRA99</p>", undefined]];
  for (const [html, vin] of cases) if (vinByLabel(html) !== vin) throw new Error(`${html}: ${vinByLabel(html)}`);
});

Deno.test("a lot with an open contradiction item is not read again; the others are, and a failed look-up skips none", async () => {
  const rows = ["a-1", "b-2", "c-3"].map((x) => ({ id: x, source_url: `https://pcarmarket.com/auction/${x}` }));
  const asked: unknown[][] = [];
  const db = (answer: unknown) => ({ from: (t: string) => { const q: any = { select: () => q, in: (...a: unknown[]) => (asked.push([t, ...a]), q), is: (...a: unknown[]) => (asked.push(a), q), eq: (...a: unknown[]) => (asked.push(a), Promise.resolve(answer)) }; return q; } });
  const left = async (answer: unknown) => (await withoutRefused(db(answer), rows)).map((r) => r.id).join();
  if (await left({ data: [{ listing_url: "https://www.pcarmarket.com/auction/b-2" }] }) !== "a-1,c-3") throw new Error("refused lot kept");
  if (JSON.stringify(asked.slice(1)) !== JSON.stringify([["outcome", null], ["revision_detail->>reason", "episode_vin_contradicts_page"]])) throw new Error(JSON.stringify(asked));
  if (await left({ data: null, error: { message: "timeout" } }) !== "a-1,b-2,c-3") throw new Error("failed look-up");
  const all = Array.from({ length: 20 }, (_, i) => i);
  if (settleSlice(all, 6, 600_000, 18).slice(0, 6).join() !== settleSlice(all, 6, 600_000).join()) throw new Error("a wider slice starts elsewhere");
});
