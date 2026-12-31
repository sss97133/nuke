/**
 * EXTRACT BARRETT-JACKSON v2.0
 *
 * Two-tier extraction for Barrett-Jackson auction pages:
 *   1. PREFERRED: Direct HTTP fetch via archiveFetch (free, tries to bypass Cloudflare)
 *      - Parse JSON-LD, embedded JSON, or HTML for structured data
 *   2. FALLBACK: archiveFetch with Firecrawl (JS-rendered, costs $0.01/page)
 *      - Parse markdown + raw HTML with regex patterns
 *
 * BJ docket pages have:
 *   - Labeled fields in markdown: "1966Year", "CHEVROLETMake", "EL CAMINOModel"
 *   - Images on Azure CDN: BarrettJacksonCDN.azureedge.net/staging/carlist/items/fullsize/cars/
 *   - Embedded JSON with price/sold status (sometimes)
 *   - JSON-LD schema.org Product or Vehicle data (sometimes)
 *
 * All pages archived to listing_page_snapshots via archiveFetch.
 * Quality gate prevents garbage data from entering the database.
 *
 * Actions:
 *   POST { "url": "..." }                            -- Extract single URL
 *   POST { "action": "batch_from_queue", "limit": 10 } -- Process queue items
 *   POST { "action": "re_enrich", "limit": 50 }     -- Re-enrich existing vehicles
 *   POST { "action": "stats" }                       -- Queue statistics
 */

import { odometerMilesFromText } from "../_shared/odometerText.ts";
import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import { readCatalogPages } from "./catalogProbe.ts";
import { BJ_ORIGIN, type DocketLotAttrs, type DocketMode, docketApiUrl, docketLotDay, docketLotImages, docketLotPrice, docketLotStatus, docketLotUrl, parseDocketPage } from "./docketApi.ts";
import { archiveFetch, readArchivedPage } from "../_shared/archiveFetch.ts";
import { qualityGate } from "../_shared/extractionQualityGate.ts";
import { cleanVehicleFields } from "../_shared/pollutionDetector.ts";
import { normalizeVehicleFields } from "../_shared/normalizeVehicle.ts";
import { writeObservation } from "../_shared/observationWriter.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { mustWrite, softWrite } from '../_shared/writeResult.ts';
import { fillOnlyIdentity, identityConflict, REVISION_DIFFERENT_CAR } from '../_shared/identityMatch.ts';
import { checkedIdentity, CURRENT_STATUS, ForcedVehicleMissing, forcedVehicleId, InactiveVehicle, type Lifecycle, liveVehicleTarget, resolveVehicleTarget, updateCurrentVehicle } from "./vehicleTarget.ts";
import { deletedVinHolder, findVinHolder, heldVinObservation, reportHeldVin, writeWithoutHeldVin } from "../_shared/vinHolder.ts";
import { capturedSaleDay } from "./eventDate.ts";
import { originImageUrl } from "./imageUrl.ts";
import { saveGallery } from "./gallery.ts";
import { auctionReading, docketLotNumber, docketStatus, episodeSoldAt, episodeStatus, statesResult } from "./episode.ts";
import { patchForLiveRow } from "../_shared/vehicleEventWrite.ts";
import {
  applyBarrettJacksonVehicleFacets,
  parseBarrettJacksonHeadline,
} from "./vehicleFacets.ts";

/** The resolved vehicle is a different car than the lot: nothing is written, a revision item is returned (missing: identity_match,
 *  reason: different_car, next action: relink). Photos and episodes for a different car never attach to that vehicle. */
class IdentityRefused extends Error {
  constructor(public vehicleId: string, public url: string, public detail: string) { super(`identity refused: different_car (${detail})`); }
  get revision() { return { ...REVISION_DIFFERENT_CAR, vehicle_id: this.vehicleId, incoming_url: this.url, detail: this.detail }; }
}

const EXTRACTOR_VERSION = "2.0.1";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function okJson(data: unknown, status = 200) {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// ─── Types ──────────────────────────────────────────────────────────────────

interface BJVehicle {
  url: string;
  title: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  series_code: string | null;
  trim_package: string | null;
  body_style_facet: string | null;
  style: string | null;
  vin: string | null;
  transmission: string | null;
  engine: string | null;
  cylinders: number | null;
  exterior_color: string | null;
  interior_color: string | null;
  mileage: number | null;
  sale_price: number | null;
  description: string | null;
  auction_name: string | null;
  event_date: string | null;
  lot_number: string | null;
  status: string | null;
  image_urls: string[];
  extraction_method: "json_ld" | "embedded_json" | "html" | "markdown";
}

// ─── Title case helper ──────────────────────────────────────────────────────

function titleCase(s: string): string {
  const preserveUpper = new Set([
    'BMW', 'AMG', 'GT', 'SS', 'RS', 'GTS', 'GTO', 'GTI', 'GTR',
    'SL', 'SLK', 'SLS', 'CLS', 'CLK', 'SUV', 'TDI', 'TSI',
    'V6', 'V8', 'V10', 'V12', 'I4', 'I6', 'W12', 'HP', 'RPM', 'CI',
    'AWD', 'FWD', 'RWD', '4WD', 'CVT', 'DSG', 'PDK',
    'SC', 'SE', 'LE', 'LT', 'LS', 'LTZ', 'SRT', 'TRD', 'SSR',
    'XJ', 'XK', 'XF', 'DB', 'DB5', 'DB9', 'DB11',
    'M3', 'M4', 'M5', 'M6', 'Z3', 'Z4', 'X3', 'X5', 'X6',
    'F1', 'F40', 'F50', 'II', 'III', 'IV', 'VI',
  ]);
  return s
    .split(/\s+/)
    .map(word => {
      const upper = word.toUpperCase();
      if (preserveUpper.has(upper)) return upper;
      if (/^[A-Z]\d+$/i.test(word)) return word.toUpperCase();
      return word.charAt(0).toUpperCase() + word.slice(1).toLowerCase();
    })
    .join(' ');
}

// ─── Parse BJ RSC (React Server Components) vehicle data ────────────────────
// BJ is a Next.js app that embeds rich vehicle data in the RSC payload.
// This is the BEST extraction method: all fields, structured, free.

function parseRscVehicleData(html: string, url: string): BJVehicle | null {
  // Look for the vehicle JSON pattern in RSC payload:
  //   "vehicle":{"id":55543,"documentId":"...","attributes":{...}}
  // The data is escaped JSON inside script tags with self.__next_f.push()
  const vehiclePatterns = [
    // Unescaped JSON (rare but possible)
    /"vehicle":\{"id":\d+[^}]*"attributes":\{[^}]*"title":"([^"]+)"/,
    // Escaped JSON in RSC payload (common)
    /\\?"vehicle\\?":\{\\?"id\\?":\d+[^}]*\\?"attributes\\?":\{[^}]*\\?"title\\?":\\?"([^"\\]+)\\?"/,
  ];

  for (const pattern of vehiclePatterns) {
    const match = html.match(pattern);
    if (!match) continue;

    // Found vehicle data. Now extract the full attributes block.
    // Find the start of the "attributes" object
    const titleInHtml = match[0];
    const titleIdx = html.indexOf(titleInHtml);
    if (titleIdx === -1) continue;

    // Find "attributes":{...} - go back to find it
    const searchStart = Math.max(0, titleIdx - 200);
    const searchBlock = html.substring(searchStart, titleIdx + 3000);

    // Extract key fields using regex (more reliable than trying to parse escaped JSON)
    const vehicle = newEmptyVehicle(url);
    vehicle.extraction_method = "embedded_json";

    // Title
    const titleField = searchBlock.match(/\\?"title\\?":\s*\\?"([^"\\]+)\\?"/);
    if (titleField) {
      vehicle.title = titleCase(titleField[1]);
    }

    // Structured year/make/model fields (preferred over raw title tail)
    const yearField = searchBlock.match(/\\?"year\\?":\s*\\?"(\d{4})\\?"/);
    if (yearField) vehicle.year = parseInt(yearField[1], 10);

    const makeField = searchBlock.match(/\\?"make\\?":\s*\\?"([^"\\]+)\\?"/);
    if (makeField) vehicle.make = titleCase(makeField[1]);

    const modelField = searchBlock.match(/\\?"model\\?":\s*\\?"([^"\\]+)\\?"/);
    if (modelField) vehicle.model = titleCase(modelField[1]);

    if (titleField) {
      const parsedHeadline = parseBarrettJacksonHeadline(titleField[1]);
      if (!vehicle.year && parsedHeadline.year) vehicle.year = parsedHeadline.year;
      if (!vehicle.make && parsedHeadline.make) vehicle.make = parsedHeadline.make;
      if (!vehicle.model && parsedHeadline.modelRest) {
        vehicle.model = titleCase(parsedHeadline.modelRest);
      }
    }

    // VIN
    const vinField = searchBlock.match(/\\?"vin\\?":\s*\\?"([A-Z0-9]+)\\?"/i);
    if (vinField) vehicle.vin = vinField[1];

    // Description - extract full_description value, stopping at the next field boundary
    // BJ RSC format: \"full_description\":\"text here\",\"short_description\":\"...
    const descIdx = searchBlock.indexOf("full_description");
    if (descIdx !== -1) {
      // Find the value start (after the colon and opening quote)
      const afterKey = searchBlock.substring(descIdx);
      const valueStart = afterKey.match(/full_description\\?":\s*\\?"/);
      if (valueStart) {
        const startPos = descIdx + (valueStart.index ?? 0) + valueStart[0].length;
        const remaining = searchBlock.substring(startPos);
        // Find the end: look for ","short_description" or next field boundary
        // The pattern is: text\\",\\\"short_description  or  text","short_description
        const endPatterns = [
          /\\?",\s*\\?"short_description/,
          /\\?",\s*\\?"[a-z_]+\\?":/,
          /",\s*"[a-z_]+"/,
        ];
        let endPos = remaining.length;
        for (const ep of endPatterns) {
          const m = remaining.match(ep);
          if (m && m.index !== undefined && m.index < endPos) {
            endPos = m.index;
          }
        }
        const rawDesc = remaining.substring(0, endPos);
        if (rawDesc.length > 20) {
          vehicle.description = rawDesc
            .replace(/\\n/g, "\n")
            .replace(/\\"/g, '"')
            .replace(/\\\\/g, "\\")
            .replace(/<[^>]+>/g, " ")
            .replace(/&amp;/g, "&")
            .replace(/&nbsp;/g, " ")
            .replace(/\s+/g, " ")
            .trim()
            .slice(0, 5000);
        }
      }
    }

    // Price - BJ uses "$$12,100.00" format
    const priceField = searchBlock.match(/\\?"price\\?":\s*\\?"([^"\\]+)\\?"/);
    if (priceField) {
      const priceStr = priceField[1].replace(/[$,]/g, "");
      const price = parseFloat(priceStr);
      if (Number.isFinite(price) && price >= 100 && price < 100_000_000) {
        vehicle.sale_price = Math.round(price);
      }
    }

    // Colors
    const extColorField = searchBlock.match(/\\?"exterior_color\\?":\s*\\?"([^"\\]+)\\?"/);
    if (extColorField && extColorField[1].trim()) vehicle.exterior_color = titleCase(extColorField[1]);

    const intColorField = searchBlock.match(/\\?"interior_color\\?":\s*\\?"([^"\\]+)\\?"/);
    if (intColorField && intColorField[1].trim()) vehicle.interior_color = titleCase(intColorField[1]);

    // Engine size
    const engineField = searchBlock.match(/\\?"engine_size\\?":\s*\\?"([^"\\]+)\\?"/);
    if (engineField && engineField[1].trim()) vehicle.engine = engineField[1];

    // Cylinders
    const cylField = searchBlock.match(/\\?"number_of_cylinders\\?":\s*\\?"(\d+)\\?"/);
    if (cylField) vehicle.cylinders = parseInt(cylField[1], 10);

    // Transmission
    const transField = searchBlock.match(/\\?"transmission_type_name\\?":\s*\\?"([^"\\]+)\\?"/);
    if (transField && transField[1].trim()) vehicle.transmission = titleCase(transField[1]);

    // Style
    const styleField = searchBlock.match(/\\?"style\\?":\s*\\?"([^"\\]+)\\?"/);
    if (styleField && styleField[1].trim()) vehicle.style = titleCase(styleField[1]);

    // Lot number
    const lotField = searchBlock.match(/\\?"lot_number\\?":\s*\\?"([^"\\]+)\\?"/);
    if (lotField) vehicle.lot_number = docketLotNumber(lotField[1]);

    // Event slug -> auction name
    const eventField = searchBlock.match(/\\?"event_slug\\?":\s*\\?"([^"\\]+)\\?"/);
    if (eventField) vehicle.auction_name = titleCase(eventField[1].replace(/-/g, " "));

    // Is sold
    const soldField = searchBlock.match(/\\?"is_sold\\?":\s*(true|false)/);
    if (soldField) {
      vehicle.status = docketStatus(soldField[1] === "true", lotField?.[1]);
    }

    // Is canceled
    const cancelField = searchBlock.match(/\\?"is_canceled\\?":\s*(true|false)/);
    if (cancelField && cancelField[1] === "true") {
      vehicle.status = "Withdrawn";
    }

    // Check this result against its complete record, including the run day
    // beyond the short identity excerpt. Leave an unknown day undated.
    vehicle.event_date = capturedSaleDay(html, url, vehicle);

    // Mileage from description
    if (vehicle.description) {
      extractMileageFromText(vehicle, vehicle.description);
    }

    // Fallback: extract auction from URL
    extractAuctionFromUrl(vehicle, url);

    // Deterministic facet extraction from headline + description + structured fields
    applyBarrettJacksonVehicleFacets(vehicle);

    if (vehicle.year || vehicle.make) {
      console.log(
        `[BJ] RSC extraction found: ${vehicle.year} ${vehicle.make} ${vehicle.model} ` +
          `(series=${vehicle.series_code}, trim=${vehicle.trim_package}, body=${vehicle.body_style_facet}), ` +
          `vin=${vehicle.vin}, price=$${vehicle.sale_price}`,
      );
      return vehicle;
    }
  }

  return null;
}

