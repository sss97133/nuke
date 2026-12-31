import { citeCabChassis } from "./targets.ts";
import { sha256Hex } from "../_shared/batAuctionRecord.ts";

const eq = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); };
const queue = crypto.randomUUID();
const url = "https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe";
const page = (label: string) => "<dt>VIN</dt><dd>" + label + "</dd>";
const listing = {
  created: true, success: true, listing_url: url, result: { outcome: "reserve_not_met" }, extracted: { year: 1972 },
  observation_id: crypto.randomUUID(), snapshot_id: crypto.randomUUID(), vehicle_id: crypto.randomUUID(),
};
const future = () => Date.now() + 7500;

Deno.test("requests only the bound chassis admission with the actual retained digest, never a caller-provided identity", async () => {
  for (const [value, outcome] of [["03946", "sold"], ["AB45267819", "reserve_not_met"]]) {
    const calls: unknown[] = [];
    const db = { rpc(name: string, args: unknown) {
      calls.push([name, args]);
      return { abortSignal(signal: AbortSignal) { eq(signal.aborted, false); return { data: true }; } };
    } };
    const out = { ...listing, result: { outcome } };
    const html = page(value);
    eq(await citeCabChassis(db, queue, url, html, out, future()), "landed");
    eq(calls, [["land_cab_retained_chassis", {
      p_queue: queue, p_vehicle: out.vehicle_id, p_observation: out.observation_id,
      p_snapshot: out.snapshot_id, p_sha: await sha256Hex(html),
    }]]);
    eq(out.extracted, { year: 1972 });
  }
});

Deno.test("skips existing, repeat, malformed, disputed and modern receipts before any RPC", async () => {
  let calls = 0;
  const db = { rpc() { calls++; throw Error("not expected"); } };
  for (const extra of [
    { created: false }, { success: false }, { listing_url: url.toLowerCase() }, { repeat_event_id: crypto.randomUUID() },
    { observation_id: "" }, { snapshot_id: null }, { vehicle_id: "missing" }, { result: { outcome: "ended" } },
    { extracted: { year: "1972" } }, { extracted: { year: 1981 } }, { extracted: { year: 1885 } },
    { extracted: { year: 1972, vin: "EXISTING" } }, { extracted: null },
  ]) eq(await citeCabChassis(db, queue, url, page("01234"), { ...listing, ...extra }, future()), null);
  for (const label of ["", "1234", "00000", "XXXXX1", "UNKNOWN", "12345678901", "12 34 56", "a1234", "AB123 or AB124"]) {
    eq(await citeCabChassis(db, queue, url, page(label), listing, future()), null);
  }
  eq(await citeCabChassis(db, queue, url, "Owner says VIN: 12345", listing, future()), null);
  eq(await citeCabChassis(db, queue, url, page("12345"), listing, Date.now()), "unconfirmed");
  eq(calls, 0);
});

Deno.test("a refusal or unavailable receipt never becomes a second paid request or a claimed write", async () => {
  for (const [response, expected] of [
    [{ data: false }, "held"], [{ data: "true" }, "unconfirmed"], [{ data: true, error: "failed" }, "unconfirmed"],
    [null, "unconfirmed"],
  ] as const) {
    let count = 0;
    const db = { rpc() { count++; return { abortSignal() {
      if (!response) throw Error("lost receipt");
      return response;
    } }; } };
    eq(await citeCabChassis(db, queue, url, page("AB123"), listing, future()), expected);
    eq(count, 1);
  }
});
