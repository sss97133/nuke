import { parse } from "https://esm.sh/parse5@7.3.0";
import { MOTORS_PARSER, parseMotorsPage } from "./motorsParser.ts";
import { FLOW_PARSER, parseFlowPage, type FlowSite } from "./flowParser.ts";
import { FLOW_SITES } from "./flowSites.ts";
import { LABELLED_PARSER, parseLabelledPage, type LabelledSite } from "./labelledParser.ts";

export const DEALER_PARSER = "dealer_microdata_v2";
interface DealerSite {
  host: string; slug: string; event: string; stock: RegExp;
  layout?: "motors" | "labelled" | "flow";
  /** A site read by flowParser.ts. */
  flow?: FlowSite;
  /** The page that lists what is still for sale: an inventory page, or a sitemap of current cars. */
  current?: string;
  /** Its sitemap opens with the cars for sale in number order, then starts the numbers again with the sold ones. */
  forSaleFirst?: boolean;
  /** What observation_sources says the site is. A dealer's own stock unless named. */
  species?: "classifieds" | "aggregator";
  /** A labelled site: its listing path (the last group is the stock id unless `id` says otherwise) and how its page reads. */
  labelled?: LabelledSite & { path: RegExp; id: number; slash: boolean; usDealer?: boolean };
  /** Hundreds of listings of every kind: read the preferred ones first, and a read page again only when its sitemap date moves. */
  preferredFirst?: boolean;
  /** Least time between two requests to the site, and pages read per poll where that time is long. */
  requestEveryMs?: number; pagesPerPoll?: number;
}
export const DEALERS = {
  gr_auto_gallery: { host: "www.grautogallery.com", slug: "gr-auto-gallery", event: "GR Auto Gallery", stock: /^[a-z]{1,3}\d{3,5}(?:-[a-z0-9]+)?$/ },
  streetside_classics: { host: "www.streetsideclassics.com", slug: "streetside-classics", event: "Streetside Classics", stock: /^\d+-[a-z]{2,4}$/ },
  // Sold cars stay on this site, so its page says which kind a car is and `current` lists the ones still for sale.
  gmtv_garage: { host: "www.gmtvgarage.com", slug: "gmtv-garage", event: "GMTV Garage", stock: /^[a-z0-9][a-z0-9-]*$/,
    layout: "motors", current: "https://www.gmtvgarage.com/inventory/?listing_status=active" },
  // A marketplace for trucks and 4x4s: dealers and private sellers post to it. Sold listings stay online and say so.
  fourbie_exchange: { host: "fourbieexchange.com", slug: "fourbie-exchange", event: "Fourbie Exchange", stock: /^[a-z0-9][a-z0-9-]*$/i,
    layout: "labelled", species: "classifieds", preferredFirst: true, requestEveryMs: 2000,
    labelled: { path: /^\/listing\/([^/]+)\/?$/, id: 1, slash: false, state: "page", modelFromHeading: true,
      descriptionEnds: /^(?:view on seller|contact seller|this vehicle has sold)/i } },
  maple_motors: { host: "www.maplemotors.com", slug: "maple-motors", event: "Maple Motors", stock: /^[a-z0-9][a-z0-9-]*$/,
    layout: "labelled", current: "https://www.maplemotors.com/sitemap.xml", requestEveryMs: 2000,
    labelled: { path: /^\/inventory\/([^/]+)\/?$/, id: 1, slash: false, usDealer: true, state: "sitemap", descriptionEnds: /^(?:video|specifications|inquire now|inquire about this vehicle)$/i } },
  affordable_classics: { host: "www.affordableclassicsinc.com", slug: "affordable-classics", event: "Affordable Classics", stock: /^\d{4,10}$/,
    // Its robots.txt asks for ten seconds between requests.
    layout: "labelled", current: "https://www.affordableclassicsinc.com/sitemap.xml", requestEveryMs: 10_000, pagesPerPoll: 4,
    labelled: { path: /^\/vehicle\/(\d+)\/([A-Za-z0-9-]+)\/?$/, id: 1, slash: true, usDealer: true, state: "sitemap", descriptionEnds: /^(?:make an offer|appraise your trade)$/i } },
  ...FLOW_SITES,
} as const satisfies Record<string, DealerSite>;
export type DealerPlatform = keyof typeof DEALERS;
export const isDealerPlatform = (platform: string | null | undefined): platform is DealerPlatform => !!platform && Object.hasOwn(DEALERS, platform);
const siteOf = (platform: DealerPlatform): DealerSite => DEALERS[platform];
const isMotors = (platform: DealerPlatform): platform is "gmtv_garage" => siteOf(platform).layout === "motors";
export const dealerSpecies = (platform: DealerPlatform): string => siteOf(platform).species ?? "dealer";
export const dealerPreferredFirst = (platform: DealerPlatform): boolean => siteOf(platform).preferredFirst === true;
export const dealerPace = (platform: DealerPlatform) => ({ everyMs: siteOf(platform).requestEveryMs ?? 250, pages: siteOf(platform).pagesPerPoll ?? Infinity });
/** The extraction method a dealer's rows carry. A new version makes the poller read that dealer's pages again. */
export const dealerParserVersion = (platform: DealerPlatform): string =>
  ({ motors: MOTORS_PARSER, labelled: LABELLED_PARSER, flow: FLOW_PARSER, microdata: DEALER_PARSER })[siteOf(platform).layout ?? "microdata"];
