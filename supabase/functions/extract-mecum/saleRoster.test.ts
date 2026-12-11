import { readSale, rosterLot, salesInWindow } from "./saleRoster.ts";

const SALE = "Kissimmee 2025|1736208000|1737244800";
const hit = (id: number, extra: Record<string, unknown> = {}, type = "Auto") => ({
  permalink: `/lots/${id}/lot-${id}/`,
  sold: 0, bid_goes_on: 0,
  taxonomies: {
    auction_tax: [{ name: SALE, slug: "kissimmee-2025" }],
    run_date: [{ name: "2025-01-13" }],
    lot_type: [{ name: type }],
  },
  ...extra,
});

Deno.test("a lot carries its sale, run day, type and the stated result; an ended sale with neither stated is not_sold", () => {
  const sold = rosterLot(hit(1, { sold: 1 }), "2026-10-15T00:00:00Z")!;
  if (sold.roster_result !== "sold" || sold.sale_event_key !== "kissimmee-2025" || sold.sale_at !== "2025-01-13T00:00:00Z" || sold.lot_kind !== "Auto") {
    throw new Error(JSON.stringify(sold));
  }
  if (rosterLot(hit(2, { bid_goes_on: 1 }), "2026-10-15T00:00:00Z")!.roster_result !== "bid_goes_on") throw new Error("bgo");
  if (rosterLot(hit(3), "2026-10-15T00:00:00Z")!.roster_result !== "not_sold") throw new Error("ended, nothing stated");
  if (rosterLot(hit(4), "2025-01-01T00:00:00Z")!.roster_result !== null) throw new Error("before the sale: no result");
  if (rosterLot({ ...hit(5), permalink: "/auctions/x/" }, "2026-10-15T00:00:00Z") !== null) throw new Error("not a lot URL");
  if (!rosterLot({ ...hit(6), permalink: "/lots/FL23-538806/sign/" }, "2026-10-15T00:00:00Z")) throw new Error("older lot ids are lots");
});

Deno.test("sales in the window are those whose last day falls in it", () => {
  const facet = { [SALE]: 5, "Indy 2026|1778112000|1778803200": 3, "Empty 2026|1778112000|1778803200": 0 };
  const got = salesInWindow(facet, 1737000000, 1737300000).map((s) => s.value);
  if (got.length !== 1 || got[0] !== SALE) throw new Error(JSON.stringify(got));
});

Deno.test("a sale read short of its stated lots is refused, a whole one is returned with its event", async () => {
  const lots = [hit(1, { sold: 1 }), hit(2), hit(3, {}, "Road Art")];
  const search = async (params: string) => {
    const p = new URLSearchParams(params);
    if (p.get("hitsPerPage") === "0") return { nbHits: lots.length };
    return { nbHits: lots.length, hits: lots };
  };
  const whole = await readSale(search, SALE, 3, "2026-10-15T00:00:00Z");
  if (whole.refused || whole.event?.sale_event_key !== "kissimmee-2025" || whole.event.ends_on !== "2025-01-19" || whole.lots.length !== 3) {
    throw new Error(JSON.stringify(whole));
  }
  const short = await readSale(search, SALE, 4, "2026-10-15T00:00:00Z");
  if (!short.refused?.includes("read 3 of 4")) throw new Error(JSON.stringify(short.refused));
});
