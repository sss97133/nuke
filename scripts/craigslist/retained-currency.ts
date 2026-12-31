// Read the unit on one dated Craigslist price, using the same archived page.
// Do not guess from a dollar sign, the location or a different visit to the ad.
import { parsePostInfo } from "../../supabase/functions/_shared/craigslistAttributes.ts";
import type { ObservationInput } from "../../supabase/functions/_shared/observationWriter.ts";

type Report = {
  id: string;
  vehicle_id: string;
  source_identifier: string;
  source_url: string;
  observed_at: string;
  amount: number;
  snapshot_id: string;
};

type Page = {
  id: string;
  html: string;
  html_sha256: string;
  listing_url: string;
  fetched_at: string;
  fetch_method: string;
  platform: string;
  success: boolean;
  http_status: number;
};

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const postUrl = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/[a-zA-Z0-9]+$/;

async function sha256(html: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(html));
  return Array.from(new Uint8Array(bytes), x => x.toString(16).padStart(2, "0")).join("");
}

/** A supplemental unit for writeObservation. Never another asking price or sighting. */
export async function craigslistCurrency(report: Report, page: Page): Promise<ObservationInput | null> {
  if (!uuid.test(report.id) || !uuid.test(report.vehicle_id) || !uuid.test(report.snapshot_id) ||
      !postUrl.test(report.source_url) || !/^[0-9]{6,24}$/.test(report.source_identifier) ||
      !Number.isSafeInteger(report.amount) || report.amount < 1 || report.amount > 999999999 ||
      page.id !== report.snapshot_id || page.listing_url !== report.source_url ||
      page.platform !== "craigslist" || page.fetch_method !== "direct" || page.http_status !== 200 || page.success !== true ||
      !page.html || !/^[0-9a-f]{64}$/.test(page.html_sha256)) return null;

  // PostgreSQL retains microseconds. Do not silently truncate them when pairing two clocks.
  const instant = (s: string) => {
    if (typeof s !== "string") return null;
    const m = s.match(/^(\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d)(?:\.(\d{1,6}))?(?:Z|\+00(?::00)?)$/);
    if (!m) return null;
    const time = m[1].replace(" ", "T") + "." + (m[2] ?? "").padEnd(6, "0") + "Z";
    const parsed = Date.parse(time);
    return Number.isFinite(parsed) && parsed <= Date.now() &&
        new Date(parsed).toISOString().slice(0, 23) === time.slice(0, 23) ? time : null;
  };
  const at = instant(report.observed_at);
  if (!at || at !== instant(page.fetched_at) || await sha256(page.html) !== page.html_sha256 ||
      (page.html.match(/<p\b[^>]*\bclass="[^"]*\bpostinginfo\b[^"]*"[^>]*>\s*post id:/gi) ?? []).length !== 1 ||
      parsePostInfo(page.html).post_id !== report.source_identifier) return null;

  const blocks = [...page.html.matchAll(/<script type="application\/ld\+json" id="ld_posting_data"\s*>([\s\S]*?)<\/script>/g)];
  if (blocks.length !== 1 || (page.html.match(/\bid=["']ld_posting_data["']/gi) ?? []).length !== 1) return null;
  const json = blocks[0][1];
  let item;
  try { item = JSON.parse(json); } catch { return null; }
  const offer = item?.offers;
  const citation = '"priceCurrency":"USD"';
  if (!["http://schema.org", "https://schema.org"].includes(item?.["@context"]) ||
      item?.["@type"] !== "Product" || offer?.["@type"] !== "Offer" || offer.priceCurrency !== "USD" ||
      typeof offer.price !== "string" || offer.price !== report.amount + ".00" ||
      !json.includes(citation) || ["offers", "price", "priceCurrency"].some(key =>
        (json.match(new RegExp('"' + key + '"\\s*:', 'g')) ?? []).length !== 1)) return null;
  const headers = [...page.html.matchAll(/<span\b[^>]*\bclass="price"[^>]*>\s*([^<>]+?)\s*<\/span>/gi)];
  if (headers.length !== 1 || headers[0][1] !== "$" + report.amount.toLocaleString("en-US")) return null;

  return {
    writer: "retained-craigslist-currency",
    vehicleId: report.vehicle_id,
    source: { platform: "craigslist", url: page.listing_url, sourceIdentifier: report.source_identifier },
    observationKind: "listing",
    extractionMethod: "craigslist_offer_currency_v1",
    fields: { price_currency: "USD", source_claims_only: true },
    testimonyOnly: ["price_currency", "source_claims_only"],
    observedAt: at,
    sourceSnapshotId: page.id,
    citationExcerpt: citation,
    hashRawData: true,
    rawData: {
      field: "Product.offers.priceCurrency",
      price_observation_id: report.id,
      post_id: report.source_identifier,
      price: report.amount,
      source_capture: { snapshot_id: page.id, observed_at: at, html_sha256: page.html_sha256 },
    },
  };
}