/** The poller takes every address on the list page that is one of the site's own listings, so the feed row needs no pattern. */
export const dealerOwnLinks = (platform: DealerPlatform): boolean => dealerPreferredFirst(platform) || siteOf(platform).layout === "flow";
export const dealerForSaleFirst = (platform: DealerPlatform): boolean => siteOf(platform).forSaleFirst === true;
export function dealerHost(url: string): DealerPlatform | null {
  try {
    const host = new URL(url).hostname.replace(/^www\./, "");
    return (Object.keys(DEALERS) as DealerPlatform[]).find(k => host === DEALERS[k].host.replace(/^www\./, "")) ?? null;
  } catch { return null; }
}
export function dealerListing(url: string) {
  try {
    const u = new URL(url);
    if (u.protocol !== "https:" || u.username || u.password || u.port || u.search || u.hash) return null;
    const platform = dealerHost(url);
    if (platform && isMotors(platform)) {
      // The site serves /listings/<slug>/; retained pages are keyed without the closing slash, so the identity is too.
      const slug = u.pathname.match(/^\/listings\/([^/]+)\/?$/)?.[1];
      if (!slug || !DEALERS[platform].stock.test(slug)) return null;
      const url = `https://${DEALERS[platform].host}/listings/${slug}`;
      return { platform, stock_id: slug, url, fetch_url: `${url}/` };
    }
    const labelled = platform && siteOf(platform).labelled;
    if (platform && labelled) {
      const id = u.pathname.match(labelled.path)?.[labelled.id];
      if (!id || !DEALERS[platform].stock.test(id)) return null;
      const url = `https://${DEALERS[platform].host}${u.pathname.replace(/\/$/, "")}`;
      return { platform, stock_id: id, url, fetch_url: labelled.slash ? `${url}/` : url };
    }
    const flow = platform && siteOf(platform).flow;
    if (platform && flow) {
      const id = u.pathname.match(flow.path)?.[1];
      if (!id || !DEALERS[platform].stock.test(id)) return null;
      const url = `https://${DEALERS[platform].host}${u.pathname.replace(/\/$/, "")}`;
      return { platform, stock_id: id, url, fetch_url: flow.slash ? `${url}/` : url };
    }
    const m = u.pathname.match(/^\/vehicles\/([^/]+)\/([a-z0-9-]+)\/?$/);
    if (!platform || !m || !DEALERS[platform].stock.test(m[1])) return null;
    const canonical = `https://${DEALERS[platform].host}/vehicles/${m[1]}/${m[2]}`;
    return { platform, stock_id: m[1], url: canonical, fetch_url: canonical };
  } catch { return null; }
}
const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const inert = (n: any) => ["script", "style", "template", "svg", "noscript"].includes(n.tagName);
const text = (n: any): string => inert(n) ? "" : String(n.value ?? (n.childNodes ?? []).map(text).join(" ")).replace(/\s+/g, " ").trim();
const unique = (values: string[] = []) => [...new Set(values.map(v => v.trim()).filter(Boolean))];
const one = (values: string[] = []): string | null => unique(values).length === 1 ? unique(values)[0] : null;
const stockKey = (v: string) => v.replace(/[^a-z0-9]/gi, "").toLowerCase();

