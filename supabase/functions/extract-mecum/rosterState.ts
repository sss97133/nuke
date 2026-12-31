// What Mecum's own lot index says about lots Nuke already holds: which have a result, and which left the list before their day.
//
// Both questions name the rows they want and read them to the end. The API answers at most 1,000 rows however many are asked for, and until
// 2026-12-31 both looked through the first 1,000 of 7,035 completed lots: 197 lots past their day waited for a result and a pass found none.
// deno-lint-ignore-file no-explicit-any
import { softWrite } from "../_shared/writeResult.ts";

type Search = (params: string) => Promise<any>;
const PAGE = 1000, DAY = 86_400_000;
/** Above the roster's own re-reads (100): a result never waits behind them. */
export const RESULT_PRIORITY = 110;

/** Mecum keeps a lot's number when it changes the words of its address (251 Kissimmee lots by 2026-12-31), so the number is the lot. */
export const lotId = (url: unknown): string | null => /\/lots\/(?:[a-z]{2}\d{2}-)?(\d+)(?:\/|$)/i.exec(String(url ?? ""))?.[1] ?? null;
const dayOf = (now: Date, back = 0) => new Date(now.getTime() - back * DAY).toISOString().slice(0, 10);
const chunks = <T>(all: T[], size: number) => Array.from({ length: Math.ceil(all.length / size) }, (_, i) => all.slice(i * size, (i + 1) * size));

async function everyRow(ask: () => any): Promise<any[]> {
  const rows: any[] = [];
  for (let last: string | null = null; ;) {
    const question = ask().order("id").limit(PAGE);
    const { data, error }: any = await (last ? question.gt("id", last) : question);
    if (error) throw new Error(`import_queue not read: ${error.message}`);
    rows.push(...(data ?? []));
    if ((data?.length ?? 0) < PAGE) return rows;
    last = data[data.length - 1].id;
  }
}

/**
 * Lots whose run day has come and whose result Mecum states, put back in the queue to be read before anything else. A lot without a stated
 * result is left alone, so this can be asked every few minutes while a sale runs. With nothing waiting it asks Mecum nothing.
 */
export async function queueStatedResults(db: any, search: Search, tag: string, now: Date, days: number, errors?: string[]) {
  const waiting = (await everyRow(() => db.from("import_queue")
    .select("id, listing_url, day:raw_data->sale->>run_day, missed:raw_data->>result_missed_at")
    .eq("extractor_version", tag).eq("status", "complete").is("raw_data->result_read", null)
    .gte("raw_data->sale->>run_day", dayOf(now, days)).lte("raw_data->sale->>run_day", dayOf(now))))
    // Read for its result and none came out of it: once a day is enough.
    .filter((r) => !(Date.parse(r.missed ?? "") > now.getTime() - DAY));
  const out = { waiting: waiting.length, stated: 0, queued: 0, cut: [] as string[] };
  for (const day of [...new Set(waiting.map((r) => r.day as string))].sort().reverse()) {
    const found = await search(`hitsPerPage=${PAGE}&filters=${encodeURIComponent(`taxonomies.run_date.name:"${day}"`)}&attributesToRetrieve=${
      encodeURIComponent('["permalink","sold","bid_goes_on","highest_bid_or_price","hammer_price_meta"]')}&attributesToHighlight=[]&attributesToSnippet=[]`);
    if ((found.nbHits ?? 0) > PAGE) out.cut.push(day); // a day over the index's page: the lots past it wait for mecum_requeue_ended_pending
    const address = new Map<string, string>(); // lot number -> the address the lot has now
    for (const h of found.hits ?? []) {
      const lot = lotId(h.permalink), price = Number(h.highest_bid_or_price) || Number(h.hammer_price_meta);
      if (lot && ((h.sold === 1 && price > 0) || h.bid_goes_on === 1)) address.set(lot, `https://www.mecum.com${h.permalink}`);
    }
    const rows = waiting.filter((r) => r.day === day && address.has(lotId(r.listing_url) ?? ""));
    const present = (r: any) => address.get(lotId(r.listing_url)!)!;
    // A row under an address the lot had before is read only when no row with a car stands at its present one.
    const former = rows.filter((r) => r.listing_url !== present(r)), moved = new Set<string>();
    for (const part of chunks([...new Set(former.map(present))], 100)) {
      const { data, error } = await db.from("import_queue").select("listing_url").in("listing_url", part).not("vehicle_id", "is", null);
      if (error) throw new Error(`import_queue not read: ${error.message}`);
      for (const r of data ?? []) moved.add(r.listing_url);
    }
    const take = rows.filter((r) => r.listing_url === present(r) || !moved.has(present(r)));
    out.stated += take.length;
    for (const part of chunks(take.map((r) => r.id), 100)) {
      const done = await db.from("import_queue").update({ status: "pending", priority: RESULT_PRIORITY }).in("id", part).eq("status", "complete").select("id");
      softWrite("import_queue result due", done, errors);
      out.queued += done.data?.length ?? 0;
    }
  }
  return out;
}

