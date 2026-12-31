import { summarizeAuction } from "../_shared/batAuctionRecord.ts";
import { soldClosingBid } from "./closingBid.ts";

const same = (got: unknown, want: unknown) => {
  if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
};
const bid = (amount: number, at: number) => ({ type: "bat-bid", bidAmount: amount, authorName: "a", timestamp: at });
const line = (type: string, content: string, at: number) => ({ type, content, authorName: "b", timestamp: at });

Deno.test("sold after the reserve was not met: the last bid is what the auction closed at", () => {
  const auction = summarizeAuction([bid(8400, 1), line("bat-bid-reserve", "Reserve not met on 12/26/26 at USD $8,400", 2),
    line("bat-rnm-accepted", "Sold on 12/27/2026 for $10,500 to b", 3)]);
  same(auction.saleAmount, 10500);
  same(soldClosingBid(auction, 10500), 8400);
});

Deno.test("sold at the close: the last bid is the price, also when the stored bids stop early", () => {
  const sold = line("bat-bid-reserve", "Sold on 1/21/25 for $65,500 to b", 3);
  same(soldClosingBid(summarizeAuction([bid(65500, 2), sold]), 65500), 65500);
  same(soldClosingBid(summarizeAuction([bid(58000, 1), sold]), 65500), 65500);
});

Deno.test("no bid records on the page, or no closing amount: unknown, nothing is assumed", () => {
  same(soldClosingBid(summarizeAuction(null), 65500), null);
  same(soldClosingBid(summarizeAuction([line("bat-rnm-accepted", "Sold on 12/27/2026 for $10,500 to b", 3)]), 10500), null);
});
