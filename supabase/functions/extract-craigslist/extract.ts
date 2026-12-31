// extract-craigslist, the half that needs no network: page HTML in, listing out.
// Craigslist is server-rendered: JSON-LD for title, price, place and photos; the attribute block for the rest.
// index.ts fetches the page through archiveFetch (which archives it to listing_page_snapshots) and calls this.

import { type CraigslistSellerClass, type CraigslistAttributes, type CraigslistPlace, isCurrencyCode, parseCapture, stripTags } from '../_shared/craigslistAttributes.ts';
import { toMiles } from '../_shared/odometer.ts';

export interface CraigslistExtracted {
  url: string;
  title: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  price: number | null;
  /** The ISO code the page states for that price (JSON-LD offers.priceCurrency). Null when it states none. */
  price_currency: string | null;
  mileage: number | null;
  location: string | null;
  exterior_color: string | null;
  transmission: string | null;
  drivetrain: string | null;
  fuel_type: string | null;
  cylinders: string | null;
  body_style: string | null;
  condition: string | null;
  title_status: string | null;
  description: string | null;
  image_urls: string[];
  /** The post's own clocks (ISO 8601 UTC) and id, read from the page. */
  posted_at: string | null;
  updated_at: string | null;
  post_id: string | null;
  /** Identity-grade VIN only (see _shared/craigslistAttributes judgeVin); the seller's text is in attributes.vin_raw. */
  vin: string | null;
  /** The whole attribute block, a stable object: see CraigslistAttributes. */
  seller_class?: CraigslistSellerClass;
  attributes: CraigslistAttributes;
  /** City, region, postal code and approximate point; never the street line. Absent when the page has none. */
  place?: CraigslistPlace;
  source_capture?: { snapshot_id: string; observed_at: string };
}

function extractJsonLd(html: string): any | null {
  // Craigslist has JSON-LD with vehicle data in <script type="application/ld+json" id="ld_posting_data">
  const match = html.match(/<script type="application\/ld\+json" id="ld_posting_data"\s*>([\s\S]*?)<\/script>/);
  if (!match) return null;

  try {
    return JSON.parse(match[1]);
  } catch {
    return null;
  }
}

function extractSpanValue(html: string, spanClass: string): string | null {
  // Extract value from <span class="valu {spanClass}">...</span>
  // Pattern needs to match either: plain text OR <a>text</a>
  const pattern = new RegExp(`<span class="valu ${spanClass}"[^>]*>(?:[\\s]*<a[^>]*>([^<]+)<\\/a>|([^<]+))`, 'i');
  const match = html.match(pattern);
  // match[1] is if content was in <a> tag, match[2] is if it was plain text
  const result = (match?.[1] || match?.[2])?.replace(/\s+/g, ' ').trim();
  return result || null;
}

function parseYearMakeModel(makeModelStr: string): { make: string | null; model: string | null } {
  // Input format: "gmc yukon slt 4x4" or similar
  if (!makeModelStr || !makeModelStr.trim()) {
    return { make: null, model: null };
  }

  const parts = makeModelStr.trim().split(/\s+/);
  if (parts.length === 0) return { make: null, model: null };

  const make = parts[0];
  const model = parts.slice(1).join(' ');

  return {
    make: make ? (make.charAt(0).toUpperCase() + make.slice(1).toLowerCase()) : null,
    model: model || null
  };
}

