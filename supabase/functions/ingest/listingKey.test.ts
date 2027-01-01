import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { vehicleByListingKey } from "./liveMatch.ts";

// What the live function answers: whichever car holds the address without its query.
const asked: string[] = [];
const db = { rpc: (_name: string, args: { p_url: string }) => { asked.push(args.p_url); return Promise.resolve({ data: "another-car", error: null }); } };

Deno.test("a lot named by the query never takes the car of another lot in the same catalog", async () => {
  for (const url of ["https://www.classic-carauction.com/auction-cars?auctionid=15572", "https://vicariauction.com/auction-house?ahid=123"]) {
    assertEquals(await vehicleByListingKey(db, url), null);
  }
  assertEquals(asked, []);
});

Deno.test("a listing with its own address is still found by its key", async () => {
  assertEquals(await vehicleByListingKey(db, "https://bringatrailer.com/listing/1951-crosley?utm_source=x"), "another-car");
  assertEquals(asked.length, 1);
});
