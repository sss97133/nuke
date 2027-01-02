// Craigslist ads that only their search card reached. The search-card job lands every card the stored search pages show
// (cards.ts), but only the feed poll opens an ad, and it reads what it can in what is left of its 110 s after the search
// pages and removal checks. Measured 2027-01-01 22:00Z: 13,413 live Craigslist asks had never been opened (no
// observation), 13,399 of them never even tried, half of them older than six days; of the cars the cards created in the
// 24 h before, 1,313 of 1,724 had no description, no mileage and one photo. The feed poll runs about 100 s of every
// 300 s, so the site sits unasked for the rest.
//
// This reader is a feed of its own (fetch_strategy 'craigslist_waiting_cards'), polled by its own cron job in that gap:
// its URLs are those unopened live cards, newest sighting first (an ad seen most recently is the one most likely still
// up: oldest-first, the first live run found 18 of 20 taken down), so no ad is left out for its score. The ledger, the plan, ingest and the one-request-per-2-s spacing are the feed poll's own.

export const WAITING_CARDS_STRATEGY = "craigslist_waiting_cards";
/** More than one run reads: URLs the ledger still holds back (a failed read waiting out its backoff) do not starve the rest. */
export const WAITING_CARDS_WINDOW = 400;

const SHARE = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/[A-Za-z0-9]{10,40}$/;

export type WaitingCardsReceipt = {
  /** Unopened live cards handed to the plan this run, newest sighting first. */
  waiting: number;
  /** Rows the database answered with that are not share URLs (dropped, never guessed). */
  malformed: number;
  /** When the first card in the window stops being live; null when none is waiting. */
  first_live_until: string | null;
  error: string | null;
};

/** The feed is read only by its own job, never in a general or Craigslist-wide poll. */
export function isWaitingCardsFeed(feed: { source_slug?: string; search_criteria?: { fetch_strategy?: unknown } | null }): boolean {
  return feed?.search_criteria?.fetch_strategy === WAITING_CARDS_STRATEGY;
}

/** Keep the database's order; drop what is not a share URL, and repeats. */
export function waitingUrls(rows: readonly { url?: unknown }[] | null | undefined): { urls: string[]; malformed: number } {
  const urls: string[] = [], seen = new Set<string>();
  let malformed = 0;
  for (const row of rows ?? []) {
    const url = typeof row?.url === "string" ? row.url : "";
    if (!SHARE.test(url)) { malformed++; continue; }
    if (seen.has(url)) continue;
    seen.add(url);
    urls.push(url);
  }
  return { urls, malformed };
}

/** One RPC. Never throws: a failure comes back as an error and no URL. */
export async function readWaitingCards(
  // deno-lint-ignore no-explicit-any
  supabase: any,
  timeoutMs: number,
  limit = WAITING_CARDS_WINDOW,
): Promise<{ urls: string[]; receipt: WaitingCardsReceipt }> {
  const empty = (error: string) => ({ urls: [], receipt: { waiting: 0, malformed: 0, first_live_until: null, error } });
  if (timeoutMs < 500) return empty("no time left for the waiting-card read");
  try {
    let call = supabase.rpc("craigslist_waiting_card_urls", { p_limit: limit });
    if (typeof call?.abortSignal === "function") call = call.abortSignal(AbortSignal.timeout(timeoutMs));
    const { data, error } = await call;
    if (error) return empty(String(error.message ?? error).slice(0, 200));
    if (!Array.isArray(data)) return empty("waiting-card read returned no rows array");
    const { urls, malformed } = waitingUrls(data);
    const first = data.find((r: { url?: unknown }) => typeof r?.url === "string" && SHARE.test(r.url as string));
    return { urls, receipt: { waiting: urls.length, malformed, first_live_until: first?.live_until ?? null, error: null } };
  } catch (e) {
    return empty(e instanceof Error ? e.message.slice(0, 200) : String(e).slice(0, 200));
  }
}

// One site, one request at a time. poll-craigslist starts at every fifth minute (cron */5) and the waiting-card job at minute 3
// of every 5, but both calls can start late (measured 2027-01-02: 26 s to 102 s after their minute), and on 00:25:33Z the
// waiting-card run ended one second before poll-craigslist began. So the reader stops 20 s before the next poll's minute, and does
// not start while another Craigslist run is reading.
export const CRAIGSLIST_POLL_EVERY_MS = 5 * 60_000;
/**
 * No waiting-card read starts this close to the poll-craigslist minute that followed the run's start. A read took about 2.5 s
 * in the first 60 live reads (2027-01-02 00:24-00:35Z), so 20 s leaves room for a slow one to finish first.
 */
export const STOP_BEFORE_POLL_MS = 20_000;
/** A Craigslist run older than this is not waited for: a run ends within 150 s or the platform ends it. */
export const OTHER_RUN_WINDOW_MS = 180_000;

export function msUntilNextCraigslistPoll(nowMs: number): number {
  return CRAIGSLIST_POLL_EVERY_MS - (((nowMs % CRAIGSLIST_POLL_EVERY_MS) + CRAIGSLIST_POLL_EVERY_MS) % CRAIGSLIST_POLL_EVERY_MS);
}

/**
 * The run's one stop time, fixed when it starts: the next poll-craigslist minute less the margin. Fixed, not sampled per read,
 * so a read that runs across the minute cannot roll the stop forward to the poll after.
 */
export function waitingReadStopAt(runStartMs: number): number {
  return runStartMs + msUntilNextCraigslistPoll(runStartMs) - STOP_BEFORE_POLL_MS;
}

/**
 * Another poll-listing-feeds run that selected a Craigslist feed and has not finished, started in the last 3 minutes. An
 * unreadable answer counts as a run in progress: the reader waits for its next turn rather than risk two requests at once.
 */
export async function otherCraigslistRunActive(
  // deno-lint-ignore no-explicit-any
  supabase: any,
  ownRunId: string,
  nowMs: number,
): Promise<boolean> {
  try {
    let call = supabase.from("extraction_runs").select("id").eq("source", "poll-listing-feeds").eq("status", "running")
      .neq("id", ownRunId).gte("started_at", new Date(nowMs - OTHER_RUN_WINDOW_MS).toISOString())
      .contains("metadata", { targets: [{ source: "craigslist" }] }).limit(1);
    if (typeof call?.abortSignal === "function") call = call.abortSignal(AbortSignal.timeout(3000));
    const { data, error } = await call;
    if (error || !Array.isArray(data)) return true;
    return data.length > 0;
  } catch {
    return true;
  }
}
