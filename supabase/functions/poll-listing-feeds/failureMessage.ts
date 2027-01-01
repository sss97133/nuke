// What listing_feeds.last_error says when a poll lands nothing. The leading code stays what readers match on
// (parsed_zero, ingest_failed); the cause follows it, so the row names why and not only that it failed.

/** The page came back but held no listings. When the rendered read was refused, that refusal is the cause: the poller
 * fell back to the unrendered page, which on a script-built site has no listings in it (GovDeals, 2026-10 to 2026-12). */
export function parsedZeroMessage(blockNote: string, refusedRead: string | null): string {
  if (blockNote || !refusedRead) return `parsed_zero${blockNote}`;
  return `parsed_zero (read without rendering; ${refusedRead.slice(0, 200)})`;
}

/** Every ingest errored: carry the first one's own words (Collecting Cars said only "1/1 errored" for 16 days). */
export function ingestFailedMessage(errored: number, attempted: number, firstError?: string | null): string {
  const cause = firstError?.trim();
  return `ingest_failed: ${errored}/${attempted} ingest calls errored${cause ? `; first: ${cause.slice(0, 300)}` : ""}`;
}