function textOf(raw: string | undefined): string | null {
  const t = (raw ?? "").replace(/&#0?39;|&apos;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, "&").replace(/\s+/g, " ").trim();
  return t || null;
}

/**
 * The post's whole photo gallery, in gallery order, at full size. The page lists the gallery twice: JSON-LD `image`
 * (which carries a subset on many posts) and the `imgList` script variable the gallery viewer itself reads (every photo,
 * 600x450 urls). Craigslist serves each photo at _1200x900 as well; the size is a suffix on the same image id.
 * Measured 2026-10-15: every stored Craigslist image URL was the 600x450 size.
 */
export const CRAIGSLIST_FULL_SIZE = "1200x900";

export function fullSizeImageUrl(url: string): string {
  return url.replace(/_\d+x\d+c?\.jpg(\?.*)?$/i, `_${CRAIGSLIST_FULL_SIZE}.jpg`);
}

/** The image id without its size suffix: the key two sizes of one photo share. */
export function imageKey(url: string): string {
  return (url.split("/").pop() ?? url).replace(/_\d+x\d+c?\.jpg(\?.*)?$/i, "");
}

export function extractGallery(html: string, jsonLdImages: string[] = []): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  const add = (u: unknown) => {
    if (typeof u !== "string" || !u.startsWith("https://")) return;
    const k = imageKey(u);
    if (seen.has(k)) return;
    seen.add(k);
    out.push(fullSizeImageUrl(u));
  };
  const start = html.search(/var\s+imgList\s*=\s*\[/);
  if (start >= 0) {
    const open = html.indexOf("[", start);
    let depth = 0, inStr = false, esc = false, end = -1;
    for (let i = open; i < html.length; i++) {
      const c = html[i];
      if (inStr) { if (esc) esc = false; else if (c === "\\") esc = true; else if (c === '"') inStr = false; continue; }
      if (c === '"') inStr = true;
      else if (c === "[") depth++;
      else if (c === "]" && --depth === 0) { end = i; break; }
    }
    if (end > open) {
      try {
        const list = JSON.parse(html.slice(open, end + 1));
        if (Array.isArray(list)) for (const it of list) add(it?.url);
      } catch { /* fall back to the JSON-LD list */ }
    }
  }
  for (const u of jsonLdImages) add(u);
  return out;
}

/** Some US share pages omit the Product block but still quote an ask in the post heading.
 * Only trust the post's own heading before the seller text, never an amount from the body or a related ad. */
function postHeadingPrice(html: string, url: string, title: string): number | null {
  if (!/^https:\/\/www\.craigslist\.org\/view\/d\/[\w-]+\/[\w-]+$/.test(url) || /ld_posting_data/i.test(html)) return null;
  // Read contiguous source spans. An omitted block must never join fragments into a tag or price.
  const beforeBody = html.split('<section id="postingbody"', 1)[0];
  const sections: string[] = [];
  let from = 0;
  for (const hidden of beforeBody.matchAll(/<!--[\s\S]*?(?:-->|$)|<(script|style|template|noscript)\b[\s\S]*?(?:<\/\1\s*>|$)/gi)) {
    sections.push(beforeBody.slice(from, hidden.index));
    from = hidden.index + hidden[0].length;
  }
  sections.push(beforeBody.slice(from));
  const canonical = sections.flatMap(s => [...s.matchAll(/<link rel="canonical" href="([^"]+)"/gi)]);
  if (canonical.length !== 1 || canonical[0][1] !== url || !sections.some(s => /<meta name="geo\.region" content="US-[A-Z]{2}"/.test(s))) return null;
  const headings = sections.flatMap(s => [...s.matchAll(/<h1 class="postingtitle">([\s\S]*?)<\/h1>/gi)]);
  if (headings.length !== 1) return null;
  const heading = headings[0][1];
  if (heading.match(/<span class="price">/gi)?.length !== 1) return null;
  const match = heading.match(/^\s*<span class="postingtitletext">\s*<span id="titletextonly">([^<]+)<\/span>\s*-\s*<span class="price">\s*\$([1-9]\d{0,2}(?:,\d{3}){1,2}|[1-9]\d{0,8})\s*<\/span>/i);
  if (!match || textOf(match[1]) !== title) return null;
  return Number(match[2].replace(/,/g, ""));
}

/**
 * The odometer box has no unit, and sellers also type "178" for 178k. The text settles both, on the box's own digits only:
 * "178k miles" makes it 178,000; "301,000 km" makes it kilometres. A text that gives the box's number as miles keeps it.
 */
function milesFromBox(box: number | null, text: string | null): number | null {
  if (box === null || box < 1 || !text) return box;
  const says = (number: string, unit: string) =>
    text.match(new RegExp(String.raw`(?<![\d.,$])${number}\s*(?:(?:original|actual|highway)\s+)?${unit}`, "i"));
  const miles = String.raw`mi(?:les?)?\b`, km = String.raw`(?:kms?|kilomet(?:er|re)s?)\b(?!\s*(?:\/|per\b|an\b))`;
  const inK = String.raw`${box}(?:\s?k|,(\d{3}))`;
  const full = box < 1000 ? String(box)
    : String.raw`(?:${Math.floor(box / 1000)},?${String(box % 1000).padStart(3, "0")}${box % 1000 ? "" : String.raw`|${box / 1000}\s?k`})`;
  if (says(full, miles)) return box;
  if (box > 999) return says(full, km) ? toMiles({ value: box, unit: "km" }) : box;
  const m = says(inK, miles), k = m ? null : says(inK, km);
  if (k) return toMiles({ value: box * 1000 + Number(k[1] ?? 0), unit: "km" });
  return m ? box * 1000 + Number(m[1] ?? 0) : box;
}

export function extractFromHtml(html: string, url: string): CraigslistExtracted {
  // Parse JSON-LD structured data
  const jsonLd = extractJsonLd(html);

  // Extract title and basic info
  // The page can carry a title, place and asking price even without Product JSON-LD.
  const title = jsonLd?.name || textOf(html.match(/<span id="titletextonly">([^<]*)<\/span>/i)?.[1]) || null;
  const location = jsonLd?.offers?.availableAtOrFrom?.address?.addressLocality
    || textOf(html.match(/<meta name="geo\.placename" content="([^"]*)"/i)?.[1]) || null;

  // Extract year from HTML attributes (it's a span class, not attr class)
  const yearStr = extractSpanValue(html, 'year');
  const year = yearStr ? parseInt(yearStr, 10) : null;

  // Extract make/model from makemodel attribute (it's a span class, not attr class)
  const makeModelStr = extractSpanValue(html, 'makemodel') || '';
  const { make, model } = parseYearMakeModel(makeModelStr);

  // The attribute block and the post's own id and clocks
  const { post_id, posted_at, updated_at, attributes, place, seller_class } = parseCapture(html, url);

  // Extract description from postingbody
  let description: string | null = null;
  const descMatch = html.match(/<section id="postingbody"[^>]*>([\s\S]*?)<\/section>/);
  if (descMatch) {
    // Remove QR code div and clean up HTML
    description = stripTags(
      descMatch[1]
        .replace(/<div class="print-information[^>]*>[\s\S]*?<\/div>/g, '')
        .replace(/<br\s*\/?>/gi, '\n')
        .replace(/<\/(p|div|li|ul|ol|h[1-6])>/gi, '\n'),
    )
      .replace(/[ \t\r\f\v]+/g, ' ')
      .replace(/ ?\n ?/g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      .trim()
      .slice(0, 30000) || null;
  }

  const price = jsonLd?.offers?.price ? Math.round(parseFloat(jsonLd.offers.price))
    : title && post_id && posted_at && description ? postHeadingPrice(html, url, title) : null;
  // The code stands beside one amount and speaks for no other: a price read from the heading has none.
  const price_currency = jsonLd?.offers?.price && isCurrencyCode(jsonLd.offers.priceCurrency) ? jsonLd.offers.priceCurrency : null;

  // Extract images from JSON-LD
  const image_urls: string[] = extractGallery(
    html,
    jsonLd?.image && Array.isArray(jsonLd.image) ? jsonLd.image.filter((url: string) => url && url.startsWith('https://')) : [],
  );

  return {
    url,
    title,
    year,
    make,
    model,
    price,
    price_currency,
    mileage: milesFromBox(attributes.odometer, description),
    location,
    exterior_color: attributes.paint_color,
    transmission: attributes.transmission,
    drivetrain: attributes.drive,
    fuel_type: attributes.fuel,
    cylinders: attributes.cylinders,
    body_style: attributes.type,
    condition: attributes.condition,
    title_status: attributes.title_status,
    description,
    image_urls,
    posted_at,
    updated_at,
    post_id,
    ...(seller_class ? { seller_class } : {}),
    vin: attributes.vin,
    attributes,
    ...(place ? { place } : {}),
  };
}

/**
 * The import_queue row for one extracted listing. raw_data carries the whole attribute block as `attributes`
 * (always present, all-null when the page had none) beside the post's id and clocks.
 */
export function buildQueueRow(extracted: CraigslistExtracted): Record<string, unknown> {
  return {
    listing_url: extracted.url,
    listing_title: extracted.title,
    listing_price: extracted.price,
    listing_year: extracted.year,
    listing_make: extracted.make,
    listing_model: extracted.model,
    thumbnail_url: extracted.image_urls[0] || null,
    raw_data: {
      mileage: extracted.mileage,
      location: extracted.location,
      exterior_color: extracted.exterior_color,
      transmission: extracted.transmission,
      drivetrain: extracted.drivetrain,
      fuel_type: extracted.fuel_type,
      cylinders: extracted.cylinders,
      body_style: extracted.body_style,
      condition: extracted.condition,
      title_status: extracted.title_status,
      description: extracted.description,
      image_urls: extracted.image_urls,
      posted_at: extracted.posted_at,
      updated_at: extracted.updated_at,
      post_id: extracted.post_id,
      attributes: extracted.attributes,
      ...(extracted.seller_class ? { seller_class: extracted.seller_class } : {}),
    },
    status: 'pending',
    extractor_version: 'extract-craigslist-v2',
  };
}
