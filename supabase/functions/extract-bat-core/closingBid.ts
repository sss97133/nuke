import type { BatAuctionRecord } from "../_shared/batAuctionRecord.ts";

/**
 * The last bid of a sold lot. BaT sells to the last bid, so it is the price, unless the reserve was not met and the seller
 * agreed a sale afterwards: then it is the amount the auction closed at. Null when that is not on record; the caller then
 * leaves the car's own value alone. A "bid to" line in the page's text is not used: the page also prints the car's earlier
 * auctions, and one of those had been stored as the last bid of the lot that sold.
 */
export function soldClosingBid(
  auction: Pick<BatAuctionRecord, "parsed" | "soldAfterReserveNotMet" | "reserveNotMetAmount" | "highBid">,
  price: number,
): number | null {
  if (!auction.parsed) return null;
  if (!auction.soldAfterReserveNotMet) return price;
  const closed = auction.reserveNotMetAmount ?? auction.highBid;
  return closed !== null && closed > 0 && closed <= price ? closed : null;
}
