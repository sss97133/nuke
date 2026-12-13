// A Craigslist search card can have a striking asking price and no individual
// ad read yet. Use a single optional lookup for the dedicated poll. These keys
// only choose which ad to read. They never qualify a deal or supply a URL.
type Hint = {
  link: string;
  current_price: number;
  position_share: number;
  witnessed_at: string;
  live_until: string;
};
const windowMs = 72 * 3600_000;
const maxHints = 256;
const share = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/[A-Za-z0-9]{10,40}$/;
const placeholders = new Set([1, 123, 1234, 12345, 123456]);

export async function readCardHints(db: any, at: number): Promise<Hint[]> {
  const now = new Date(at).toISOString(), since = new Date(at - windowMs).toISOString();
  // Matches classified_asks_live_price_candidates. Request no seller text or photos.
  const result = await db.from("classified_asks_live")
    .select("link:card->>url,current_price,position_share,witnessed_at,live_until")
    .eq("source_platform", "craigslist").is("observation_id", null)
    .eq("asked_positioned", true).eq("sold_positioned", true)
    .gte("position_share", 0).lte("position_share", 0.1)
    .gte("witnessed_at", since).lte("witnessed_at", now)
    .gte("seen_at", since).gt("live_until", now).gt("current_price", 0)
    .order("witnessed_at", { ascending: false }).limit(maxHints)
    .abortSignal(AbortSignal.timeout(1200));
  if (result.error || !Array.isArray(result.data)) throw new Error("Card hints unavailable");
  return result.data;
}

export type CardPriority = ReturnType<typeof cardPriority>;

export function cardPriority(read: (at: number) => Promise<Hint[]>, clock: () => number = Date.now) {
  let hints: Hint[] | null = null;
  let unavailable = false, moved = false;
  return {
    // At most one page per invocation gives up a fresh slot. A peek at an
    // unseen listing never displaces a due retry, revisit or removal check.
    async prepare(remainingMs: number) {
      if (moved || unavailable || remainingMs < 25_000) return;
      if (hints === null) {
        try {
          hints = (await read(clock())).slice(0, maxHints);
        } catch {
          unavailable = true;
        }
      }
    },
    choose(fresh: readonly string[], cap: number): number {
      if (moved || !hints || cap < 1 || fresh.length <= cap) return -1;
      const at = clock();
      let best = -1, lowest = Infinity;
      for (const hint of hints) {
        if (!hint || typeof hint.link !== "string" || !share.test(hint.link) ||
          !Number.isFinite(hint.current_price) || hint.current_price <= 0 || placeholders.has(hint.current_price) ||
          !Number.isFinite(hint.position_share) || hint.position_share < 0 || hint.position_share > 0.1 ||
          !(Date.parse(hint.live_until) > at)) continue;
        const age = at - Date.parse(hint.witnessed_at);
        if (!(age >= 0 && age < windowMs)) continue;
        const i = fresh.indexOf(hint.link);
        if (i < 0) continue;
        // Already getting a promising ad from this page. Keep the original plan.
        if (i < cap) return -1;
        if (hint.position_share < lowest) {
          best = i;
          lowest = hint.position_share;
        }
      }
      if (best >= cap) moved = true;
      return best;
    },
    status() {
      return unavailable ? "unavailable" : moved ? "selected" : hints ? "checked" : "unused";
    },
  };
}
