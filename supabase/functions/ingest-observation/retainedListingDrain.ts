import { runRetainedDrain } from "../_shared/retainedDrain.ts";
import { RETAINED_PROPERTY_MODES } from "./retainedInterior.ts";

export const RETAINED_LISTING_DRAIN_MODE = "retained_listing_property_drain_v1";
export const RETAINED_LISTING_DRAIN_LIMIT = 120;
const ADMISSION_CONCURRENCY = 2;
/** A full scheduled batch may take one more 120-item claim in the same invocation. The bound is edge CPU
 * (2,000 ms per isolate), spent on the SDK client and per request. Two rounds with one shared client and
 * batched completion cost less than one round did with a client, hash read and completion call per item
 * in a local run (2026-12-23); the edge runtime itself is not yet measured.
 * Raise it only on measured isolate CPU (function_logs, event shutdown, cpu_time_used). */
export const RETAINED_LISTING_DRAIN_ROUNDS = 2;
/** Completions per finish_retained_listing_properties call (about 25 ms of Postgres time each). */
export const RETAINED_LISTING_FINISH_BATCH = 20;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const PROPERTY_KEYS: Record<string, string> = {
  "514cacd3-82b4-4330-b3df-e292612ee718": "interior_color",
  "efcb8c61-1ff5-4790-890e-2e09118e87e3": "exterior_color",
  "c0f743ae-dc94-4dfd-98ef-514b76f74a9b": "engine_configuration",
  "66b2f1f6-b714-4ac0-85b6-60ba89529c1a": "engine_displacement_l",
  "235aed17-9bd3-4886-90be-9b1a8e2d1844": "transmission_type",
  "32b51f19-e5cf-4f67-81d9-96c2d30885a1": "drivetrain_layout",
  "abdd7a7a-02c1-4b09-afc6-1a288207dd2d": "mileage_miles",
  "ece619f7-c49a-44f7-999f-a41acf5d4dc3": "year",
  "8d274b73-a8a6-43bf-9036-5864d0152725": "make",
  "a79b528f-7d9d-46ca-96f9-96d899e81d10": "model",
  "9fc93dd3-3639-439a-8eed-3e9a0f846334": "vin",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" },
});

/** Successful, qualified DB inputs live only for one bounded service drain.
 * Admission and completion still prove current custody in Postgres. */
export class RetainedBatchLookups {
  /** The admissions' SDK client, built by the first of them. */
  client: unknown = null;
  private rows = new Map<string, any>();
  private inFlight = new Map<string, Promise<any>>();
  private bytes = 0;
  private counts = { reads_started: 0, cache_hits: 0, in_flight_shares: 0 };
  get(key: string): any { return this.rows.get(key); }
  /** Share only reads within this drain. Qualification still decides what may
   * be retained; failed/missing/unqualified results never become cache entries.
   * The original SDK request keeps its cancellation and five-second deadline. */
  async read(key: string, load: () => PromiseLike<any>): Promise<any> {
    const cached = this.get(key);
    if (cached !== undefined) { this.counts.cache_hits++;return cached; }
    const pending = this.inFlight.get(key);
    if (pending) { this.counts.in_flight_shares++;return pending; }
    this.counts.reads_started++;
    const task = Promise.resolve().then(load);
    this.inFlight.set(key, task);
    // A successful read stays shared until its caller has qualified it and
    // called remember() or release(): the caller awaits sibling reads first,
    // so dropping it on settle let a concurrent item start a second read of
    // the same key. Failed or empty results are released at once.
    let result: any;
    try { result = await task; }
    catch (error) { this.inFlight.delete(key); throw error; }
    if (result?.error || !result?.data) this.inFlight.delete(key);
    return result;
  }
  stats() { return { ...this.counts }; }
  /** End sharing for reads the caller did not remember (refused or failed). */
  release(keys: Iterable<string>): void { for (const key of keys) this.inFlight.delete(key); }
  remember(key: string, result: any): void {
    this.inFlight.delete(key);
    if (result?.error || !result?.data || this.rows.has(key) || this.rows.size >= 256) return;
    const size = new TextEncoder().encode(JSON.stringify(result.data)).length;
    if (this.bytes + size > 4 * 1024 * 1024) return;
    this.rows.set(key, result); this.bytes += size;
  }
}

type AdmitListing = (request: Request, lookups?: RetainedBatchLookups) => Promise<Response>;