/** Two addresses of one lot stand for two cars here: the house rewrote the lot, and its result belongs to the car at the present address. */
export async function lotMovedToAnotherCar(db: any, from: string, present: string): Promise<boolean> {
  if (from === present) return false;
  const { data, error } = await db.from("import_queue").select("listing_url, vehicle_id").in("listing_url", [from, present]).not("vehicle_id", "is", null);
  if (error) throw new Error(`import_queue not read: ${error.message}`);
  return new Set((data ?? []).map((r: any) => r.vehicle_id)).size > 1;
}

/**
 * The withdrawn mark on an event takes its sale out of every reader. It belongs on a car whose lot a list read whole no longer has, before its
 * run day; it comes off one that is on the list or has a result. The lot's number decides, not its address: until 2026-12-31 the address did,
 * 122 events of Kissimmee lots still for sale were marked, and six cars that had sold were missing from the sales. Where the house rewrote a
 * lot and the present address holds another car, the former car is off the list.
 * `whole`: sales whose every lot was read in this pass. `listed`: each lot number of the lists read, with its present address.
 */
export async function settleWithdrawn(db: any, tag: string, whole: string[], listed: Map<string, string>, now: Date, errors?: string[]) {
  const rows = await everyRow(() => db.from("import_queue").select("id, listing_url, vehicle_id").eq("extractor_version", tag)
    .not("vehicle_id", "is", null).gte("raw_data->sale->>run_day", dayOf(now, 120)));
  const carAt = new Map<string, string>(rows.map((r) => [r.listing_url, r.vehicle_id]));
  const cars = [...new Set(rows.map((r) => r.vehicle_id as string))], out = { cars: cars.length, marked: 0, cleared: 0 };
  for (const part of chunks(cars, 100)) {
    const { data, error } = await db.from("vehicle_events")
      .select("id, vehicle_id, source_url, event_status, ended_at, sale:metadata->>sale_key, marked:metadata->>withdrawn_at")
      .eq("source_platform", "mecum").in("vehicle_id", part).gte("ended_at", dayOf(now, 120));
    if (error) throw new Error(`vehicle_events not read: ${error.message}`);
    for (const e of data ?? []) {
      const lot = lotId(e.source_url);
      if (!lot) continue;
      const present = listed.get(lot), holder = present && carAt.get(present);
      const onList = !!present && (!holder || holder === e.vehicle_id), result = ["sold", "bid-goes-on"].includes(e.event_status);
      const left = !onList && !result && whole.includes(e.sale) && String(e.ended_at) >= dayOf(now);
      if (e.marked ? !(onList || result) : !left) continue; // already as it should be, or nothing here says otherwise
      const { data: live, error: gone } = await db.from("vehicle_events").select("metadata").eq("id", e.id).maybeSingle();
      if (gone || !live) continue;
      const at = now.toISOString(), m = live.metadata ?? {};
      const metadata = left ? { ...m, withdrawn_at: at }
        : { ...m, withdrawn_at: null, withdrawn_mark_cleared: { marked_at: m.withdrawn_at, cleared_at: at, because: onList ? "on the list" : "has a result" } };
      if (softWrite("vehicle_events withdrawn_at", await db.from("vehicle_events").update({ metadata }).eq("id", e.id), errors)) continue;
      if (left) out.marked++; else out.cleared++;
    }
  }
  return out;
}
