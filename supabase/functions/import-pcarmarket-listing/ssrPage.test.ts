import { parseSsrPage, plausibleAuctionInstant } from "./ssrPage.ts";
import { settleSlice } from "./targets.ts";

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
