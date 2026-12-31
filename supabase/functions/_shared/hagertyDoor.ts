/**
 * The one door to hagerty.com. Every reader (the board's search page, the hourly feed, a lot page) asks here, so one refusal
 * stops them all for 24 hours: no request, no other client name, no paid route. The stop is the text on Hagerty's
 * live_auction_sources row, which sync-live-hagerty-check raises on.
 */
import { archiveFetch, type ArchiveFetchOptions, isAwsWafChallengeHtml } from "./archiveFetch.ts";

export const HAGERTY = "hagerty-marketplace"; // live_auction_sources.slug, live_board_houses.house and vehicles.platform_source
const REFUSED = "Hagerty refused ";
/** What a reader answers in a stop: "allowance_deferred" is read as "not now" (poll-listing-feeds/ledger.ts), so no attempt is counted. */
export const HAGERTY_DEFERRED = `allowance_deferred: ${REFUSED}`;
const STOP_MS = 24 * 3_600_000;

export interface HagertyPage { html: string | null; error?: string | null; statusCode?: number | null }

/** The source row's error when a page was refused, else null. A timeout or a 5xx is not a refusal. */
export function hagertyRefusal(page: HagertyPage, now: number): string | null {
  const refused = page.html ? isAwsWafChallengeHtml(page.html)
    : [401, 403, 429, 451].includes(page.statusCode ?? 0) || /blocked|forbidden|captcha|challenge|auth_required|login/i.test(page.error ?? "");
  return refused
    ? `${REFUSED}${new Date(now).toISOString()} (${page.error ?? `HTTP ${page.statusCode ?? "unknown"}`}): no request for 24 hours` : null;
}

/** True for 24 hours after a refusal. */
export function hagertyStopped(lastError: string | null | undefined, now: number): boolean {
  if (!lastError?.startsWith(REFUSED)) return false;
  const at = Date.parse(lastError.slice(REFUSED.length).split(" ")[0]);
  return !Number.isFinite(at) || now - at < STOP_MS;
}

/** Hagerty's source row and the stop on it. Throws when the row cannot be read: an unknown stop is no permission to ask. */
// deno-lint-ignore no-explicit-any
export async function hagertySource(db: any): Promise<{ id: string; stop: string | null }> {
  const { data, error } = await db.from("live_auction_sources").select("id, last_sync_error").eq("slug", HAGERTY).single();
  if (error || !data) throw new Error(`Hagerty not asked: its source row cannot be read (${error?.message ?? "no row"})`);
  return { id: data.id, stop: hagertyStopped(data.last_sync_error, Date.now()) ? data.last_sync_error : null };
}

/** Ask for one page unless Hagerty is stopped; once more, the same way, after a timeout or a 5xx. A refusal is stored before it is returned. */
export async function askHagerty<P extends HagertyPage>(
  db: any, // deno-lint-ignore-line no-explicit-any
  ask: () => Promise<P>,
): Promise<{ page: P | null; stop: string | null }> {
  const { stop } = await hagertySource(db);
  if (stop) return { page: null, stop };
  let page = await ask();
  let refusal = hagertyRefusal(page, Date.now());
  if (!page.html && !refusal && (!page.statusCode || page.statusCode >= 500)) {
    page = await ask();
    refusal = hagertyRefusal(page, Date.now());
  }
  if (!refusal) return { page, stop: null };
  for (let attempt = 0; attempt < 2; attempt++) {
    const { error } = await db.rpc("live_auction_board_sync", { p_slug: HAGERTY, p_lots: [], p_complete: false, p_error: refusal });
    if (!error) break;
    console.error(`[hagerty] refusal not stored (${attempt + 1} of 2): ${error.message}`);
  }
  return { page: null, stop: refusal };
}

/** True for an address on hagerty.com itself, by host, never by text in the address. */
export function isHagertyUrl(url: string): boolean {
  try { return /(^|\.)hagerty\.com$/i.test(new URL(url).hostname); } catch { return false; }
}

/** A Hagerty page, archived: one request under our own name, never a paid one. For every reader but the board. */
export async function hagertyArchivePage(
  db: any, // deno-lint-ignore-line no-explicit-any
  url: string,
  options: Pick<ArchiveFetchOptions, "callerName" | "maxAgeSec" | "skipCache">,
  get: typeof archiveFetch = archiveFetch,
) {
  return await askHagerty(db, () => get(url, {
    ...options, platform: "hagerty", useFirecrawl: false, firecrawlOnBlock: false, includeMarkdown: false,
    directFetchOptions: { publicOnly: true },
  }));
}
