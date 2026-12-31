/**
 * A search page shows only the lots that close first. Where a house's board job reads the whole list (sync-live-auctions) and keeps
 * it on the schedule (monitored_auctions), the open lots without a car there are listings this feed has not brought in yet.
 */

/**
 * The page's links, then the house's other open lots without a car, the first to close first. No request to the house.
 * If the schedule cannot be read, the page's links alone, and the receipt says so.
 */
export async function withScheduledLots(
  db: any, // deno-lint-ignore-line no-explicit-any
  house: string, // live_auction_sources.slug
  pageUrls: string[],
): Promise<{ urls: string[]; receipt: Record<string, unknown> }> {
  const scope = "open_scheduled_lots_without_a_car";
  const { data, error } = await db.from("monitored_auctions").select("external_auction_url, live_auction_sources!inner(slug)")
    .eq("live_auction_sources.slug", house).eq("is_live", true).is("vehicle_id", null).gt("auction_end_time", new Date().toISOString())
    .order("auction_end_time", { ascending: true }).limit(500);
  if (error) return { urls: pageUrls, receipt: { scope, error: String(error.message).slice(0, 160) } };
  const urls = new Set(pageUrls);
  for (const lot of data ?? []) if (lot.external_auction_url) urls.add(lot.external_auction_url);
  return { urls: [...urls], receipt: { scope, waiting: data?.length ?? 0, not_on_page: urls.size - new Set(pageUrls).size } };
}
