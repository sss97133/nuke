// Craigslist ads that only their search card reached. The search-card job lands every card the stored search pages show
// (cards.ts), but only the feed poll opens an ad, and it reads what it can in what is left of its 110 s after the search
// pages and removal checks. Measured 2027-01-01 22:00Z: 13,413 live Craigslist asks had never been opened (no
// observation), 13,399 of them never even tried, half of them older than six days; of the cars the cards created in the
// 24 h before, 1,313 of 1,724 had no description, no mileage and one photo. The feed poll runs about 100 s of every
// 300 s, so the site sits unasked for the rest.
//
// This reader is a feed of its own (fetch_strategy 'craigslist_waiting_cards'), polled by its own cron job in that gap:
// its URLs are those unopened live cards, the ones whose live window ends first going first, so no ad is left out for
// its score or its age. The ledger, the plan, ingest and the one-request-per-2-s spacing are the feed poll's own.

export const WAITING_CARDS_STRATEGY = "craigslist_waiting_cards";
/** More than one run reads: URLs the ledger still holds back (a failed read waiting out its backoff) do not starve the rest. */
export const WAITING_CARDS_WINDOW = 400;

const SHARE = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/[A-Za-z0-9]{10,40}$/;

export type WaitingCardsReceipt = {
  /** Unopened live cards handed to the plan this run, soonest to leave first. */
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