// ─── Parse JSON-LD from HTML ────────────────────────────────────────────────

function parseJsonLd(html: string, url: string): BJVehicle | null {
  // Look for JSON-LD schema.org Vehicle or Product data
  const jsonLdRegex = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;
  let match;
  while ((match = jsonLdRegex.exec(html)) !== null) {
    try {
      const data = JSON.parse(match[1]);
      const items = Array.isArray(data) ? data : [data];
      for (const item of items) {
        const type = item["@type"];
        if (type === "Vehicle" || type === "Car" || type === "Product") {
          const vehicle = newEmptyVehicle(url);
          vehicle.extraction_method = "json_ld";

          if (item.name) vehicle.title = titleCase(String(item.name));
          if (item.vehicleIdentificationNumber) vehicle.vin = item.vehicleIdentificationNumber;
          if (item.mileageFromOdometer?.value) {
            const miles = parseInt(String(item.mileageFromOdometer.value).replace(/,/g, ""), 10);
            if (miles > 0 && miles < 1_000_000) vehicle.mileage = miles;
          }
          if (item.color) vehicle.exterior_color = titleCase(String(item.color));
          if (item.vehicleInteriorColor) vehicle.interior_color = titleCase(String(item.vehicleInteriorColor));
          if (item.vehicleTransmission) vehicle.transmission = titleCase(String(item.vehicleTransmission));
          if (item.vehicleEngine?.name) vehicle.engine = String(item.vehicleEngine.name);
          if (item.bodyType) vehicle.style = titleCase(String(item.bodyType));
          if (item.description) vehicle.description = String(item.description).slice(0, 5000);

          // Price from offers
          if (item.offers?.price) {
            const price = parseInt(String(item.offers.price).replace(/[$,]/g, ""), 10);
            if (price >= 100 && price < 100_000_000) vehicle.sale_price = price;
          }

          // Structured fields first, then headline fallback
          if (item.brand?.name) vehicle.make = titleCase(String(item.brand.name));
          if (item.model) vehicle.model = titleCase(String(item.model));
          if (item.vehicleModelDate) vehicle.year = parseInt(String(item.vehicleModelDate), 10) || null;

          if (item.name) {
            const parsedHeadline = parseBarrettJacksonHeadline(String(item.name));
            if (!vehicle.year && parsedHeadline.year) vehicle.year = parsedHeadline.year;
            if (!vehicle.make && parsedHeadline.make) vehicle.make = parsedHeadline.make;
            if (!vehicle.model && parsedHeadline.modelRest) {
              vehicle.model = titleCase(parsedHeadline.modelRest);
            }
          }

          // Extract auction info from URL
          extractAuctionFromUrl(vehicle, url);
          applyBarrettJacksonVehicleFacets(vehicle);

          if (vehicle.year || vehicle.make) return vehicle;
        }
      }
    } catch { /* malformed JSON-LD, skip */ }
  }
  return null;
}

// ─── Parse embedded JSON from BJ HTML ───────────────────────────────────────

function extractEmbeddedJson(html: string): Record<string, unknown> | null {
  const patterns = [
    /\{"title":\s*"[^"]*",\s*"full_description"/,
    /\\?"title\\?":\s*\\?"[^"]*\\?",\s*\\?"full_description\\?"/,
  ];
  for (const pattern of patterns) {
    const idx = html.search(pattern);
    if (idx === -1) continue;
    let depth = 0;
    let end = idx;
    const isEscaped = html[idx] === '\\';
    for (let i = idx; i < Math.min(idx + 10000, html.length); i++) {
      if (isEscaped) {
        if (html.substring(i, i + 2) === '\\{') depth++;
        if (html.substring(i, i + 2) === '\\}') { depth--; if (depth <= 0) { end = i + 2; break; } }
      } else {
        if (html[i] === '{') depth++;
        if (html[i] === '}') { depth--; if (depth <= 0) { end = i + 1; break; } }
      }
    }
    try {
      let raw = html.substring(idx, end);
      if (isEscaped) raw = raw.replace(/\\"/g, '"').replace(/\\{/g, '{').replace(/\\}/g, '}');
      return JSON.parse(raw);
    } catch { continue; }
  }
  return null;
}

