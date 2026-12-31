import { pinnedCabClose } from "./pinnedClose.ts";

const url = "https://carsandbids.com/auctions/37D7O1q0/1977-chevrolet-corvette";
const vin = "TESTVIN1977000001";
const observedAt = "2026-12-13T18:59:32.696Z";
const close = { vehicleId: "owner", url, lot:"37D7O1q0", vin, observedAt,
  closedAt: "2026-10-20T17:59:00Z", outcome:"sold", amount:12500, bids:44 };
const event = { vehicle_id:"owner", source_url:url, source_listing_id:close.lot };
const fixture = () => ({
  vehicles:[{ id:"owner", vin, discovery_url:url.toLowerCase(), is_public:true, listing_kind:"vehicle", status:"active", high_bid:5000 }],
  vehicle_events:[{ ...event, event_status:"active", source_platform:"cars_and_bids" }],
  auction_events:[{ ...event, outcome:"live", total_bids:13, auction_end_date:"2026-10-20T17:57:00Z" }],
  vehicle_observations:[{ id:"receipt", structured_data:{listing_location_observed_at:"2026-12-13T19:46:53.954Z"} }],
});
function reader(data:ReturnType<typeof fixture>) {
  return { from(table:keyof typeof data) {
    const q:any = { select:()=>q, eq:()=>q, is:()=>q, limit:()=>({data:data[table]}) };
    return q;
  } };
}

Deno.test("only one exact open event on the VIN parent can receive an archived close", async () => {
  const data = fixture();
  const result = await pinnedCabClose(reader(data), close);
  if (result.existingReceipt !== "receipt" || result.locationClock !== data.vehicle_observations[0].structured_data.listing_location_observed_at) throw Error("lost receipt");
  data.vehicle_observations = [];
  if ((await pinnedCabClose(reader(data),close)).extractedClock !== observedAt) throw Error("replay clock drift");
  for (const changed of [
    {vehicles: [{...data.vehicles[0], sale_price:18000}]},
    {vehicles: [{...data.vehicles[0], vin:"MISMATCH"}]},
    {vehicles: [...data.vehicles, ...data.vehicles]},
    {vehicles: [{...data.vehicles[0], is_public:false}]},
    {auction_events: [{...data.auction_events[0], vehicle_id:"competing"}]},
    {auction_events: [{...data.auction_events[0], source_listing_id:"37d7o1q0"}]},
    {auction_events: [{...data.auction_events[0], outcome:"sold"}]},
    {vehicle_events: [...data.vehicle_events, ...data.vehicle_events]},
    {vehicle_events: [{...data.vehicle_events[0], duplicate_of_event_id:"other"}]},
    {vehicle_observations: [{...fixture().vehicle_observations[0], is_superseded:true}]},
  ]) {
    const refused = await pinnedCabClose(reader({...data,...changed}),close).then(()=>false,()=>true);
    if (!refused) throw Error("expected refusal: "+JSON.stringify(changed));
  }
});

Deno.test("an elapsed listing needs the exact lot and clock, with both events still open", async () => {
  const data = fixture();
  const expired = { ...data.vehicles[0], listing_url: url, auction_status: "ended", sale_status: "ended", auction_end_date: close.closedAt };
  const check = (v: typeof expired, outcome = "sold") =>
    pinnedCabClose(reader({ ...data, vehicles: [v] }), { ...close, outcome });
  await check(expired);
  await check({ ...expired, sale_status: "not_sold" }, "reserve_not_met");
  for (const change of [
    { sale_status: "not_sold" }, { sale_status: "sold" }, { winning_bid: 12500 }, { sold_price: 12500 },
    { auction_outcome: "sold" }, { listing_url: url.toLowerCase() }, { auction_end_date: observedAt },
  ]) {
    if (await check({ ...expired, ...change }).then(() => true, () => false)) throw Error("unsafe elapsed close");
  }
});
