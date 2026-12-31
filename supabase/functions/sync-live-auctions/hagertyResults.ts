/**
 * What became of each Hagerty lot after its close. The board says only that a lot is gone; the lot's own page states the result.
 * It is asked about an hour after the close, and once more seven days later when it was not sold by then, because Hagerty also
 * sells after an auction. Two requests a lot at most, by extract-hagerty-listing through the shared door (_shared/hagertyDoor.ts).
 * The count is kept on the lot's monitored_auctions row, in stream_state.after_close, and is written before the request.
 */
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const HOUR = 3_600_000, DAY = 24 * HOUR;

export interface AfterClose { reads: number; at: string; status: string | null }
export interface ClosedLot {
  id: string; external_auction_url: string; auction_end_time: string; stream_state: Record<string, unknown> | null;
}

/** The closed lots whose page is due, oldest close first. */
export function resultsDue(lots: ClosedLot[], now: number): ClosedLot[] {
  return lots.filter((l) => {
    const past = now - Date.parse(l.auction_end_time);
    const seen = l.stream_state?.after_close as AfterClose | undefined;
    if (!seen?.reads) return past >= HOUR;
    return seen.reads === 1 && seen.status !== "sold" && past >= 7 * DAY && now - Date.parse(seen.at) >= DAY;
  }).sort((a, b) => Date.parse(a.auction_end_time) - Date.parse(b.auction_end_time));
}

/** Read up to `limit` due lots. `ask` calls the importer. A stop costs a lot nothing and ends the run. */
export async function readHagertyResults(
  db: any, // deno-lint-ignore-line no-explicit-any
  sourceId: string,
  ask: (url: string) => Promise<{ status: string | null; error: string | null }>,
  { limit = 2, deadline = Infinity, now = Date.now() } = {},
): Promise<{ due: number; read: number; sold: number; stopped: boolean; errors: string[] }> {
  const out = { due: 0, read: 0, sold: 0, stopped: false, errors: [] as string[] };
  const { data, error } = await db.from("monitored_auctions").select("id, external_auction_url, auction_end_time, stream_state")
    .eq("source_id", sourceId).eq("is_live", false)
    .gte("auction_end_time", new Date(now - 10 * DAY).toISOString()).lte("auction_end_time", new Date(now - HOUR).toISOString())
    .order("auction_end_time", { ascending: true }).limit(1000);
  if (error) return { ...out, errors: [`closed lots: ${error.message}`] };
  const due = resultsDue(data ?? [], now);
  out.due = due.length;
  for (const lot of due.slice(0, limit)) {
    if (Date.now() > deadline) break;
    const before = lot.stream_state ?? {};
    const reads = ((before.after_close as AfterClose | undefined)?.reads ?? 0) + 1;
    const store = (stream_state: Record<string, unknown>) =>
      db.from("monitored_auctions").update({ stream_state }).eq("id", lot.id).select("id");
    const mark = (status: string | null) => store({ ...before, after_close: { reads, at: new Date(now).toISOString(), status } });
    const claimed = await mark(null);
    if (claimed.error || claimed.data?.length !== 1) { // an uncounted request could be repeated without end
      out.errors.push(`${lot.id}: not asked, the read could not be counted (${claimed.error?.message ?? "no row"})`);
      continue;
    }
    const got = await ask(lot.external_auction_url);
    if (got.error?.includes("allowance_deferred")) {
      const undone = await store(before);
      if (undone.error) out.errors.push(`${lot.id}: read not given back: ${undone.error.message}`);
      out.stopped = true;
      break;
    }
    out.read++;
    if (got.error) out.errors.push(`${lot.id}: ${got.error}`);
    if (got.status === "sold") out.sold++;
    const kept = await mark(got.status);
    if (kept.error) out.errors.push(`${lot.id}: result not kept: ${kept.error.message}`);
  }
  return out;
}

/** One lot's page, read and stored by the importer. A failed save answers no status, so the result is not taken as kept. */
export async function readHagertyLot(url: string, get: typeof fetch = fetch): Promise<{ status: string | null; error: string | null }> {
  try {
    const res = await get(`${Deno.env.get("SUPABASE_URL")}/functions/v1/extract-hagerty-listing`, {
      method: "POST",
      headers: { Authorization: `Bearer ${projectSecretKey()}`, "Content-Type": "application/json" },
      body: JSON.stringify({ url, save_to_db: true, result_only: true }),
      signal: AbortSignal.timeout(20_000),
    });
    const body = await res.json().catch(() => null);
    if (res.ok && body?.success) return { status: body.extracted?.status ?? null, error: null };
    return { status: null, error: String(body?.error ?? body?._db?.errors?.join("; ") ?? `HTTP ${res.status}`).slice(0, 300) };
  } catch (e) {
    return { status: null, error: e instanceof Error ? e.message : String(e) };
  }
}