function parseEmbeddedJsonVehicle(embedded: Record<string, unknown>, url: string): BJVehicle | null {
  if (!embedded.title && !embedded.full_description) return null;

  const vehicle = newEmptyVehicle(url);
  vehicle.extraction_method = "embedded_json";

  if (typeof embedded.title === "string") {
    vehicle.title = titleCase(embedded.title);
    const parsedHeadline = parseBarrettJacksonHeadline(embedded.title);
    if (parsedHeadline.year) vehicle.year = parsedHeadline.year;
    if (parsedHeadline.make) vehicle.make = parsedHeadline.make;
    if (parsedHeadline.modelRest) vehicle.model = titleCase(parsedHeadline.modelRest);
  }

  if (typeof embedded.full_description === "string" && embedded.full_description.length > 20) {
    vehicle.description = String(embedded.full_description)
      .replace(/<[^>]+>/g, " ")
      .replace(/&amp;/g, "&")
      .replace(/&nbsp;/g, " ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, 5000);
  }

  if (typeof embedded.price === "string") {
    const priceStr = embedded.price.replace(/[$,]/g, "");
    const price = parseFloat(priceStr);
    if (Number.isFinite(price) && price >= 100) vehicle.sale_price = Math.round(price);
  } else if (typeof embedded.price === "number" && embedded.price >= 100) {
    vehicle.sale_price = Math.round(embedded.price as number);
  }

  if (typeof embedded.is_sold === "boolean" && embedded.is_sold) {
    vehicle.status = "Sold";
  }

  if (typeof embedded.vin === "string") vehicle.vin = String(embedded.vin);
  if (typeof embedded.year === "number") vehicle.year = embedded.year as number;
  if (typeof embedded.make === "string") vehicle.make = titleCase(String(embedded.make));
  if (typeof embedded.model === "string") vehicle.model = titleCase(String(embedded.model));
  if (typeof embedded.style === "string" && embedded.style.trim()) {
    vehicle.style = titleCase(String(embedded.style));
  }

  extractAuctionFromUrl(vehicle, url);
  applyBarrettJacksonVehicleFacets(vehicle);

  return (vehicle.year || vehicle.make) ? vehicle : null;
}

// ─── Parse HTML structure (before falling back to markdown) ─────────────────

function parseHtmlStructured(html: string, url: string): BJVehicle | null {
  const vehicle = newEmptyVehicle(url);
  vehicle.extraction_method = "html";

  // Try og:title meta tag for vehicle name
  const ogTitle = html.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']/i);
  if (ogTitle) {
    const cleanOg = ogTitle[1].replace(/\s*[-|].*$/, "").trim();
    vehicle.title = titleCase(cleanOg);
    const parsedHeadline = parseBarrettJacksonHeadline(cleanOg);
    if (parsedHeadline.year) vehicle.year = parsedHeadline.year;
    if (parsedHeadline.make) vehicle.make = parsedHeadline.make;
    if (parsedHeadline.modelRest) vehicle.model = titleCase(parsedHeadline.modelRest);
  }

  // Try <title> tag
  if (!vehicle.year) {
    const htmlTitle = html.match(/<title[^>]*>([^<]+)<\/title>/i);
    if (htmlTitle) {
      const cleanHtmlTitle = htmlTitle[1].replace(/\s*[-|].*$/, "").trim();
      if (!vehicle.title) vehicle.title = titleCase(cleanHtmlTitle);
      const parsedHeadline = parseBarrettJacksonHeadline(cleanHtmlTitle);
      if (parsedHeadline.year) vehicle.year = parsedHeadline.year;
      if (parsedHeadline.make) vehicle.make = parsedHeadline.make;
      if (parsedHeadline.modelRest) vehicle.model = titleCase(parsedHeadline.modelRest);
    }
  }

  // Try og:description for description
  const ogDesc = html.match(/<meta[^>]*property=["']og:description["'][^>]*content=["']([^"']+)["']/i);
  if (ogDesc && ogDesc[1].length > 30) {
    vehicle.description = ogDesc[1].slice(0, 5000);
  }

  extractAuctionFromUrl(vehicle, url);
  applyBarrettJacksonVehicleFacets(vehicle);

  return (vehicle.year || vehicle.make) ? vehicle : null;
}

// ─── Parse markdown (most reliable fallback for BJ) ─────────────────────────

function parseMarkdown(markdown: string, url: string): BJVehicle {
  const vehicle = newEmptyVehicle(url);
  vehicle.extraction_method = "markdown";

  // Extract title: "# 1966 CHEVROLET EL CAMINO PICKUP"
  const titleMatch = markdown.match(/^#\s+(\d{4}\s+[A-Z][A-Z\s\-\/\d]+?)$/m);
  if (titleMatch) {
    vehicle.title = titleCase(titleMatch[1].trim());
  }

  // Extract labeled fields from the Details section
  // Pattern: "1966Year", "CHEVROLETMake", "EL CAMINOModel", etc.
  const fieldPatterns: [RegExp, keyof BJVehicle][] = [
    [/(\d{4})Year/m, "year"],
    [/([A-Z][A-Z\s\-\.\/]+?)Make/m, "make"],
    [/([A-Z][A-Z\s\-\.\/\d]+?)Model/m, "model"],
    [/([A-Z][A-Z\s\-\.\/]+?)Style/m, "style"],
    [/(\d+)Cylinders?/m, "cylinders"],
    [/([A-Z][A-Z\s\-\.\/\d]+?)Transmission/m, "transmission"],
    [/([A-Z\d][A-Z\s\-\.\/\d]+?)Engine Size/m, "engine"],
    [/([A-Z][A-Z\s\-\.\/]+?)Exterior Color/m, "exterior_color"],
    [/([A-Z][A-Z\s\-\.\/]+?)Interior Color/m, "interior_color"],
    [/([A-Z0-9]+)Vin/m, "vin"],
  ];

  for (const [pattern, field] of fieldPatterns) {
    const match = markdown.match(pattern);
    if (match) {
      const val = match[1].trim();
      if (field === "year") {
        vehicle.year = parseInt(val, 10);
      } else if (field === "cylinders") {
        vehicle.cylinders = parseInt(val, 10);
      } else if (
        field === "make" || field === "model" || field === "style" ||
        field === "exterior_color" || field === "interior_color" ||
        field === "transmission"
      ) {
        vehicle[field] = titleCase(val);
      } else if (field === "engine" || field === "vin") {
        vehicle[field] = val;
      }
    }
  }

  // Fallback: parse year/make/model from title text
  if (vehicle.title) {
    const parsedHeadline = parseBarrettJacksonHeadline(vehicle.title);
    if (!vehicle.year && parsedHeadline.year) vehicle.year = parsedHeadline.year;
    if (!vehicle.make && parsedHeadline.make) vehicle.make = parsedHeadline.make;
    if (!vehicle.model && parsedHeadline.modelRest) {
      vehicle.model = titleCase(parsedHeadline.modelRest);
    }
  }

  // Fallback: parse from URL slug: /1965-pontiac-gto-200318
  if (!vehicle.year || !vehicle.make) {
    const slugMatch = url.match(/\/(\d{4})-([a-z]+(?:-[a-z]+)?)-(.+?)-(\d{4,})$/i);
    if (slugMatch) {
      if (!vehicle.year) vehicle.year = parseInt(slugMatch[1], 10);
      if (!vehicle.make) vehicle.make = titleCase(slugMatch[2].replace(/-/g, " "));
      if (!vehicle.model) {
        // Model is everything between make and the numeric ID
        vehicle.model = titleCase(slugMatch[3].replace(/-/g, " "));
      }
      if (!vehicle.lot_number) vehicle.lot_number = slugMatch[4];
    }
  }

  // Sale price
  const pricePatterns = [
    /Sold\s+for\s+\$([0-9,]+)/i,
    /Hammer\s+Price[:\s]+\$([0-9,]+)/i,
    /Final\s+Price[:\s]+\$([0-9,]+)/i,
    /Sale\s+Price[:\s]+\$([0-9,]+)/i,
    /Sold\s*[-–]\s*\$([0-9,]+)/i,
    /\$([0-9,]+)\s*(?:sold|hammer|final)/i,
  ];
  for (const pattern of pricePatterns) {
    const priceMatch = markdown.match(pattern);
    if (priceMatch) {
      const price = parseInt(priceMatch[1].replace(/,/g, ""), 10);
      if (price >= 100 && price < 100_000_000) {
        vehicle.sale_price = price;
        break;
      }
    }
  }

  // Auction name from URL
  extractAuctionFromUrl(vehicle, url);

  // Status
  const statusMatch = markdown.match(
    /Status:\s*(Sold|No Sale|Upcoming|Withdrawn)/i,
  );
  if (statusMatch) {
    vehicle.status = statusMatch[1];
  }
  // Also try "SOLD" badge pattern
  if (!vehicle.status && /\b(SOLD)\b/.test(markdown)) {
    vehicle.status = "Sold";
  }

  // Description
  const descMatch = markdown.match(
    /### Description[\s\S]*?## Details\s+([\s\S]+?)(?=\n##|\n###|!\[|$)/,
  );
  if (descMatch) {
    vehicle.description = descMatch[1].trim().slice(0, 5000);
  } else {
    // Try alternate patterns
    const altPatterns = [
      /## Details\s+(This \d{4}[\s\S]+?)(?=\n##|\n###|\n!\[|$)/,
      /## Details\s+([\s\S]+?)(?=\n##|\n###|\n!\[|$)/,
      /## Description\s+([\s\S]+?)(?=\n##|\n###|\n!\[|$)/,
      // BJ docket pages may have description in a different format
      /(?:^|\n)(This (?:exceptional|stunning|beautiful|rare|remarkable|incredible|gorgeous|pristine|immaculate|original|restored|custom)[\s\S]{50,2000})(?=\n\n|\n##|$)/im,
    ];
    for (const pattern of altPatterns) {
      const altMatch = markdown.match(pattern);
      if (altMatch && altMatch[1].trim().length > 30) {
        vehicle.description = altMatch[1].trim().slice(0, 5000);
        break;
      }
    }
  }

  // Mileage from text
  extractMileageFromText(vehicle, (vehicle.description || "") + " " + markdown);

  applyBarrettJacksonVehicleFacets(vehicle);

  return vehicle;
}

// ─── Image URL extraction ───────────────────────────────────────────────────

function extractImageUrls(html: string): string[] {
  const urls = new Set<string>();

  // Azure CDN image URLs (primary BJ CDN)
  const cdnRegex =
    /https:\/\/BarrettJacksonCDN\.azureedge\.net\/staging\/carlist\/items\/(?:fullsize|thumbnail)\/cars\/[^"'\s)]+\.(jpg|jpeg|png|webp)/gi;
  let m;
  while ((m = cdnRegex.exec(html)) !== null) {
    // Prefer fullsize over thumbnail
    const imgUrl = m[0].replace('/thumbnail/', '/fullsize/');
    urls.add(imgUrl);
  }

  // Also check for other image CDN patterns BJ may use
  const altCdnRegex =
    /https:\/\/[^"'\s)]*barrett[^"'\s)]*\.(?:azureedge\.net|cloudfront\.net|amazonaws\.com)[^"'\s)]+\.(jpg|jpeg|png|webp)/gi;
  while ((m = altCdnRegex.exec(html)) !== null) {
    urls.add(originImageUrl(m[0]).replace('/thumbnail/', '/fullsize/'));
  }

  // og:image
  const ogImage = html.match(/<meta[^>]*property=["']og:image["'][^>]*content=["']([^"']+)["']/i);
  if (ogImage && ogImage[1].includes("barrett")) {
    urls.add(originImageUrl(ogImage[1]));
  }

  // Filter out non-vehicle images (venue maps, logos, site chrome)
  const junkLower = ['/auctionsite', 'location_map', '/images/auctionsite'];
  return [...urls].filter(u => !junkLower.some(p => u.toLowerCase().includes(p)));
}

// ─── Mileage extraction helper ──────────────────────────────────────────────

function extractMileageFromText(vehicle: BJVehicle, text: string): void {
  if (vehicle.mileage) return;
  // Odometer context required (shared with Bonhams): skips "120 miles per hour", "55 mpg", "601hp".
  const miles = odometerMilesFromText(text);
  if (miles && miles < 1_000_000) vehicle.mileage = miles;
}

// ─── Helpers ────────────────────────────────────────────────────────────────

function newEmptyVehicle(url: string): BJVehicle {
  return {
    url,
    title: null,
    year: null,
    make: null,
    model: null,
    series_code: null,
    trim_package: null,
    body_style_facet: null,
    style: null,
    vin: null,
    transmission: null,
    engine: null,
    cylinders: null,
    exterior_color: null,
    interior_color: null,
    mileage: null,
    sale_price: null,
    description: null,
    auction_name: null,
    event_date: null,
    lot_number: null,
    status: null,
    image_urls: [],
    extraction_method: "markdown",
  };
}

/** A lot from the docket/results JSON (docketApi.ts) as the vehicle saveVehicle writes. */
function lotToVehicle(a: DocketLotAttrs, mode: DocketMode, url: string): BJVehicle {
  const v = newEmptyVehicle(url);
  v.extraction_method = "embedded_json";
  const clean = (x: string | null | undefined) => (typeof x === "string" && x.trim() && !/^other - n\/a$/i.test(x.trim()) ? x.trim() : null);
  if (clean(a.title)) v.title = titleCase(clean(a.title)!);
  const y = parseInt(String(a.year ?? ""), 10);
  if (y >= 1880 && y <= new Date().getFullYear() + 2) v.year = y;
  if (clean(a.make)) v.make = titleCase(clean(a.make)!);
  if (clean(a.model)) v.model = titleCase(clean(a.model)!);
  if (a.title) {
    const h = parseBarrettJacksonHeadline(a.title);
    if (!v.year && h.year) v.year = h.year;
    if (!v.make && h.make) v.make = h.make;
    if (!v.model && h.modelRest) v.model = titleCase(h.modelRest);
  }
  if (clean(a.vin) && /^[A-Z0-9]{5,17}$/i.test(clean(a.vin)!)) v.vin = clean(a.vin)!.toUpperCase();
  if (clean(a.style)) v.style = titleCase(clean(a.style)!);
  if (clean(a.exterior_color)) v.exterior_color = titleCase(clean(a.exterior_color)!);
  if (clean(a.interior_color)) v.interior_color = titleCase(clean(a.interior_color)!);
  if (clean(a.engine_size)) v.engine = clean(a.engine_size);
  const cyl = parseInt(String(a.number_of_cylinders ?? ""), 10);
  if (cyl > 0 && cyl <= 16) v.cylinders = cyl;
  if (clean(a.transmission_type_name)) v.transmission = titleCase(clean(a.transmission_type_name)!);
  const desc = clean(a.full_description) ?? clean(a.short_description);
  if (desc) v.description = desc.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().slice(0, 5000);
  v.lot_number = docketLotNumber(a.lot_number ?? null);
  v.auction_name = a.event_slug ? titleCase(a.event_slug.replace(/-/g, " ")) : null;
  v.status = docketLotStatus(a, mode);
  v.event_date = docketLotDay(a);
  v.sale_price = v.status === "Sold" || v.status === "Not Sold" ? docketLotPrice(a) : null;
  v.image_urls = docketLotImages(a);
  if (v.description) extractMileageFromText(v, v.description);
  extractAuctionFromUrl(v, url);
  applyBarrettJacksonVehicleFacets(v);
  return v;
}

function extractAuctionFromUrl(vehicle: BJVehicle, url: string): void {
  // Auction name: /scottsdale-2024/ or /palm-beach-2022/
  const auctionMatch = url.match(/barrett-jackson\.com\/([a-z\-]+-\d{4})\//i);
  if (auctionMatch && !vehicle.auction_name) {
    vehicle.auction_name = titleCase(auctionMatch[1].replace(/-/g, " "));
  }

  // Lot number (numeric ID at end of URL)
  const lotMatch = url.match(/-(\d{4,})$/);
  if (lotMatch && !vehicle.lot_number) {
    vehicle.lot_number = lotMatch[1];
  }
}

function isPageRemoved(html: string | null, markdown: string | null): boolean {
  // BJ is a Next.js app that includes 404 component text in the SSR bundle
  // of EVERY page. We can't just search for "no longer available" in raw HTML.
  // Instead, check the <title> tag — if it contains a vehicle year+make, page is valid.
  if (html) {
    const titleMatch = html.match(/<title[^>]*>([^<]+)<\/title>/i);
    if (titleMatch) {
      const title = titleMatch[1];
      // If title contains year + vehicle info, page is valid
      if (/\d{4}\s+[A-Z]/.test(title)) return false;
      // If title says "not found" or "error", page is removed
      if (/not found|error|404/i.test(title)) return true;
    }
  }

  // For markdown (Firecrawl output), check more carefully
  if (markdown) {
    // If markdown has the BJ labeled fields pattern, it's a real vehicle page
    if (/\d{4}Year/m.test(markdown)) return false;
    // If the markdown heading has a vehicle pattern, it's valid
    if (/^#\s+\d{4}\s+[A-Z]/m.test(markdown)) return false;

    // Check for 404 patterns in markdown (not just anywhere in raw HTML)
    if (
      /item you are looking.*no longer available/i.test(markdown) ||
      /page not found/i.test(markdown) ||
      /404\s+not found/i.test(markdown)
    ) {
      return true;
    }
  }

  return false;
}

// ─── Fetch + parse (tries direct first, falls back to Firecrawl) ────────────

let lastCaptureSource = ""; // cache | direct | firecrawl: where the page behind the last parse came from (reported by action extract)

async function fetchAndParse(url: string, opts?: { retainedFirst?: boolean; noFirecrawl?: boolean; noFetch?: boolean }): Promise<BJVehicle & { capture_source?: string }> {
  // Step 1: Try direct HTTP fetch (free, uses archiveFetch with cache)
  // BJ has Cloudflare but archiveFetch handles retries/proxies
  // retainedFirst: use any retained capture however old (re-landing a lot whose vehicle was lost needs the capture, not a new fetch)
  // noFetch: read the retained capture and nothing else. barrett-jackson.com/robots.txt disallows every crawler but Google's, so a
  // re-land must never make a request; a lot with no capture is reported (NO_RETAINED_CAPTURE), not fetched.
  let directResult: Awaited<ReturnType<typeof archiveFetch>>;
  if (opts?.noFetch) {
    const kept = await readArchivedPage(url, { platform: "barrett-jackson", maxAgeSec: 10 * 365 * 86400, htmlOnly: true });
    if (!kept.html) throw new Error("NO_RETAINED_CAPTURE");
    directResult = { html: kept.html, markdown: kept.markdown, source: "cache", cached: true, snapshotId: kept.snapshotId, url, platform: "barrett-jackson", statusCode: 200, error: null, costCents: 0 };
  } else {
    directResult = await archiveFetch(url, {
      platform: "barrett-jackson",
      useFirecrawl: false,
      callerName: "extract-barrett-jackson",
      ...(opts?.retainedFirst ? { maxAgeSec: 10 * 365 * 86400 } : {}),
    });
  }
  lastCaptureSource = directResult.cached ? "cache" : directResult.source;

  const isBlocked = directResult.statusCode === 403 || directResult.statusCode === 503 ||
    (directResult.html && directResult.html.length < 50000 &&
     (directResult.html.includes("cf_chl_opt") || directResult.html.includes("Just a moment")));
  if (directResult.html && !isBlocked) {
    if (isPageRemoved(directResult.html, null)) {
      throw new Error("PAGE_NOT_FOUND");
    }

    // Try RSC vehicle data first (best source: all fields, structured, free)
    const fromRsc = parseRscVehicleData(directResult.html, url);
    if (fromRsc && fromRsc.year && fromRsc.make) {
      fromRsc.image_urls = extractImageUrls(directResult.html);
      return fromRsc;
    }

    // Try JSON-LD (schema.org structured data)
    const fromJsonLd = parseJsonLd(directResult.html, url);
    if (fromJsonLd && fromJsonLd.year && fromJsonLd.make) {
      fromJsonLd.image_urls = extractImageUrls(directResult.html);
      console.log(`[BJ] Parsed via JSON-LD (free): ${fromJsonLd.year} ${fromJsonLd.make} ${fromJsonLd.model}`);
      return fromJsonLd;
    }

    // Try legacy embedded JSON
    const embedded = extractEmbeddedJson(directResult.html);
    if (embedded) {
      const fromEmbedded = parseEmbeddedJsonVehicle(embedded, url);
      if (fromEmbedded && fromEmbedded.year && fromEmbedded.make) {
        fromEmbedded.image_urls = extractImageUrls(directResult.html);
        if (fromEmbedded.description) {
          extractMileageFromText(fromEmbedded, fromEmbedded.description);
        }
        console.log(`[BJ] Parsed via embedded JSON (free): ${fromEmbedded.year} ${fromEmbedded.make} ${fromEmbedded.model}`);
        return fromEmbedded;
      }
    }

    // Try HTML meta tags
    const fromHtml = parseHtmlStructured(directResult.html, url);
    if (fromHtml && fromHtml.year && fromHtml.make) {
      fromHtml.image_urls = extractImageUrls(directResult.html);
      console.log(`[BJ] Parsed via HTML meta (free): ${fromHtml.year} ${fromHtml.make} ${fromHtml.model}`);
      return fromHtml;
    }
  }

  if (opts?.noFirecrawl) throw new Error("NO_USABLE_CAPTURE");
  // Step 2: Fallback to Firecrawl (BJ usually requires JS rendering)
  console.log(`[BJ] Direct fetch insufficient, falling back to Firecrawl for ${url}`);
  const fcResult = await archiveFetch(url, {
    platform: "barrett-jackson",
    useFirecrawl: true,
    includeMarkdown: true,
    waitForJs: 5000,
    callerName: "extract-barrett-jackson",
    forceRefresh: true, // Don't use the direct-fetch cache
  });

  if (fcResult.error && !fcResult.html && !fcResult.markdown) {
    throw new Error(`Fetch failed: ${fcResult.error}`);
  }

  if (isPageRemoved(fcResult.html, fcResult.markdown)) {
    throw new Error("PAGE_NOT_FOUND");
  }

  // Try structured data from Firecrawl HTML
  if (fcResult.html) {
    // RSC vehicle data (best source)
    const fromRsc = parseRscVehicleData(fcResult.html, url);
    if (fromRsc && fromRsc.year && fromRsc.make) {
      fromRsc.image_urls = extractImageUrls(fcResult.html);
      return fromRsc;
    }

    const fromJsonLd = parseJsonLd(fcResult.html, url);
    if (fromJsonLd && fromJsonLd.year && fromJsonLd.make) {
      fromJsonLd.image_urls = extractImageUrls(fcResult.html);
      console.log(`[BJ] Parsed via JSON-LD (Firecrawl): ${fromJsonLd.year} ${fromJsonLd.make} ${fromJsonLd.model}`);
      return fromJsonLd;
    }

    const embedded = extractEmbeddedJson(fcResult.html);
    if (embedded) {
      const fromEmbedded = parseEmbeddedJsonVehicle(embedded, url);
      if (fromEmbedded && fromEmbedded.year && fromEmbedded.make) {
        fromEmbedded.image_urls = extractImageUrls(fcResult.html);
        if (fromEmbedded.description) extractMileageFromText(fromEmbedded, fromEmbedded.description);
        console.log(`[BJ] Parsed via embedded JSON (Firecrawl): ${fromEmbedded.year} ${fromEmbedded.make} ${fromEmbedded.model}`);
        return fromEmbedded;
      }
    }
  }

  // Final fallback: markdown parsing (most reliable for BJ)
  if (fcResult.markdown) {
    const fromMd = parseMarkdown(fcResult.markdown, url);

    // Also apply embedded JSON data on top of markdown results
    if (fcResult.html) {
      const embedded = extractEmbeddedJson(fcResult.html);
      if (embedded) {
        if (!fromMd.sale_price && typeof embedded.price === "string") {
          const priceStr = (embedded.price as string).replace(/[$,]/g, "");
          const price = parseFloat(priceStr);
          if (Number.isFinite(price) && price >= 100) fromMd.sale_price = Math.round(price);
        }
        if (typeof embedded.is_sold === "boolean" && embedded.is_sold && !fromMd.status) {
          fromMd.status = "Sold";
        }
        if (typeof embedded.full_description === "string" && !fromMd.description) {
          const desc = String(embedded.full_description)
            .replace(/<[^>]+>/g, " ")
            .replace(/&amp;/g, "&")
            .replace(/&nbsp;/g, " ")
            .replace(/\s+/g, " ")
            .trim();
          if (desc.length > 30) {
            fromMd.description = desc.slice(0, 5000);
            applyBarrettJacksonVehicleFacets(fromMd);
          }
        }
      }

      fromMd.image_urls = extractImageUrls(fcResult.html);
    }

    // Also extract images from markdown
    if (fromMd.image_urls.length === 0) {
      const mdImageSet = new Set<string>();
      const mdImgRegex = /https:\/\/BarrettJacksonCDN\.azureedge\.net[^)\s"']+\.(jpg|jpeg|png|webp)/gi;
      let imgM;
      while ((imgM = mdImgRegex.exec(fcResult.markdown)) !== null) {
        mdImageSet.add(imgM[0]);
      }
      fromMd.image_urls = [...mdImageSet];
    }

    if (fromMd.year || fromMd.make) {
      console.log(`[BJ] Parsed via markdown: ${fromMd.year} ${fromMd.make} ${fromMd.model}`);
      return fromMd;
    }
  }

  throw new Error("Could not parse vehicle data from page");
}

// ─── Save vehicle (with quality gate + pollution detection) ─────────────────

export async function saveVehicle(
  supabase: SupabaseClient,
  vehicle: BJVehicle,
  forceVehicleId?: string,
): Promise<{ vehicleId: string; isNew: boolean; fieldsUpdated: string[]; qualityScore: number; auctionFailed: boolean }> {
  // Ensure deterministic facet extraction has run on the vehicle before identity check & write
  applyBarrettJacksonVehicleFacets(vehicle);

  // Keep the oldest match among the known URL spellings. Read in target
  // priority order so unavailable evidence never looks like a new vehicle.
  const urlSpellings = listingUrlSpellings(vehicle.url);
  const lookupVin = vehicle.vin && vehicle.vin.length >= 5 ? String(vehicle.vin).replace(/[",().\\]/g, "") : null;
  const resolved = await resolveVehicleTarget(
    forceVehicleId,
    () => supabase.from("import_queue").select("vehicle_id")
      .in("listing_url", urlSpellings).not("vehicle_id", "is", null)
      .order("created_at", { ascending: true }).limit(1).maybeSingle(),
    () => supabase.from("vehicles").select("id")
      .in("discovery_url", urlSpellings).order("created_at", { ascending: true }).limit(1).maybeSingle(),
    // Only a live holder is this car. A VIN on a deleted vehicle, or on several live ones, names none.
    lookupVin
      ? async () => {
        const holder = await findVinHolder(supabase, lookupVin);
        return { data: holder.kind === "live" ? { id: holder.id } : null, error: holder.kind === "error" ? holder : null };
      }
      : undefined,
  );
  const target = await liveVehicleTarget(supabase, resolved, { url: vehicle.url, urls: urlSpellings, vin: lookupVin });
  const existingId = target.kind === "new" ? undefined : target.id;

  // Identity guard: the lot must be the same car as the vehicle it resolved to (a VIN or URL match is not enough: the
  // docket car overwrote a BaT sport truck's year, make, model, VIN, URL and photos, 2026-10-15). Fill-only below.
  type Existing = Lifecycle & Record<string, unknown> & {
    year: number | null; make: string | null; model: string | null; vin: string | null; sale_price: number | null; sale_date: string | null;
  };
  const existingIdentity = existingId ? checkedIdentity(target, await supabase.from("vehicles")
    .select("year,make,model,vin,sale_price,sale_date,mileage,color,description,transmission,body_style,engine_type,interior_color,series,trim,listing_title,status,deleted_at,merged_into_vehicle_id")
    .eq("id", existingId).maybeSingle<Existing>()) : null;
  if (existingId && existingIdentity) {
    const conflict = identityConflict(existingIdentity, { year: vehicle.year, make: vehicle.make, model: vehicle.model, vin: vehicle.vin });
    if (conflict) throw new IdentityRefused(existingId, vehicle.url, conflict);
  }

  // Build raw data payload
  // Sale rule (lock 1, 2026-09-27): a Barrett-Jackson figure is the sale only when the page says
  // sold ("is_sold" in the RSC payload, SOLD in the markdown); on "Not Sold" / "Withdrawn" / unknown
  // it is not a sale and goes to high_bid. The status travels with the price (nulls are stripped
  // below, so an unknown result writes no status).
  const bjStatus = String(vehicle.status || "").toLowerCase();
  const bjSold = bjStatus === "sold";
  const bjNotSold = bjStatus === "not sold";
  const rawData: Record<string, unknown> = {
    year: vehicle.year,
    make: vehicle.make,
    model: vehicle.model,
    series: vehicle.series_code,
    trim: vehicle.trim_package,
    body_style: vehicle.body_style_facet || vehicle.style || null,
    listing_title: vehicle.title,
    vin: vehicle.vin && vehicle.vin.length >= 5 ? vehicle.vin : null,
    transmission: vehicle.transmission,
    engine_type: vehicle.engine,
    color: vehicle.exterior_color,
    interior_color: vehicle.interior_color,
    mileage: vehicle.mileage,
    sale_price: bjSold ? vehicle.sale_price : null,
    high_bid: !bjSold ? vehicle.sale_price : null,
    sale_status: bjSold ? "sold" : (bjNotSold ? "not_sold" : null),
    auction_outcome: bjSold ? "sold" : (bjNotSold ? "no_sale" : null),
    description: vehicle.description,
    discovery_url: vehicle.url,
    discovery_source: "barrett-jackson",
    listing_source: "barrett-jackson",
    source: "barrett-jackson",
    extractor_version: EXTRACTOR_VERSION,
  };

  // Normalize fields (transmission, trim, model, colors)
  const normalized = normalizeVehicleFields(rawData);

  // Clean fields (strip HTML, reject polluted values)
  const cleaned = cleanVehicleFields(normalized, { platform: "barrett-jackson" });

  // Quality gate
  const gate = qualityGate(cleaned as Record<string, any>, {
    source: "barrett-jackson",
    sourceType: "auction",
  });

  if (gate.action === "reject") {
    console.warn(`[BJ] Quality gate REJECTED ${vehicle.url}: ${gate.issues.join(", ")}`);
    throw new Error(`Quality gate rejected (score=${gate.score}): ${gate.issues.slice(0, 3).join(", ")}`);
  }

  if (gate.action === "flag_for_review") {
    console.warn(`[BJ] Quality gate FLAGGED ${vehicle.url} (score=${gate.score}): ${gate.issues.join(", ")}`);
  }

  // Build clean upsert payload (no nulls for updates)
  const cleanData: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(gate.cleaned)) {
    if (v !== null && v !== undefined) cleanData[k] = v;
  }
  // The sale's day, for a sold lot with a stated day not after tomorrow. The market's dated views read vehicles.sale_date;
  // Barrett-Jackson never wrote it (77 of a 100-lot sample of sold 2026 Palm Beach lots had none, 2026-12-09). Fill-only
  // on an existing vehicle (below): a date the vehicle already carries is never replaced.
  {
    const day = bjSold && vehicle.event_date ? String(vehicle.event_date).slice(0, 10) : null;
    const tomorrow = new Date(Date.now() + 86_400_000).toISOString().slice(0, 10);
    if (day && /^\d{4}-\d{2}-\d{2}$/.test(day) && day <= tomorrow) cleanData.sale_date = day;
  }

  let vehicleId: string;
  let isNew = false;
  let vinHeldBy: string | null = null; // the deleted vehicle that has this lot's VIN: the lot lands without the column
  const fieldsUpdated: string[] = [];

  if (existingId) {
    if (!existingIdentity) throw new Error("Missing vehicle identity");
    const trackFields = [
      "vin", "mileage", "color", "description", "transmission",
      "body_style", "engine_type", "sale_price", "interior_color",
      "series", "trim", "listing_title",
    ];
    for (const f of trackFields) {
      if (!existingIdentity[f] && cleanData[f]) fieldsUpdated.push(f);
    }

    // One checked read supplies the identity, existing price, date and field inventory.
    const { discovery_url: _du, discovery_source: _ds, source: _src, listing_source: _ls, ...updateAll } = cleanData;
    const updateData = fillOnlyIdentity(updateAll, existingIdentity);
    if (existingIdentity.sale_price != null) delete updateData.sale_price;
    if (existingIdentity.sale_date != null) delete updateData.sale_date;
    const clash = await updateCurrentVehicle(existingId, updateData, (data) => supabase.from("vehicles").update(data)
      .eq("id", existingId).is("deleted_at", null).is("merged_into_vehicle_id", null)
      .or(CURRENT_STATUS).select("id").maybeSingle<{ id: string }>());
    if (clash) vinHeldBy = await deletedVinHolder(supabase, clash, String(updateData.vin));
    vehicleId = existingId;
  } else {
    const { result: { data: inserted, error: insertErr }, heldBy } = await writeWithoutHeldVin(supabase, { ...cleanData, status: "active" },
      (row) => supabase.from("vehicles").insert(row).select("id").maybeSingle());
    vinHeldBy = heldBy;

    if (insertErr) throw new Error(`Vehicle insert failed: ${insertErr.message} (${insertErr.code})`);
    if (!inserted?.id) throw new Error("Vehicle insert returned no ID");
    vehicleId = inserted.id;
    isNew = true;
  }

  if (vinHeldBy) {
    await reportHeldVin(supabase, { url: vehicle.url, raised_by: "extract-barrett-jackson", vin: String(cleanData.vin), heldBy: vinHeldBy, vehicle_id: vehicleId });
  }

  // Fire-and-forget observation write
  {
    const obsFields: Record<string, any> = {};
    const obsSkip = new Set(["discovery_url", "discovery_source", "source", "listing_source", "profile_origin", "status", "is_public", "origin_metadata", "extractor_version", "image_urls"]);
    for (const [k, v] of Object.entries(cleanData)) {
      if (v != null && !obsSkip.has(k)) obsFields[k] = v;
    }
    writeObservation(supabase, { writer: "extract-barrett-jackson",
      vehicleId,
      source: { platform: "barrett-jackson", url: vehicle.url || "", trustScore: 0.75 },
      fields: obsFields,
      observationKind: vehicle.sale_price ? "sale_result" : "listing",
      extractionMethod: "html_parse",
      ...heldVinObservation(vinHeldBy ? String(cleanData.vin) : null),
    }).catch((e: any) => console.warn(`[BJ] observationWriter error for ${vehicleId}: ${e?.message}`));
  }

  // Save images (non-fatal)
  await saveGallery(
    vehicle.image_urls, isNew,
    (urls, limit) => supabase.from("vehicle_images").select("image_url")
      .eq("vehicle_id", vehicleId).in("image_url", urls).limit(limit),
    async (imgUrl, position) => {
      mustWrite("vehicle_images insert", await supabase.from("vehicle_images").insert({
        vehicle_id: vehicleId,
        image_url: imgUrl,
        source: "external_import",
        source_url: imgUrl,
        is_external: true,
        position,
      }));
    },
    (e) => console.warn(`[BJ] Image save failed (non-fatal): ${e instanceof Error ? e.message : String(e)}`),
  );

  // The source episode owns the preview. Report failed writes even when vehicle data landed.
  let auctionFailed = false;
  try {
    const { data: liveRow, error: episodeError } = await supabase
      .from("vehicle_events")
      .select("id, metadata, sold_at, ended_at")
      .eq("vehicle_id", vehicleId)
      .eq("source_platform", "barrettjackson")
      // Any spelling of the same lot (www./non-www., http/https, trailing slash) is the same listing.
      .in("source_url", listingUrlSpellings(vehicle.url))
      .order("created_at", { ascending: true })
      .limit(1)
      .maybeSingle();
    if (episodeError) throw new Error("Cannot establish a vehicle episode for this lot");
    const existingListing = liveRow as { id: string; metadata: Record<string, unknown> | null; sold_at: string | null; ended_at: string | null } | null;

    const episode = {
      vehicle_id: vehicleId,
      source_platform: "barrettjackson",
      source_listing_id: null,
      event_type: "auction",
      source_url: canonicalListingUrl(vehicle.url),
      event_status: episodeStatus(vehicle.status),
      final_price: vehicle.sale_price || null,
      sold_at: episodeSoldAt(vehicle.status, vehicle.event_date),
      metadata: {
        lot_number: vehicle.lot_number,
        auction_name: vehicle.auction_name,
        event_date: vehicle.event_date,
        extraction_method: vehicle.extraction_method,
        extractor_version: EXTRACTOR_VERSION,
      },
    };

    if (!existingListing) {
      mustWrite('vehicle_events insert', await supabase.from("vehicle_events").insert(episode));
    } else if (statesResult(vehicle.status)) {
      // A lot first read before its sale kept that read for good: its episode was inserted once and never updated.
      // A read that states the result now updates it (dates fill-only, metadata merged; see vehicleEventWrite.ts).
      const { patch } = patchForLiveRow(existingListing, episode);
      delete patch.vehicle_id; delete patch.source_platform; delete patch.source_listing_id; delete patch.source_url; delete patch.event_type;
      (patch.metadata as Record<string, unknown>).lot_number =
        vehicle.lot_number ?? docketLotNumber(existingListing.metadata?.lot_number as string | null | undefined);
      if (!patch.final_price) delete patch.final_price;
      mustWrite('vehicle_events update', await (supabase.from("vehicle_events") as any).update(patch).eq("id", existingListing.id));
    }
  } catch (e) {
    auctionFailed = true;
    console.warn(`[BJ] External listing insert failed (non-fatal): ${e instanceof Error ? e.message : String(e)}`);
  }

  // A docket entry already has an episode. Only a house result needs a result row.
  const reading = auctionReading(vehicle.status, vehicle.sale_price, vehicle.event_date);
  if (!reading) return { vehicleId, isNew, fieldsUpdated, qualityScore: gate.score, auctionFailed };
  try {
    // Use the sold lot's run day from the docket. Without it the row's
    // auction_end_date was left null and later filled with the ingest date, so 13.7k Barrett-Jackson
    // sales read as 2026 in comps (fixed 2026-10-22, backup public.bak_r5_bj_sale_dates).
    const { data: existingEvent, error: lookupError } = await supabase
      .from("auction_events")
      .select("id, outcome, auction_end_date")
      .eq("vehicle_id", vehicleId)
      .eq("source", "barrett-jackson")
      // Match on the canonical URL: an exact source_url match missed www./non-www. spellings of the
      // same lot and inserted ~10.4k twin rows (marked duplicate_of in 20261028120900, 2026-10-25).
      .eq("canonical_listing_url", canonicalListingUrl(vehicle.url))
      .is("duplicate_of", null)
      .maybeSingle();
    if (lookupError) throw new Error("Cannot establish a unique auction for this lot");

    if (!existingEvent) {
      mustWrite('auction_events insert', await supabase.from("auction_events").insert({
        vehicle_id: vehicleId,
        source: "barrett-jackson",
        source_url: canonicalListingUrl(vehicle.url),
        ...reading,
        lot_number: docketLotNumber(vehicle.lot_number),
      }));
    } else if (existingEvent.outcome !== reading.outcome) {
      // A disagreement belongs in review. Never replace another result in place.
      throw new Error("The new auction result differs from the retained one");
    } else if (existingEvent.outcome === "sold" && reading.auction_end_date &&
        existingEvent.auction_end_date?.slice(0, 10) !== reading.auction_end_date.slice(0, 10)) {
      mustWrite('auction_events end date', await supabase.from("auction_events")
        .update({ auction_end_date: reading.auction_end_date }).eq("id", existingEvent.id).eq("outcome", "sold"));
    }
  } catch (e) {
    auctionFailed = true;
    console.warn(`[BJ] Auction event write failed (non-fatal): ${e instanceof Error ? e.message : String(e)}`);
  }

  return { vehicleId, isNew, fieldsUpdated, qualityScore: gate.score, auctionFailed };
}

/** Same normalization as SQL public.canonical_listing_url(): lowercase, https, no www., no query/fragment, no trailing slash. */
export function canonicalListingUrl(u: string): string {
  return u.trim().toLowerCase().split("#")[0].split("?")[0]
    .replace(/^https?:\/\/(www\.)?/, "https://").replace(/\/+$/, "");
}

/** The spellings of one listing URL that canonicalListingUrl() folds together, for exact-match lookups. */
export function listingUrlSpellings(u: string): string[] {
  const rest = canonicalListingUrl(u).replace(/^https:\/\//, "");
  const out = new Set<string>([u]);
  for (const scheme of ["https://", "http://"]) for (const www of ["", "www."]) for (const slash of ["", "/"]) out.add(scheme + www + rest + slash);
  return [...out];
}

// ─── Main handler ───────────────────────────────────────────────────────────

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      projectSecretKey() ?? "",
    );

    const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};
    const action = body.action || "extract";
    const url = body.url as string | undefined;

    // ── Single URL extraction ─────────────────────────────────────────────
    if (action === "extract" && url) {
      if (!url.includes("barrett-jackson.com")) {
        return okJson({ success: false, error: "Not a Barrett-Jackson URL" }, 400);
      }

      console.log(`[BJ] Extracting: ${url}`);

      let vehicle: BJVehicle;
      try {
        vehicle = await fetchAndParse(url, { retainedFirst: body.retained_first === true, noFirecrawl: body.no_firecrawl === true, noFetch: body.no_fetch === true });
      } catch (e: any) {
        if (e.message === "PAGE_NOT_FOUND") {
          return okJson({ success: false, error: "Page not found (removed by Barrett-Jackson)" }, 410);
        }
        if (e.message === "NO_USABLE_CAPTURE") return okJson({ success: false, error: "no_usable_capture" }, 422);
        if (e.message === "NO_RETAINED_CAPTURE") return okJson({ success: false, error: "no_retained_capture" }, 422);
        throw e;
      }

      if (!vehicle.year && !vehicle.make) {
        return okJson({ success: false, error: "Could not parse vehicle data from page" }, 422);
      }

      console.log(
        `[BJ] Parsed: ${vehicle.year} ${vehicle.make} ${vehicle.model}, ` +
          `vin=${vehicle.vin}, price=$${vehicle.sale_price}, mileage=${vehicle.mileage}, ` +
          `${vehicle.image_urls.length} images, method=${vehicle.extraction_method}`,
      );

      let saved: Awaited<ReturnType<typeof saveVehicle>>;
      try {
        // body.vehicle_id: the vehicle this lot belongs to (a re-land of an auction result with no episode); it wins over
        // the URL lookup and must exist.
        saved = await saveVehicle(supabase, vehicle, forcedVehicleId(body));
      } catch (e) {
        if (e instanceof IdentityRefused) return okJson({ success: false, refused: "different_car", revision: e.revision }, 409);
        if (e instanceof InactiveVehicle) return okJson({
          success: false, refused: "inactive_vehicle",
          revision: { ...REVISION_DIFFERENT_CAR, vehicle_id: e.vehicleId, incoming_url: vehicle.url, detail: e.message },
        }, 409);
        if (e instanceof ForcedVehicleMissing) return okJson({ success: false, error: "forced_vehicle_missing", vehicle_id: e.vehicleId }, 404);
        throw e;
      }
      const { vehicleId, isNew, fieldsUpdated, qualityScore } = saved;

      // Update queue entry if exists
      try {
        mustWrite('import_queue update', await supabase
          .from("import_queue")
          .update({ status: "complete", vehicle_id: vehicleId, error_message: null })
          .eq("listing_url", url));
      } catch (e) {
        console.warn(`[BJ] Queue update failed (non-fatal): ${e instanceof Error ? e.message : String(e)}`);
      }

      return okJson({
        success: true,
        vehicle_id: vehicleId,
        is_new: isNew,
        capture_source: lastCaptureSource,
        quality_score: qualityScore,
        extraction_method: vehicle.extraction_method,
        fields_updated: fieldsUpdated,
        vehicle: {
          year: vehicle.year,
          make: vehicle.make,
          model: vehicle.model,
          series_code: vehicle.series_code,
          trim_package: vehicle.trim_package,
          body_style_facet: vehicle.body_style_facet,
          vin: vehicle.vin,
          mileage: vehicle.mileage,
          sale_price: vehicle.sale_price,
          description: vehicle.description ? `${vehicle.description.length} chars` : null,
          images: vehicle.image_urls.length,
          auction: vehicle.auction_name,
          status: vehicle.status,
        },
      });
    }

    // ── Batch from queue ──────────────────────────────────────────────────
    if (action === "batch_from_queue") {
      const rawLimit = Number(body.limit);
      const limit = Math.min(
        Number.isFinite(rawLimit) && rawLimit > 0 ? Math.floor(rawLimit) : 10,
        50,
      );

      const { data: items, error: claimErr } = await supabase
        .from("import_queue")
        .select("id, listing_url")
        .eq("status", "pending")
        .like("listing_url", "%barrett-jackson.com%")
        .order("created_at", { ascending: true })
        .limit(limit);

      if (claimErr) throw claimErr;
      if (!items?.length) {
        return okJson({ success: true, message: "No BJ items in queue", processed: 0 });
      }

      const ids = items.map((i: { id: string }) => i.id);
      mustWrite('import_queue update', await supabase
        .from("import_queue")
        .update({ status: "processing", locked_at: new Date().toISOString() })
        .in("id", ids));

      const results = {
        total: items.length,
        success: 0,
        failed: 0,
        created: 0,
        updated: 0,
        rejected: 0,
        errors: [] as string[],
      };

      for (const item of items) {
        try {
          const vehicle = await fetchAndParse(item.listing_url);

          if (!vehicle.year && !vehicle.make) {
            mustWrite('import_queue update', await supabase
              .from("import_queue")
              .update({ status: "failed", error_message: "Could not parse vehicle data", attempts: 1 })
              .eq("id", item.id));
            results.failed++;
            continue;
          }

          const { vehicleId, isNew } = await saveVehicle(supabase, vehicle);

          mustWrite('import_queue update', await supabase
            .from("import_queue")
            .update({ status: "complete", vehicle_id: vehicleId, error_message: null })
            .eq("id", item.id));

          results.success++;
          if (isNew) results.created++;
          else results.updated++;

          // Delay between Firecrawl calls to avoid rate limiting
          await new Promise((r) => setTimeout(r, 1000));
        } catch (err: unknown) {
          const msg = err instanceof Error ? err.message : String(err);
          const isRefused = err instanceof IdentityRefused || err instanceof InactiveVehicle;
          const isRejected = msg.includes("Quality gate rejected");
          const isRemoved = msg === "PAGE_NOT_FOUND";

          if (isRejected) results.rejected++;
          else results.failed++;

          if (results.errors.length < 5) {
            results.errors.push(`${item.listing_url}: ${msg.slice(0, 120)}`);
          }

          softWrite('import_queue update', await supabase
            .from("import_queue")
            .update({
              // Preserve the matched id for review. A retired target also needs a relink.
              status: isRemoved ? "skipped" : isRefused ? "pending_review" : "failed",
              error_message: (isRemoved ? "Page removed/404" : isRefused ? `identity_match: ${msg}; next action: relink vehicle ${(err as IdentityRefused).vehicleId}` : msg).slice(0, 500),
            })
            .eq("id", item.id));
        }
      }

      return okJson(results); // success is the number of items saved.
    }

    // ── Re-enrich existing vehicles (concurrent) ──────────────────────────
    if (action === "re_enrich") {
      const rawLimit = Number(body.limit);
      const limit = Math.min(
        Number.isFinite(rawLimit) && rawLimit > 0 ? Math.floor(rawLimit) : 15,
        100,
      );
      const concurrency = Math.min(Number(body.concurrency) || 3, 10);

      // Find BJ vehicles missing key fields (skip non-vehicle items like stagecoaches, buggies)
      const { data: candidates, error: candErr } = await supabase
        .from("vehicles")
        .select("id, discovery_url")
        .eq("discovery_source", "barrett-jackson")
        .is("deleted_at", null).is("merged_into_vehicle_id", null).or(CURRENT_STATUS)
        .or("description.is.null,sale_price.is.null")
        .not("discovery_url", "is", null)
        .gte("year", 1885)
        .order("updated_at", { ascending: true })
        .limit(limit);

      if (candErr) throw new Error(`Query error: ${candErr.message}`);
      if (!candidates?.length) {
        return okJson({ success: true, message: "No BJ candidates to enrich", processed: 0 });
      }

      const results = {
        total: candidates.length,
        success: 0,
        failed: 0,
        fields_added: 0,
        field_counts: {} as Record<string, number>,
        errors: [] as string[],
      };

      async function processOne(cand: { id: string; discovery_url: string }) {
        try {
          const vehicle = await fetchAndParse(cand.discovery_url);

          if (!vehicle.year && !vehicle.make) {
            results.failed++;
            return;
          }

          // Pass candidate ID to update the correct vehicle (avoids duplicate URL mismatch)
          const { fieldsUpdated } = await saveVehicle(supabase, vehicle, cand.id);

          results.success++;
          results.fields_added += fieldsUpdated.length;
          for (const f of fieldsUpdated) {
            results.field_counts[f] = (results.field_counts[f] || 0) + 1;
          }
        } catch (err: unknown) {
          const msg = err instanceof Error ? err.message : String(err);
          results.failed++;
          if (results.errors.length < 5) results.errors.push(`${cand.discovery_url}: ${msg.slice(0, 100)}`);
        }
      }

      for (let i = 0; i < candidates.length; i += concurrency) {
        const chunk = candidates.slice(i, i + concurrency);
        await Promise.all(chunk.map(processOne));
      }

      return okJson(results); // success is the number of items saved.
    }

    // ── Stats ─────────────────────────────────────────────────────────────
    // ── Catalog enumeration, stage 1 (owner decision 2026-10-16): read the listed catalog pages, politely ──────────────────
    // Our identified agent, one request every 3 s, each capture retained as a snapshot, stops on the first sign of blocking.
    if (action === "catalog_probe") {
      const urls: string[] = (Array.isArray(body.urls) ? body.urls : []).filter((u: unknown) => typeof u === "string").slice(0, 20);
      const out = await readCatalogPages(urls);
      return okJson({ success: true, requested: urls.length, ...out });
    }

    // ── Docket and results from the docket page's own JSON (docketApi.ts; owner decision 2026-10-16, read politely) ────
    // docket_events: the house's event list (/api/non-past-events) → one docket row per event in bj_docket_sync_state;
    //   an event that ended more than a day ago gets a results row and its docket row retires.
    // docket_sync: the most overdue active row (or body.slug/body.mode): up to body.pages pages of body.size lots,
    //   each lot written by saveVehicle (the normal path). Our identified agent, 3 s between requests, every response
    //   retained as a snapshot; stops on the first 403/429/challenge.
    if (action === "docket_events") {
      const r = await archiveFetch(`${BJ_ORIGIN}/api/non-past-events`, { platform: "barrett-jackson", useFirecrawl: false, skipCache: true,
        callerName: "extract-barrett-jackson-docket", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
      let events: { slug: string; name: string | null; start: string | null; end: string | null; type: string | null }[] = [];
      try {
        const j = JSON.parse(r.html ?? "");
        const arr = Array.isArray(j) ? j : Array.isArray(j?.data) ? j.data : [];
        events = arr.map((e: { attributes?: Record<string, unknown> }) => ({
          slug: String(e?.attributes?.slug ?? ""), name: (e?.attributes?.name as string) ?? null,
          start: (e?.attributes?.start_date as string) ?? null, end: (e?.attributes?.end_date as string) ?? null,
          type: (e?.attributes?.event_type as string) ?? null,
        })).filter((e: { slug: string }) => /^[a-z0-9-]+$/.test(e.slug));
      } catch { /* not JSON */ }
      if (!events.length) return okJson({ success: false, status: r.statusCode, error: r.error ?? "no events parsed" }, 502);
      const rows = events.map((e) => ({ slug: e.slug, mode: "docket", event_name: e.name, event_start: e.start, event_end: e.end, event_type: e.type }));
      mustWrite("bj_docket_sync_state upsert", await supabase.from("bj_docket_sync_state")
        .upsert(rows, { onConflict: "slug,mode", ignoreDuplicates: false }));
      // Ended events: results row on, docket row off.
      const yesterday = new Date(Date.now() - 86_400_000).toISOString().slice(0, 10);
      const { data: ended } = await supabase.from("bj_docket_sync_state").select("slug, event_name, event_start, event_end, event_type")
        .eq("mode", "docket").eq("active", true).lt("event_end", yesterday);
      for (const e of (ended ?? []) as { slug: string; event_name: string | null; event_start: string | null; event_end: string | null; event_type: string | null }[]) {
        mustWrite("bj_docket_sync_state results row", await supabase.from("bj_docket_sync_state")
          .upsert({ slug: e.slug, mode: "results", event_name: e.event_name, event_start: e.event_start, event_end: e.event_end, event_type: e.event_type, active: true }, { onConflict: "slug,mode", ignoreDuplicates: true }));
        mustWrite("bj_docket_sync_state retire docket", await supabase.from("bj_docket_sync_state").update({ active: false }).eq("slug", e.slug).eq("mode", "docket"));
      }
      return okJson({ success: true, events, results_opened: (ended ?? []).length });
    }

    if (action === "docket_sync") {
      const pages = Math.min(Math.max(Number(body.pages) || 1, 1), 4);
      const size = Math.min(Math.max(Number(body.size) || 25, 5), 50);
      let q = supabase.from("bj_docket_sync_state").select("slug, mode, next_page, page_count, total, cycles").eq("active", true);
      if (typeof body.slug === "string") q = q.eq("slug", body.slug);
      if (body.mode === "docket" || body.mode === "results") q = q.eq("mode", body.mode);
      const { data: st, error: stErr } = await q.order("last_run_at", { ascending: true, nullsFirst: true }).limit(1).maybeSingle();
      if (stErr) throw new Error(`bj_docket_sync_state read: ${stErr.message}`);
      if (!st) return okJson({ success: true, message: "no active docket rows" });
      const row = st as { slug: string; mode: DocketMode; next_page: number; page_count: number | null; total: number | null; cycles: number };
      const res = { slug: row.slug, mode: row.mode, pages: [] as { page: number; status: number | null; lots: number }[],
        created: 0, updated: 0, sold: 0, not_sold: 0, upcoming: 0, withdrawn: 0, auction_failed: 0, rejected: 0, refused: 0, failed: 0,
        total: row.total, page_count: row.page_count, next_page: row.next_page, cycle_done: false, stopped: null as string | null, errors: [] as string[] };
      let page = row.next_page || 1;
      for (let i = 0; i < pages; i++) {
        if (i > 0) await new Promise((r) => setTimeout(r, 3000));
        const apiUrl = docketApiUrl(row.mode, row.slug, page, size);
        const r = await archiveFetch(apiUrl, { platform: "barrett-jackson", useFirecrawl: false, skipCache: true,
          callerName: "extract-barrett-jackson-docket", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
        const parsed = parseDocketPage(r.html);
        res.pages.push({ page, status: r.statusCode, lots: parsed?.lots.length ?? 0 });
        if (!parsed) { res.stopped = `unreadable page ${page}: HTTP ${r.statusCode ?? "?"} ${r.error ?? ""}`.trim(); break; }
        res.total = parsed.total; res.page_count = parsed.pageCount;
        for (const a of parsed.lots) {
          const url = docketLotUrl(a);
          if (!url) { res.failed++; continue; }
          const v = lotToVehicle(a, row.mode, url);
          if (!v.year && !v.make) { res.failed++; continue; }
          const k = v.status === "Sold" ? "sold" : v.status === "Not Sold" ? "not_sold" : v.status === "Withdrawn" ? "withdrawn" : "upcoming";
          res[k]++;
          try {
            const out = await saveVehicle(supabase, v);
            if (out.isNew) res.created++; else res.updated++;
            if (out.auctionFailed) res.auction_failed++;
          } catch (e) {
            const msg = e instanceof Error ? e.message : String(e);
            if (e instanceof IdentityRefused || e instanceof InactiveVehicle) res.refused++;
            else if (msg.includes("Quality gate rejected")) res.rejected++;
            else res.failed++;
            if (res.errors.length < 6) res.errors.push(`${url.slice(-70)}: ${msg.slice(0, 140)}`);
          }
        }
        page++;
        if (!parsed.pageCount || page > parsed.pageCount) { page = 1; res.cycle_done = true; break; }
      }
      res.next_page = page;
      const finishedResults = res.cycle_done && row.mode === "results";
      mustWrite("bj_docket_sync_state update", await supabase.from("bj_docket_sync_state").update({
        next_page: page, page_count: res.page_count, total: res.total, last_run_at: new Date().toISOString(),
        last_result: res, cycles: row.cycles + (res.cycle_done ? 1 : 0),
        ...(res.cycle_done ? { cycle_completed_at: new Date().toISOString() } : {}),
        // A finished event's results are read twice (late corrections), then the row retires.
        ...(finishedResults && row.cycles + 1 >= 2 ? { active: false } : {}),
      }).eq("slug", row.slug).eq("mode", row.mode));
      return okJson({ success: !res.stopped && res.auction_failed === 0, ...res });
    }

    if (action === "stats") {
      const { data: stats } = await supabase.rpc("execute_sql", {
        query: `
          SELECT
            count(*) FILTER (WHERE status = 'pending') as pending,
            count(*) FILTER (WHERE status = 'complete') as complete,
            count(*) FILTER (WHERE status = 'failed') as failed,
            count(*) FILTER (WHERE status = 'processing') as processing,
            count(*) FILTER (WHERE status = 'skipped') as skipped
          FROM import_queue
          WHERE listing_url LIKE '%barrett-jackson.com%'
        `,
      });

      // Also get vehicle data quality stats
      const { data: quality } = await supabase.rpc("execute_sql", {
        query: `
          SELECT
            count(*) as total_vehicles,
            count(description) as with_description,
            count(sale_price) as with_price,
            count(mileage) as with_mileage,
            count(vin) as with_vin,
            round(100.0 * count(description) / NULLIF(count(*), 0), 1) as desc_pct,
            round(100.0 * count(sale_price) / NULLIF(count(*), 0), 1) as price_pct
          FROM vehicles
          WHERE discovery_source = 'barrett-jackson'
        `,
      });

      return okJson({
        success: true,
        extractor_version: EXTRACTOR_VERSION,
        queue: Array.isArray(stats) ? stats[0] : {},
        quality: Array.isArray(quality) ? quality[0] : {},
      });
    }

    return okJson(
      { success: false, error: "Provide url or action (extract, batch_from_queue, re_enrich, stats)" },
      400,
    );
  } catch (e: unknown) {
    const msg = e instanceof Error ? e.message : (typeof e === "object" && e !== null ? JSON.stringify(e) : String(e));
    console.error("[BJ] Error:", msg);
    return new Response(JSON.stringify({ success: false, error: msg }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
