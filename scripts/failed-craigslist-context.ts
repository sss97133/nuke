// Private, read-only review of failures predating capture retention. No Deno permissions.
// bash scripts/data/q.sh "$(cat scripts/failed-craigslist-context.sql)" |
//   deno run --cached-only scripts/failed-craigslist-context.ts
// Keep stdout private. Snapshot IDs are stable keys for joining review results.
// Neither a numeric post ID nor a successful parse establishes a vehicle match.
import { extractFromHtml } from "../supabase/functions/extract-craigslist/extract.ts";
import { listingReview } from "../supabase/functions/_shared/listingReview.ts";

const rows = await new Response(Deno.stdin.readable).json();
if (!Array.isArray(rows) || rows.length > 50) {
  throw Error("Expected up to 50 archived pages");
}
for (const { id, fetched_at, listing_url, html, success } of rows) {
  const snapshot = { snapshot_id: id, observed_at: fetched_at };
  try {
    if (!success || !html) {
      console.log(
        JSON.stringify({
          ...snapshot,
          status: success ? "missing_or_oversize" : "fetch_failed",
        }),
      );
      continue;
    }
    const url = new URL(listing_url);
    if (!/(^|\.)craigslist\.org$/i.test(url.hostname)) throw Error();
    const x = extractFromHtml(html, listing_url);
    const expected = url.pathname.match(/\/(\d{8,})\.html$/)?.[1];
    if (!x.post_id || (expected && expected !== x.post_id)) {
      console.log(
        JSON.stringify({ ...snapshot, status: "unresolved_identity" }),
      );
      continue;
    }
    const {
      drive,
      transmission,
      condition,
      paint_color,
      fuel,
      type,
      title_status,
      odometer,
      odometer_broken,
      odometer_rolled_over,
    } = x.attributes;
    console.log(JSON.stringify({
      ...snapshot,
      status: "parsed_only",
      post_id: x.post_id,
      posted_at: x.posted_at,
      seller_class: x.seller_class?.value,
      year: x.year,
      make: x.make,
      model: x.model,
      drive,
      transmission,
      condition,
      paint_color,
      fuel,
      type,
      title_status,
      odometer,
      odometer_broken,
      odometer_rolled_over,
      review: listingReview(x.description, x.image_urls),
    }));
  } catch {
    console.log(JSON.stringify({ ...snapshot, status: "parse_error" }));
  }
}
