// Preferred vehicles first. A feed page often holds more unseen listings than
// one poll may read, so the read order decides which of them reach NUKE.
// listing_url_taste scores each URL's own words (year, make, model in the
// slug) with compute_taste_score, the same scale marketplace_listings carry.
// This only reorders the page: it adds no URL, drops none and changes no cap.

/** compute_taste_score at or above this is a preferred vehicle (taste_geographic_coverage). */
export const PREFERRED_TASTE = 60;

export type TasteSummary = {
  /** URLs the database scored. 0 with an error means the page kept its own order. */
  scored: number;
  /** URLs on the page that score as preferred. */
  preferred_found: number;
  /** Preferred URLs among the ones this poll will read. */
  preferred_planned?: number;
  error: string | null;
};

/** Highest taste first; ties and unscored URLs keep the page's order. */
export function orderByTaste(urls: readonly string[], taste: ReadonlyMap<string, number>): string[] {
  return urls
    .map((url, i) => ({ url, i, t: taste.get(url) ?? -1 }))
    .sort((a, b) => b.t - a.t || a.i - b.i)
    .map(x => x.url);
}

export function countPreferred(urls: readonly string[], taste: ReadonlyMap<string, number>): number {
  let n = 0;
  for (const url of urls) if ((taste.get(url) ?? 0) >= PREFERRED_TASTE) n++;
  return n;
}

/** One RPC per page. Never throws: a failure comes back as an error and an empty map. */
export async function readUrlTaste(
  // deno-lint-ignore no-explicit-any
  supabase: any,
  urls: readonly string[],
  timeoutMs: number,
): Promise<{ taste: Map<string, number>; error: string | null }> {
  const taste = new Map<string, number>();
  if (urls.length === 0) return { taste, error: null };
  try {
    const { data, error } = await supabase
      .rpc("listing_url_taste", { p_urls: urls.slice(0, 2000) })
      .abortSignal(AbortSignal.timeout(Math.max(1, timeoutMs)));
    if (error) return { taste, error: String(error.message ?? error) };
    for (const row of (Array.isArray(data) ? data : []) as Array<{ url?: unknown; taste?: unknown }>) {
      const t = Number(row?.taste);
      if (typeof row?.url === "string" && Number.isFinite(t)) taste.set(row.url, t);
    }
    return { taste, error: null };
  } catch (e) {
    return { taste, error: e instanceof Error ? e.message : String(e) };
  }
}
