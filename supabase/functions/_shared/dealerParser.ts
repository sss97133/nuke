import { parse } from "https://esm.sh/parse5@7.3.0";

export const DEALER_PARSER = "dealer_microdata_v2";
export const DEALERS = {
  gr_auto_gallery: { host: "www.grautogallery.com", slug: "gr-auto-gallery", event: "GR Auto Gallery", stock: /^[a-z]{1,3}\d{3,5}(?:-[a-z0-9]+)?$/ },
  streetside_classics: { host: "www.streetsideclassics.com", slug: "streetside-classics", event: "Streetside Classics", stock: /^\d+-[a-z]{2,4}$/ },
} as const;
export type DealerPlatform = keyof typeof DEALERS;

/**
 * Dealers onboarded by registry rows rather than code: a listing_feeds row with
 * search_criteria.fetch_strategy = "dealer_schema_org" names the host, the
 * detail-page pattern (group 1 = listing key), the observation source and the
 * event label. Their pages are read through the publisher's own schema.org
 * Vehicle/Car JSON-LD or microdata (SCHEMA_ORG_DEALER_PARSER).
 */
export const SCHEMA_ORG_DEALER_PARSER = "dealer_schema_org_v1";
export const SCHEMA_ORG_DEALER_STRATEGY = "dealer_schema_org";
export interface SchemaOrgDealer { platform: string; host: string; slug: string; event: string; pattern: RegExp }
const SCHEMA_ORG_DEALERS = new Map<string, SchemaOrgDealer>();
/** Feed row -> dealer registry entry, or null when the row cannot establish one. */
export function schemaOrgDealerFromFeed(row: { source_slug?: string; display_name?: string; search_criteria?: any }): SchemaOrgDealer | null {
  const c = row?.search_criteria ?? {};
  if (c.fetch_strategy !== SCHEMA_ORG_DEALER_STRATEGY || !row.source_slug || isFixedDealer(row.source_slug)) return null;
  const host = String(c.host ?? "").toLowerCase();
  if (!/^[a-z0-9.-]+\.[a-z]{2,}$/.test(host) || typeof c.listing_url_regex !== "string" || typeof c.observation_source_slug !== "string") return null;
  try {
    const pattern = new RegExp(c.listing_url_regex, "i");
    if (!/\((?!\?)/.test(c.listing_url_regex)) return null;   // a capture group is required: it is the listing key
    return { platform: row.source_slug, host, slug: c.observation_source_slug, event: String(c.event_name || row.display_name || host), pattern };
  } catch { return null; }
}
export function registerSchemaOrgDealers(rows: any[]): number {
  SCHEMA_ORG_DEALERS.clear();
  for (const row of rows ?? []) { const d = schemaOrgDealerFromFeed(row); if (d) SCHEMA_ORG_DEALERS.set(d.platform, d); }
  return SCHEMA_ORG_DEALERS.size;
}
let registryLoadedAt = 0;
/** Load registered schema.org dealers once per isolate per five minutes. A failed read leaves the last good set. */
export async function loadSchemaOrgDealers(db: any): Promise<void> {
  if (Date.now() - registryLoadedAt < 300_000) return;
  const { data, error } = await db.from("listing_feeds").select("source_slug,display_name,search_criteria")
    .eq("search_criteria->>fetch_strategy", SCHEMA_ORG_DEALER_STRATEGY).limit(10000);
  if (error) return;
  registerSchemaOrgDealers(data ?? []);
  registryLoadedAt = Date.now();
}
/** Native dealer of either kind: fixed adapters or registered schema.org dealers. */
export function isNativeDealer(platform: string): boolean { return isFixedDealer(platform) || SCHEMA_ORG_DEALERS.has(platform); }
/** The source slug, event label and parser a native dealer's rows carry. */
export function dealerConfig(platform: string): { slug: string; event: string; parser: string } | null {
  if (isFixedDealer(platform)) return { slug: DEALERS[platform].slug, event: DEALERS[platform].event, parser: DEALER_PARSER };
  const d = SCHEMA_ORG_DEALERS.get(platform);
  return d ? { slug: d.slug, event: d.event, parser: SCHEMA_ORG_DEALER_PARSER } : null;
}
export function dealerHost(url: string): string | null {
  try {
    const host = new URL(url).hostname.replace(/^www\./, "");
    const fixed = (Object.keys(DEALERS) as DealerPlatform[]).find(k => host === DEALERS[k].host.replace(/^www\./, ""));
    if (fixed) return fixed;
    for (const cfg of SCHEMA_ORG_DEALERS.values()) if (host === cfg.host.replace(/^www\./, "")) return cfg.platform;
    return null;
  } catch { return null; }
}
const isFixedDealer = (platform: string): platform is DealerPlatform => Object.hasOwn(DEALERS, platform);
export function dealerListing(url: string): { platform: string; stock_id: string; url: string } | null {
  try {
    const u = new URL(url);
    if (u.protocol !== "https:" || u.username || u.password || u.port || u.hash) return null;
    const platform = dealerHost(url);
    if (!platform) return null;
    if (!isFixedDealer(platform)) {
      // Registered schema.org dealer: its feed row declares the detail-page pattern; group 1 is the listing key.
      const cfg = SCHEMA_ORG_DEALERS.get(platform)!, canonical = `https://${cfg.host}${u.pathname}${u.search}`;
      const m = cfg.pattern.exec(canonical);
      return m && m[1] ? { platform, stock_id: m[1], url: canonical } : null;
    }
    if (u.search) return null;
    const m = u.pathname.match(/^\/vehicles\/([^/]+)\/([a-z0-9-]+)\/?$/);
    if (!m || !DEALERS[platform].stock.test(m[1])) return null;
    return { platform, stock_id: m[1], url: `https://${DEALERS[platform].host}/vehicles/${m[1]}/${m[2]}` };
  } catch { return null; }
}
const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const inert = (n: any) => ["script", "style", "template", "svg", "noscript"].includes(n.tagName);
const text = (n: any): string => inert(n) ? "" : String(n.value ?? (n.childNodes ?? []).map(text).join(" ")).replace(/\s+/g, " ").trim();
const unique = (values: string[] = []) => [...new Set(values.map(v => v.trim()).filter(Boolean))];
const one = (values: string[] = []): string | null => unique(values).length === 1 ? unique(values)[0] : null;
const stockKey = (v: string) => v.replace(/[^a-z0-9]/gi, "").toLowerCase();

/** Native publisher assertions, not factory facts or physical-vehicle verification. */
export function parseDealerListing(html: string, sourceUrl: string): DealerFields {
  const listing = dealerListing(sourceUrl);
  if (!listing || new TextEncoder().encode(html).byteLength > 4_194_304) throw Error("dealer_document_invalid");
  if (!isFixedDealer(listing.platform)) return parseSchemaOrgVehicle(html, listing);
  if (new TextEncoder().encode(html).byteLength > 2_097_152) throw Error("dealer_document_invalid");
  const doc = parse(html), cars: any[] = [];
  const find = (n: any) => {
    if (inert(n)) return;
    if (attr(n, "itemscope") !== undefined && /^https?:\/\/schema\.org\/Car$/.test(attr(n, "itemtype") ?? "")) cars.push(n);
    for (const c of n.childNodes ?? []) find(c);
  };
  find(doc);
  if (cars.length !== 1) throw Error("dealer_principal_not_established");
  const props: Record<string, string[]> = {}, labels: Record<string, string[]> = {}; let priceText: string | null = null; const cashTexts: string[] = [];
  const walk = (n: any, inOffer = false) => {
    if (inert(n)) return;
    const offer = inOffer || (/^https?:\/\/schema[.]org\/Offer$/.test(attr(n, "itemtype") ?? "") && attr(n, "itemprop") === "offers");
    const prop = attr(n, "itemprop");
    if (prop) (props[prop] ??= []).push(attr(n, "content") ?? attr(n, "href") ?? attr(n, "src") ?? text(n));
    if ((attr(n, "class") ?? "").split(/\s+/).includes("ag-price")) priceText = text(n);
    if (offer && (attr(n, "class") ?? "").split(/\s+/).includes("price")) cashTexts.push(text(n));
    if (["dt", "th"].includes(n.tagName)) {
      const siblings = n.parentNode?.childNodes ?? [], index = siblings.indexOf(n);
      const value = siblings.slice(index + 1).find((v: any) => ["dd", "td", "dt", "th"].includes(v.tagName));
      if (["dd", "td"].includes(value?.tagName)) (labels[text(n).toLowerCase().replace(/[^a-z]/g, "")] ??= []).push(text(value));
    }
    for (const c of n.childNodes ?? []) walk(c, offer);
  };
  walk(cars[0]);
  const year = Number(one(props.productionDate)), make = one(props.manufacturer), model = one(props.model);
  const stocks = unique([...(props.sku ?? []), ...(labels.stock ?? [])]);
  if (!stocks.length || stocks.some(s => stockKey(s) !== stockKey(listing.stock_id))) throw Error("dealer_stock_identity_conflict");
  if (!Number.isInteger(year) || year < 1886 || year > new Date().getUTCFullYear() + 2 || !make || !model) throw Error("dealer_identity_incomplete");
  const sourceAvailability = unique(props.availability);
  if (listing.platform === "streetside_classics" && (sourceAvailability.length !== 1 || !/^https?:\/\/schema\.org\/InStock$/.test(sourceAvailability[0]))) throw Error("dealer_not_explicitly_in_stock");
  if (listing.platform === "gr_auto_gallery" && (!priceText || /\bsold\b|\bpending\b/i.test(priceText))) throw Error("dealer_live_offer_not_established");
  const sourcePrice = one(props.price), currency = one(props.priceCurrency);
  let price = currency === "USD" && sourcePrice && /^\d+(?:\.\d{1,2})?$/.test(sourcePrice) && Number.isFinite(Number(sourcePrice)) && Number(sourcePrice) > 0 ? Number(sourcePrice) : null;
  const cashText = one(cashTexts);
  // Streetside publishes dot-grouped metadata ("16.995"). Accept a grouped
  // amount only when the same stock's explicit USD cash display corroborates
  // every digit. Monthly payments and conflicting presentations stay unknown.
  if (price === null && currency === "USD" && sourcePrice && /^\d{1,3}(?:\.\d{3})+$/.test(sourcePrice)
    && cashText && /^\$\s*\d{1,3}(?:,\d{3})+(?:\.00)?$/.test(cashText)) {
    const visible = cashText.replace(/[^0-9.]/g, "");
    const grouped = sourcePrice.replaceAll(".", "");
    if (Number(visible) === Number(grouped) && Number.isSafeInteger(Number(grouped))) price = Number(grouped);
  }
  const urls = unique(props.url);
  if (urls.some(u => dealerListing(u)?.url !== listing.url)) throw Error("dealer_offer_identity_conflict");
  const images = unique(props.image).filter(u => { try { const v = new URL(u); return v.protocol === "https:" && v.hostname === "cdn.dealeraccelerate.com"; } catch { return false; } });
  return { ...listing, year, make, model, vin: one(labels.vin), description: one(props.description),
    price, price_currency: currency, source_price_text: priceText ?? cashText, source_price: sourcePrice,
    source_availability: sourceAvailability, availability: listing.platform === "streetside_classics" ? "in_stock" : "unknown",
    engine: one(labels.enginesize ?? labels.engine), transmission: one(labels.transmissiontype ?? labels.transmission),
    image_url: images[0] ?? null, image_urls: images, source_attributes: labels };
}

export interface DealerFields {
  platform: string; stock_id: string; url: string; year: number; make: string; model: string; vin: string | null;
  description: string | null; price: number | null; price_currency: string | null; source_price_text: string | null;
  source_price: string | null; source_availability: string[]; availability: string; engine: string | null;
  transmission: string | null; image_url: string | null; image_urls: string[]; source_attributes: Record<string, unknown>;
}

const VEHICLE_TYPES = /^(?:https?:\/\/schema\.org\/)?(?:Car|Vehicle|MotorVehicle|Motorcycle|BusOrCoach)$/;
const typesOf = (n: any): string[] => (Array.isArray(n?.["@type"]) ? n["@type"] : [n?.["@type"]]).filter((t: any) => typeof t === "string");
const str = (v: any): string | null => {
  if (v == null) return null;
  if (typeof v === "string" || typeof v === "number") { const t = String(v).replace(/\s+/g, " ").trim(); return t || null; }
  if (Array.isArray(v)) return v.length === 1 ? str(v[0]) : null;
  if (typeof v === "object") return str(v.name ?? v["@value"] ?? v.value);
  return null;
};
function jsonLdNodes(doc: any): any[] {
  const out: any[] = [];
  const add = (v: any) => {
    if (Array.isArray(v)) return v.forEach(add);
    if (!v || typeof v !== "object") return;
    out.push(v);
    if (Array.isArray(v["@graph"])) v["@graph"].forEach(add);
    if (v.itemListElement) add(v.itemListElement);
    if (v.item) add(v.item);
  };
  const find = (n: any) => {
    if (n.tagName === "script" && /ld\+json/i.test(attr(n, "type") ?? "")) {
      const raw = (n.childNodes ?? []).map((c: any) => c.value ?? "").join("");
      try { add(JSON.parse(raw)); } catch { /* a malformed block establishes nothing */ }
      return;
    }
    for (const c of n.childNodes ?? []) find(c);
  };
  find(doc);
  return out;
}
function microdataVehicles(doc: any): any[] {
  const out: any[] = [];
  const read = (scope: any) => {
    const node: Record<string, any> = { "@type": (attr(scope, "itemtype") ?? "").split("/").pop() };
    const walk = (n: any, top: boolean) => {
      if (inert(n)) return;
      const prop = attr(n, "itemprop");
      if (!top && prop) {
        const v = attr(n, "itemscope") !== undefined ? read(n) : (attr(n, "content") ?? attr(n, "href") ?? attr(n, "src") ?? text(n));
        node[prop] = node[prop] === undefined ? v : ([] as unknown[]).concat(node[prop], v);
        if (attr(n, "itemscope") !== undefined) return;
      }
      for (const c of n.childNodes ?? []) walk(c, false);
    };
    walk(scope, true);
    return node;
  };
  const find = (n: any) => {
    if (inert(n)) return;
    if (attr(n, "itemscope") !== undefined && attr(n, "itemprop") === undefined && VEHICLE_TYPES.test(attr(n, "itemtype") ?? "")) { out.push(read(n)); return; }
    for (const c of n.childNodes ?? []) find(c);
  };
  find(doc);
  return out;
}
const sameListing = (v: any, listingUrl: string): boolean => {
  const cand = [v?.url, v?.["@id"], v?.offers?.url, ...(Array.isArray(v?.offers) ? v.offers.map((o: any) => o?.url) : [])]
    .map(str).filter(Boolean) as string[];
  const norm = (u: string) => { try { const x = new URL(u, listingUrl); return (x.hostname.replace(/^www\./, "") + x.pathname.replace(/\/$/, "") + x.search).toLowerCase(); } catch { return ""; } };
  return cand.some(c => norm(c) === norm(listingUrl));
};

/**
 * The publisher's own schema.org vehicle assertions for one detail page.
 * Native publisher claims, not factory facts. Exactly one principal vehicle
 * must be established (by URL when the page carries several); identity needs
 * year, make and model; an explicitly sold or withdrawn offer is not a live listing.
 */
export function parseSchemaOrgVehicle(html: string, listing: { platform: string; stock_id: string; url: string }): DealerFields {
  const doc = parse(html);
  let vehicles = jsonLdNodes(doc).filter(n => typesOf(n).some(t => VEHICLE_TYPES.test(t)));
  if (!vehicles.length) vehicles = microdataVehicles(doc);
  if (vehicles.length > 1) {
    const own = vehicles.filter(v => sameListing(v, listing.url));
    vehicles = own.length ? own : vehicles;
    // Identical repeats (JSON-LD plus microdata of one car) collapse; distinct cars stay ambiguous.
    const keys = new Set(vehicles.map(v => JSON.stringify([str(v.vehicleIdentificationNumber), str(v.name), str(v.sku)])));
    if (keys.size === 1) vehicles = [vehicles[0]];
  }
  if (vehicles.length !== 1) throw Error("dealer_principal_not_established");
  const v = vehicles[0];
  const offers = (Array.isArray(v.offers) ? v.offers : v.offers ? [v.offers] : []).filter((o: any) => o && typeof o === "object");
  const yearText = str(v.vehicleModelDate) ?? str(v.modelDate) ?? str(v.productionDate) ?? str(v.releaseDate) ?? str(v.name)?.match(/^(?:19|20)\d{2}\b/)?.[0] ?? null;
  const year = Number(yearText?.match(/\b(1[89]\d{2}|20\d{2})\b/)?.[1]);
  const make = str(v.brand) ?? str(v.manufacturer), model = str(v.model);
  if (!Number.isInteger(year) || year < 1886 || year > new Date().getUTCFullYear() + 2 || !make || !model) throw Error("dealer_identity_incomplete");
  const availability = [...new Set(offers.map((o: any) => str(o.availability)).filter(Boolean) as string[])];
  if (availability.some(a => /(SoldOut|OutOfStock|Discontinued)$/i.test(a))) throw Error("dealer_live_offer_not_established");
  const prices = [...new Set(offers.map((o: any) => str(o.price) ?? str(o.priceSpecification?.price)).filter(Boolean) as string[])];
  const currencies = [...new Set(offers.map((o: any) => str(o.priceCurrency) ?? str(o.priceSpecification?.priceCurrency)).filter(Boolean) as string[])];
  const sourcePrice = prices.length === 1 ? prices[0] : null, currency = currencies.length === 1 && /^[A-Z]{3}$/.test(currencies[0]) ? currencies[0] : null;
  const amount = sourcePrice && /^\d+(?:\.\d{1,2})?$/.test(sourcePrice) ? Number(sourcePrice) : NaN;
  const price = currency && Number.isFinite(amount) && amount > 0 ? amount : null;
  const images = unique(([] as unknown[]).concat(v.image ?? []).map((i: any) => str(typeof i === "object" ? (i.contentUrl ?? i.url) : i) ?? "")
    .map(u => { try { const x = new URL(u, listing.url); return x.protocol === "https:" ? x.href : ""; } catch { return ""; } })).slice(0, 80);
  const vinText = str(v.vehicleIdentificationNumber);
  const vin = vinText && /^[A-HJ-NPR-Z0-9]{5,17}$/i.test(vinText) ? vinText.toUpperCase() : null;
  const mileage = v.mileageFromOdometer && typeof v.mileageFromOdometer === "object"
    ? { value: str(v.mileageFromOdometer.value), unit: str(v.mileageFromOdometer.unitCode) ?? str(v.mileageFromOdometer.unitText) }
    : str(v.mileageFromOdometer);
  const attributes = Object.fromEntries(Object.entries({
    name: str(v.name), stock_number: str(v.sku) ?? str(v.productID), mileage, color: str(v.color),
    interior_color: str(v.vehicleInteriorColor), body_type: str(v.bodyType), drive: str(v.driveWheelConfiguration),
    fuel: str(v.fuelType), condition: str(v.itemCondition), seller: str(offers[0]?.seller), trim: str(v.vehicleConfiguration),
  }).filter(([, val]) => val != null));
  return { ...listing, year, make, model, vin, description: str(v.description),
    price, price_currency: currency, source_price_text: null, source_price: sourcePrice,
    source_availability: availability, availability: availability.length === 1 && /InStock$/i.test(availability[0]) ? "in_stock" : "unknown",
    engine: str(v.vehicleEngine) ?? str(v.vehicleEngine?.engineDisplacement), transmission: str(v.vehicleTransmission),
    image_url: images[0] ?? null, image_urls: images, source_attributes: attributes };
}
