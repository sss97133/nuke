import { craigslistCurrency } from "./retained-currency.ts";

const report = {
  id: "00000000-0000-4000-8000-000000000001",
  vehicle_id: "00000000-0000-4000-8000-000000000002",
  snapshot_id: "00000000-0000-4000-8000-000000000003",
  source_identifier: "8123456789",
  source_url: "https://www.craigslist.org/view/d/old-car/AbcDe",
  observed_at: "2026-03-19 08:04:17.125+00",
  amount: 5500,
};
const ld = '<script type="application/ld+json" id="ld_posting_data" >' +
  '{"@context":"http://schema.org","@type":"Product","offers":{"@type":"Offer","price":"5500.00","priceCurrency":"USD"}}</script>';
const body = '<p class="postinginfo">post id: 8123456789</p><span class="price">$5,500</span>';
const html = ld + body;
async function page(text = html) {
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return {
    id: report.snapshot_id, listing_url: report.source_url, fetched_at: "2026-03-19T08:04:17.125000Z",
    fetch_method: "direct", platform: "craigslist", success: true, http_status: 200, html: text,
    html_sha256: Array.from(new Uint8Array(hash), x => x.toString(16).padStart(2, "0")).join(""),
  };
}
function check(v: unknown): asserts v {
  if (!v) throw new Error("unexpected currency reading");
}

Deno.test("binds only the unit to one exact observation, post, amount, page and time", async () => {
  const p = await page();
  const r = await craigslistCurrency(report, p);
  check(r && r.vehicleId === report.vehicle_id);
  check(r.source.sourceIdentifier === report.source_identifier && r.source.url === report.source_url);
  check(r.fields.price_currency === "USD" && r.fields.source_claims_only === true);
  check(Object.keys(r.fields).length === 2 && Object.keys(r.fields).every(k => r.testimonyOnly?.includes(k)));
  check(r.citationExcerpt === '"priceCurrency":"USD"' && r.hashRawData && r.observedAt === p.fetched_at);
  check(r.sourceSnapshotId === p.id && r.rawData.source_capture.html_sha256 === p.html_sha256);
  check(r.rawData.price_observation_id === report.id && r.rawData.price === report.amount);
});

Deno.test("a dollar sign, country, seller text or other offer cannot supply USD", async () => {
  for (const text of [
    body + 'Price in USD', html.replace("USD", "CAD"), html.replace(',"priceCurrency":"USD"', ""),
    html.replace("Product", "BreadcrumbList"), html.replace("Offer", "AggregateOffer"),
    html.replace("posting_data", "other_data"), html.replace("schema.org", "example.com"),
    html.replace('"USD"', '"CAD","priceCurrency":"USD"'), html.replace("5500.00", "5500.10"),
    html.replace("5,500", "5,000"), html.replace("8123456789", "8123456780"),
    html.replace("postinginfo", "sellertext"), html + ld, html + body,
    html + '<span class="price">$5,000</span>', html.replace("</script>", ",</script>"),
  ]) check(await craigslistCurrency(report, await page(text)) === null);
});

Deno.test("withholds the unit on changed bytes, a repost, a different price or even a different microsecond", async () => {
  const p = await page();
  for (const patch of [
    { html: html + " " }, { html_sha256: "0".repeat(64) }, { id: report.id },
    { fetched_at: "2026-03-19T08:04:17.125001Z" }, { listing_url: report.source_url.toLowerCase() },
    { platform: "other" }, { http_status: 410 }, { success: false }, { fetch_method: "cached" },
  ]) check(await craigslistCurrency(report, { ...p, ...patch }) === null);
  for (const patch of [
    { amount: 5500.01 }, { amount: 0 }, { amount: 5600 }, { source_identifier: "8123456780" },
    { id: "" }, { vehicle_id: "" }, { observed_at: "2026-03-19T08:04:17" },
  ]) check(await craigslistCurrency({ ...report, ...patch }, p) === null);
});