/** Service-authorized scheduled work enters the existing selector handler in
 * process. No caller-supplied testimony and no nested Edge request per item. */
export async function drainRetainedListingProperties(
  req: Request, input: Record<string, unknown>, db: any,
  admit: AdmitListing,
): Promise<Response> {
  const limit = input.batch_size;
  if (input.mode !== RETAINED_LISTING_DRAIN_MODE ||
    Object.keys(input).some(k => !["mode", "batch_size"].includes(k)) ||
    !Number.isInteger(limit) || Number(limit) < 1 || Number(limit) > RETAINED_LISTING_DRAIN_LIMIT) {
    return json({ success: false, error: "invalid_bounded_listing_drain", writes: 0, model_calls: 0 }, 400);
  }
  return runRetainedDrain(() => drainListingBatch(req, Number(limit), db, admit), () => json({
    success: true, mode: RETAINED_LISTING_DRAIN_MODE, status: "skipped", reason: "retained_drain_busy",
    claimed: 0, stored: 0, writes: 0, duplicates: 0, recovered_after_timeout: 0, recovered_after_delay: 0, retries: 0, refused: 0, deferred: 0,
    completion_failures: 0, model_calls: 0, provider_calls: 0, duration_ms: 0,
  }));
}

async function drainListingBatch(req: Request, limit: number, db: any, admit: AdmitListing): Promise<Response> {
  const started = Date.now(), worker = `retained-listing:${crypto.randomUUID()}`;
  const call = (name: string, args: Record<string, unknown>) => db.rpc(name, args)
    .abortSignal(AbortSignal.timeout(Math.max(1, Math.min(5000, 55000 - (Date.now() - started)))));
  const keys = new Set<string>();
  const claim = async (): Promise<{ rows: any[] } | { error: string }> => {
    const claimed = await call("claim_retained_listing_properties", { p_worker: worker, p_limit: limit });
    if (claimed.error || !Array.isArray(claimed.data)) return { error: "listing_work_unavailable" };
    const rows = claimed.data;
    if (rows.length > limit || rows.some((row: any) => {
      const property = PROPERTY_KEYS[row?.property_id];
      const expected = property ? `retained_listing_${property}_v1` : null;
      const key = `${row?.source_observation_id}:${row?.property_id}`;
      if (!UUID.test(row?.source_observation_id ?? "") || expected === null || row.mode !== expected ||
        !RETAINED_PROPERTY_MODES.includes(row.mode) || keys.has(key)) return true;
      keys.add(key);return false;
    })) return { error: "invalid_claimed_listing_work" };
    return { rows };
  };
  const first = await claim();
  if ("error" in first) return json({ success: false, error: first.error, writes: 0, model_calls: 0 }, 503);
  const lookups = new RetainedBatchLookups();
  // One deadline for every admission of this drain, so they can share one SDK client.
  const admissionSignal = AbortSignal.any([req.signal, AbortSignal.timeout(Math.max(1, 40000 - (Date.now() - started)))]);
  const summary = { claimed: 0, rounds: 0, stored: 0, writes: 0, duplicates: 0, recovered_after_timeout: 0, recovered_after_delay: 0, refused: 0,
    retries: 0, deferred: 0, completion_failures: 0, model_calls: 0, provider_calls: 0,
    // Counts describe failed operations, not unique items or a historical root
    // cause. A failed done CAS and its failed retry can both be represented.
    failure_stages: { admission_http: 0, admission_receipt: 0, admission_exception: 0,
      completion_rpc: 0, completion_custody: 0, completion_exception: 0,
      completion_budget: 0, completion_retry: 0 },
    admission_http_statuses: {} as Record<string, number> };
  const process = async (row: any) => {
    let status = "deferred", result: string | null = null, duplicate = false, recovered = false, delayed = false;
    if (!req.signal.aborted && Date.now() - started < 35000) {
      status = "retry";
      try {
        const response = await admit(new Request(req.url, { method: "POST", headers: req.headers,
          signal: admissionSignal,
          body: JSON.stringify({ mode: row.mode, source_observation_id: row.source_observation_id }) }), lookups);
        const body = await response.json();
        if (response.status === 200 && body.success === true && UUID.test(body.observation_id ?? "") &&
          typeof body.duplicate === "boolean") {
          status = "done";result = body.observation_id;duplicate = body.duplicate;
          recovered = duplicate && body.recovered_after_timeout === true;
          delayed = recovered && body.recovered_after_delay === true;
        } else if (response.status === 400 && body.error === "Retained source ineligible") status = "refused";
        else if (!response.ok) {
          summary.failure_stages.admission_http++;
          const code = String(response.status);
          summary.admission_http_statuses[code] = (summary.admission_http_statuses[code] ?? 0) + 1;
        } else summary.failure_stages.admission_receipt++;
      } catch { status = "retry";summary.failure_stages.admission_exception++; }
    }
    completions.push({ source: row.source_observation_id, property: row.property_id, status, result,
      duplicate, recovered, delayed });
    if (completions.length >= RETAINED_LISTING_FINISH_BATCH) await flush();
  };
  type Completion = { source: string; property: string; status: string; result: string | null;
    duplicate: boolean; recovered: boolean; delayed: boolean };
  let completions: Completion[] = [];
  // One answer per item, in order: true (persisted), false (custody or lease refused), null (that item errored).
  const finish = (items: Completion[], status?: string) => call("finish_retained_listing_properties", { p_worker: worker,
    p_items: items.map(item => ({ source: item.source, property: item.property, status: status ?? item.status,
      result: status ? null : item.result })) });
  const flush = async () => {
    const items = completions;
    completions = [];
    if (items.length === 0) return;
    if (Date.now() - started >= 55000) {
      summary.completion_failures += items.length;summary.failure_stages.completion_budget += items.length;return;
    }
    let unproved: Completion[];
    try {
      const finished = await finish(items);
      const answered = !finished.error && Array.isArray(finished.data) && finished.data.length === items.length;
      unproved = items.filter((item, i) => {
        if (answered && finished.data[i] === true) { count(item);return false; }
        summary.completion_failures++;
        if (answered && finished.data[i] === false) summary.failure_stages.completion_custody++;
        else summary.failure_stages.completion_rpc++;
        return item.status === "done";
      });
    } catch {
      summary.completion_failures += items.length;summary.failure_stages.completion_exception += items.length;return;
    }
    // A successful HTTP acknowledgement is not persisted custody proof.
    // If its lease remains ours, retry instead of falsely marking done.
    if (unproved.length === 0 || Date.now() - started >= 50000) return;
    try {
      const retried = await finish(unproved, "retry");
      unproved.forEach((_, i) => {
        if (!retried.error && retried.data?.[i] === true) summary.retries++;
        else summary.failure_stages.completion_retry++;
      });
    } catch { summary.failure_stages.completion_exception += unproved.length; }
  };
  const count = (item: Completion) => {
    if (item.status === "done") {
      summary.stored++;
      // A matched receipt proves custody but cannot identify which request committed it.
      if (item.recovered) {
        summary.recovered_after_timeout++;
        if (item.delayed) summary.recovered_after_delay++;
      }
      else if (item.duplicate) summary.duplicates++;
      else summary.writes++;
    }
    else if (item.status === "refused") summary.refused++;
    else if (item.status === "deferred") summary.deferred++;
    else summary.retries++;
  };
  let rows = first.rows, stopped: string | null = null;
  while (true) {
    const roundStarted = Date.now();
    summary.rounds++;summary.claimed += rows.length;
    // Overlap at most two source admissions within the existing per-drain
    // attempt and time budgets. Every result still requires its own custody CAS.
    let next = 0;
    await Promise.all(Array.from({ length: Math.min(ADMISSION_CONCURRENCY, rows.length) }, async () => {
      while (next < rows.length) await process(rows[next++]);
    }));
    await flush();
    // Another claim only for the full scheduled batch, after a clean full round, when a round
    // as long as this one still ends before admissions stop. The claim re-runs its own load guard.
    if (limit !== RETAINED_LISTING_DRAIN_LIMIT || rows.length < limit || summary.rounds >= RETAINED_LISTING_DRAIN_ROUNDS ||
      summary.completion_failures + summary.retries + summary.deferred > 0 || req.signal.aborted ||
      Date.now() - started + (Date.now() - roundStarted) >= 35000) break;
    const more = await claim().catch(() => ({ error: "listing_work_unavailable" }));
    if ("error" in more) { stopped = more.error;break; }
    if (more.rows.length === 0) break;
    rows = more.rows;
  }
  return json({ success: summary.completion_failures === 0 && stopped === null, mode: RETAINED_LISTING_DRAIN_MODE,
    ...summary, ...(stopped ? { error: stopped } : {}), input_lookups: lookups.stats(), duration_ms: Date.now() - started });
}
