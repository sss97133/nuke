import { cabThreadReceipt } from "./cabThread.ts";

Deno.test("count each stored native interaction once and require a matching active bid receipt", async () => {
  const rows = [
    ...Array.from({ length: 500 }, (_, i) => ({ id: i, source_comment_id: "one", bid_amount: null })),
    { id: 501, source_comment_id: "two", bid_amount: 130 },
    { id: 502, source_comment_id: "three", bid_amount: 140 },
    { id: 503, source_comment_id: "four", bid_amount: 150 },
  ];
  const bids = [
    { auction_comment_id: 501, source_comment_id: "two", bid_amount: "130" },
    { auction_comment_id: 502, source_comment_id: "three", bid_amount: 999 },
    { auction_comment_id: 503, source_comment_id: "unknown", bid_amount: 150 },
  ];
  let activeOnly = false;
  const db = { from(table: string) {
    const q: any = {
      select: () => q, order: () => q,
      eq(field: string, value: string) {
        if (field !== value) throw new Error("Missing binding");
        return q;
      },
      is(field: string, value: unknown) { activeOnly = field === "superseded_by" && value === null; return q; },
      range(a: number, b: number) { return { data: (table === "auction_comments" ? rows : bids).slice(a, b + 1) }; },
    };
    return q;
  } };
  const out = await cabThreadReceipt(db, "auction_event_id", "vehicle_id", [
    { id: "one", bidAmount: null }, { id: "two", bidAmount: 130 }, { id: "three", bidAmount: 140 },
    { id: "four", bidAmount: 150 }, { id: "unwritten", bidAmount: null },
  ]);
  if (!activeOnly || out.comments_landed !== 1 || out.bids_landed !== 1) throw new Error(JSON.stringify(out));
});