export interface DealerFields {
  platform: DealerPlatform; stock_id: string; url: string; year: number; make: string; model: string; vin: string | null;
  description: string | null; price: number | null; price_currency: string | null; source_price_text: string | null;
  source_price: string | null; source_availability: string[]; availability: string; availability_basis?: string;
  engine: string | null; transmission: string | null; image_url: string | null; image_urls: string[];
  source_attributes: Record<string, unknown>; mileage?: number | null; body_style?: string | null; color?: string | null;
  interior_color?: string | null; model_basis?: string; location?: string | null; seller_name?: string | null;
}

/** Native publisher assertions, not factory facts or physical-vehicle verification. */
export function parseDealerListing(html: string, sourceUrl: string): DealerFields {
  const target = dealerListing(sourceUrl);
  if (!target || new TextEncoder().encode(html).byteLength > 4_194_304) throw Error("dealer_document_invalid");
  const { fetch_url: _fetch, ...listing } = target;
  if (isMotors(listing.platform)) {
    // "$" with no declared currency stays the source's text, as for GR. A page with no Sold badge is not yet "for sale":
    // prepareDealerCapture settles that against the dealer's own current inventory.
    const { images, sold, price_text, ...page } = parseMotorsPage(html, listing.url);
    return { ...listing, ...page, price: null, price_currency: null, source_price_text: price_text, source_price: null,
      source_availability: sold ? ["Sold"] : [], availability: sold ? "sold" : "unknown",
      ...(sold ? { availability_basis: "sold_badge" } : {}), image_url: images[0] ?? null, image_urls: images };
  }
  const flow = siteOf(listing.platform).flow;
  if (flow) {
    const { images, state, price_text, converted, in_us, on_hold, seller_name: _seller, source_attributes, ...page } =
      parseFlowPage(html, listing.url, flow, (u) => dealerListing(u)?.url ?? null);
    if (flow.live && !state) throw Error("dealer_sale_status_not_established");
    // "$" alone is no currency, and an amount the page converted is not what the seller asks.
    const amount = Number((price_text ?? "").replace(/[$,\s†*]/g, "")), usd = (in_us || flow.usDealer === true) && !converted;
    const price = state !== "sold" && usd && amount > 0 ? amount : null;
    return { ...listing, ...page, price, price_currency: price === null ? null : "USD", source_price_text: price_text, source_price: null,
      source_availability: [...(state === "sold" ? ["Sold"] : []), ...(on_hold ? ["On hold"] : [])], availability: state ?? "unknown",
      ...(state ? { availability_basis: state === "sold" ? "sold_notice" : "for_sale_text" } : {}), image_url: images[0] ?? null, image_urls: images,
      source_attributes: { ...source_attributes, ...(price === null ? {} : { price_currency_basis: in_us ? "us_location" : "us_dealer_address" }) } };
  }
  const labelled = siteOf(listing.platform).labelled;
  if (labelled) {
    const { images, state, price_text, in_us, on_hold, seller_name, source_attributes, ...page } = parseLabelledPage(html, listing.url, labelled);
    if (labelled.state === "page" && !state) throw Error("dealer_sale_status_not_established");
    // "$" alone is not a currency. A seller the page places in a US state, or a dealer with a US street address, asks in US dollars.
    const usd = in_us || labelled.usDealer === true, amount = Number((price_text ?? "").replace(/[$,\s]/g, ""));
    const price = state !== "sold" && usd && amount > 0 ? amount : null;
    return { ...listing, ...page, price, price_currency: price === null ? null : "USD", source_price_text: price_text, source_price: null,
      source_availability: [...(state === "sold" ? ["Sold"] : []), ...(on_hold ? ["On hold"] : [])], availability: state ?? "unknown",
      ...(state ? { availability_basis: state === "sold" ? "sold_notice" : "takes_inquiries" } : {}),
      ...(seller_name ? { seller_name } : {}), image_url: images[0] ?? null, image_urls: images,
      source_attributes: { ...source_attributes, ...(price === null ? {} : { price_currency_basis: in_us ? "us_location" : "us_dealer_address" }) } };
  }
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
