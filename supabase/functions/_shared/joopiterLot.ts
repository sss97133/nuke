// Joopiter (joopiter.com) auction pages -> lots, deterministic parse, no AI and no paid fetch.
//
// Joopiter is a Next.js app. Every page carries its data in the React flight stream (`self.__next_f.push([1,"..."])`):
//   - the /auctions index lists current and upcoming sales ({slug,startDate,endDate});
//   - an auction page carries `"lots":[{name,slug,brand,lotNumber,estimatedMinPrice,estimatedMaxPrice,bastaItemId,
//     productType:{name},imagesCollection}]` for a multi-lot sale (Contentful), or a Shopify product with
//     `custom.lotStatus` for a closed single-lot sale;
//   - a lot page carries the house's lot copy (`Product Description`, `Product Details` bullets with `Chassis / VIN`,
//     `Odometer`, ...), `galleryImages`, the estimate string, and Basta live bidding state in `preSubscriptionData`
//     ({bids[{amount,date}],currentBid,dates:{openDate,closingEnd}}), amounts in cents.
// A car lot is a lot whose productType is "Vehicle"; the other Joopiter sales (comics, cards, memorabilia) are not read.
// robots.txt allows these pages and disallows /api/, which is not used.

export const JOOPITER_ORIGIN = 'https://www.joopiter.com';

export interface JoopiterAuctionRef { slug: string; name: string | null; startDate: string | null; endDate: string | null }

export interface JoopiterLotRef {
  name: string;
  slug: string;
  auctionSlug: string;
  url: string;
  brand: string | null;
  lotNumber: number | null;
  estimateLow: number | null;
  estimateHigh: number | null;
  buyersPremiumPct: number | null;
  bastaItemId: string | null;
  productType: string | null;
  isPrivateSale: boolean;
  lotStatus: string | null;
  pagePriceUsd: number | null;
  hideFinalPrice: boolean | null;
  /** The Shopify featured image of a closed single-lot sale (its page carries no gallery). */
  featuredImage?: string | null;
  /** The sale's Basta id (auction page), which with bastaItemId addresses the lot in Basta's public client API. */
  bastaSaleId?: string | null;
}

export interface JoopiterBid { amountUsd: number; date: string }

export interface JoopiterLot extends JoopiterLotRef {
  year: number | null;
  make: string | null;
  model: string | null;
  vin: string | null;
  chassisNumber: string | null;
  engineNumber: string | null;
  odometer: { value: number; unit: 'mi' | 'km' | null } | null;
  exteriorColor: string | null;
  interiorColor: string | null;
  engine: string | null;
  power: string | null;
  transmission: string | null;
  drive: string | null;
  description: string | null;
  ownershipHistory: string[];
  serviceHistory: string[];
  consignor: string | null;
  images: string[];
  openDate: string | null;
  closeDate: string | null;
  currentBidUsd: number | null;
  bids: JoopiterBid[];
  /** Basta's own close record for this lot (preSubscriptionData): item status, reserve status, final price (USD, cents / 100) and the bid flagged WON. */
  house: { itemStatus: string | null; reserveStatus: string | null; finalPriceUsd: number | null; wonBidUsd: number | null; wonBidCount: number } | null;
  uniqueBidders: number;
  /** A private-sale lot (no bidding) carries no preSubscriptionData; Basta's public item record says whether it is still open. */
  listing?: { itemStatus: string | null; openDate: string | null } | null;
  sourceRef: { bidding: 'basta_presubscription' | 'basta_public_api' | 'none' };
}

/** The decoded flight stream of a page: the concatenation of every `self.__next_f.push([1,"<chunk>"])` string. */
export function flightText(html: string): string {
  let out = '';
  const re = /self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html))) {
    try { out += JSON.parse(`"${m[1]}"`); } catch { /* a chunk that is not a JSON string is not page data */ }
  }
  return out;
}

/** Lines of the flight stream keyed by chunk id (`5e:[...]`); lines that are not JSON values (module refs) are skipped. */
export function flightLines(text: string): Map<string, unknown> {
  const map = new Map<string, unknown>();
  for (const line of text.split('\n')) {
    const m = /^([0-9a-f]+):([\[{"].*)$/.exec(line);
    if (!m) continue;
    try { map.set(m[1], JSON.parse(m[2])); } catch { /* partial line */ }
  }
  return map;
}

/** Render a flight subtree to text lines, resolving `$L<id>` references and breaking at block tags. */
export function renderLines(lines: Map<string, unknown>, root: unknown): string[] {
  const out: string[] = [];
  const walk = (n: unknown, depth: number) => {
    if (depth > 60) return;
    if (typeof n === 'string') {
      const ref = /^\$L([0-9a-f]+)$/.exec(n);
      if (ref) { if (lines.has(ref[1])) walk(lines.get(ref[1]), depth + 1); return; }
      if (/^\$[A-Za-z0-9]{1,4}$/.test(n)) return;
      out.push(n);
      return;
    }
    if (Array.isArray(n)) {
      if (n.length >= 4 && n[0] === '$' && typeof n[1] === 'string') {
        const tag = n[1];
        const props = (n[3] && typeof n[3] === 'object' ? n[3] : {}) as { children?: unknown };
        const block = ['p', 'div', 'br', 'li', 'h1', 'h2', 'h3', 'tr'].includes(tag);
        if (block) out.push('\n');
        walk(props.children, depth + 1);
        if (block) out.push('\n');
      } else for (const x of n) walk(x, depth + 1);
    }
  };
  walk(root, 0);
  return out.join('').split('\n').map((l) => l.trim()).filter(Boolean);
}

/** The JSON value that starts at `start` in `text` (an object or array), by bracket matching that respects strings. */
export function jsonAt(text: string, start: number): unknown | null {
  const open = text[start];
  if (open !== '{' && open !== '[') return null;
  let depth = 0, inStr = false;
  for (let i = start; i < text.length; i++) {
    const c = text[i];
    if (inStr) { if (c === '\\') i++; else if (c === '"') inStr = false; continue; }
    if (c === '"') inStr = true;
    else if (c === '{' || c === '[') depth++;
    else if (c === '}' || c === ']') {
      depth--;
      if (depth === 0) { try { return JSON.parse(text.slice(start, i + 1)); } catch { return null; } }
    }
  }
  return null;
}

function valueAfter(text: string, key: string, from = 0): unknown | null {
  const at = text.indexOf(`"${key}":`, from);
  if (at < 0) return null;
  return jsonAt(text, at + key.length + 3);
}

const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v)) ? Number(v) : null);
const str = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null);

/** Strip tracking and transport noise (utm_*, fbclid, hash, trailing slash); keeps the path, lower-cases the host. */
export function canonicalJoopiterUrl(raw: string): string | null {
  try {
    const u = new URL(raw, JOOPITER_ORIGIN);
    if (!/(^|\.)joopiter\.com$/i.test(u.hostname)) return null;
    return `${JOOPITER_ORIGIN}${u.pathname.replace(/\/+$/, '')}`;
  } catch { return null; }
}

export function lotUrl(auctionSlug: string, lotSlug: string): string {
  return `${JOOPITER_ORIGIN}/auctions/${auctionSlug}/${lotSlug}`;
}

/** Current and upcoming sales on /auctions. */
export function parseAuctionIndex(html: string): JoopiterAuctionRef[] {
  const text = flightText(html);
  const seen = new Map<string, JoopiterAuctionRef>();
  const re = /"name":"([^"]*)","slug":"([a-z0-9-]+)","isPreview":(?:true|false),"isComingSoon":(?:true|false),"startDate":"([^"]+)","endDate":"([^"]+)"/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(text))) if (!seen.has(m[2])) seen.set(m[2], { slug: m[2], name: m[1], startDate: m[3], endDate: m[4] });
  return [...seen.values()];
}

/** Every sale slug in sitemap.xml (not lots). */
export function sitemapAuctionSlugs(xml: string): string[] {
  const out = new Set<string>();
  for (const m of xml.matchAll(/<loc>https:\/\/www\.joopiter\.com\/auctions\/([a-z0-9-]+)<\/loc>/g)) out.add(m[1]);
  return [...out];
}

/** Story slugs in sitemap.xml. A sale Joopiter leaves out of /auctions and the sitemap (Clutch: 2 Ferraris) still has a story page under the same slug. */
export function sitemapStorySlugs(xml: string): string[] {
  const out = new Set<string>();
  for (const m of xml.matchAll(/<loc>https:\/\/www\.joopiter\.com\/stories\/([a-z0-9-]+)<\/loc>/g)) out.add(m[1]);
  return [...out];
}

const MARQUES = /^(?:ferrari|lamborghini|porsche|mercedes(?:-benz)?|bmw|audi|acura|honda|dodge|ford|chevrolet|cadillac|nissan|toyota|lexus|mazda|mclaren|aston martin|bentley|rolls-royce|bugatti|maserati|alfa romeo|lancia|de tomaso|jaguar|lotus|volkswagen|mitsubishi|pagani|koenigsegg|tesla|jeep|land rover|pontiac|buick|plymouth|shelby|datsun|subaru|mini|ducati|harley-davidson)$/i;
const NOT_A_CAR = /\b(helmets?|suits?|gloves?|jackets?|shirts?|t-shirts?|hats?|caps?|boots?|shoes?|sneakers?|watch(?:es)?|poster|print|painting|photos?|photograph|cards?|replica|model|1:\d+|signed|worn|used|steering wheel|nomex|tote|bag|skate|decks?|clock|keys?|trophy|bottle|ticket|experience)\b/i;

/**
 * A car lot: Contentful tags it productType Vehicle, or (when the house filed it under another type, as it did the two Clutch Ferraris)
 * its brand is a marque and its title opens a model year without being a piece of memorabilia ("2025 ... Ferrari F1 Helmet").
 */
export function isCarLotRef(l: Pick<JoopiterLotRef, 'productType' | 'brand' | 'name'>): boolean {
  if (l.productType === 'Vehicle') return true;
  return !!l.brand && MARQUES.test(l.brand.trim()) && /^(?:[^0-9]{0,40}\s)?(?:19|20)\d{2}\s+\S/.test(l.name) && !NOT_A_CAR.test(l.name);
}

/** What Basta's public client API says about one lot (the `saleItem` query the site's own client runs; no auth). */
export function parseBastaItem(json: unknown): { itemStatus: string | null; reserveStatus: string | null; openDate: string | null; closingEnd: string | null; totalBids: number } | null {
  const it = (json as { data?: { saleItem?: Record<string, any> | null } } | null)?.data?.saleItem;
  if (!it || typeof it !== 'object') return null;
  return {
    itemStatus: str(it.status), reserveStatus: str(it.reserveStatus), openDate: str(it.dates?.openDate), closingEnd: str(it.dates?.closingEnd),
    totalBids: typeof it.totalBids === 'number' ? it.totalBids : 0,
  };
}

/** Where a private-sale lot (no bidding, "Inquire") stands: listed while Basta holds the item open, else the page states nothing. */
export function applyBastaListing(lot: JoopiterLot, item: ReturnType<typeof parseBastaItem>): JoopiterLot {
  if (!lot.isPrivateSale || lot.house || !item) return lot;
  return { ...lot, listing: { itemStatus: item.itemStatus, openDate: item.openDate }, openDate: item.openDate, sourceRef: { bidding: 'basta_public_api' } };
}

export interface JoopiterAuctionPage {
  slug: string;
  name: string | null;
  startDate: string | null;
  endDate: string | null;
  bastaSaleId: string | null;
  hideFinalPrice: boolean | null;
  closed: boolean | null;
  lots: JoopiterLotRef[];
}

/** An auction page's car lots (see isCarLotRef), from the Contentful lot list or the closed single-lot Shopify product. */
export function parseAuctionPage(html: string, slug: string): JoopiterAuctionPage {
  const text = flightText(html);
  const auction = { slug, name: null as string | null, startDate: null as string | null, endDate: null as string | null, bastaSaleId: null as string | null, hideFinalPrice: null as boolean | null, closed: null as boolean | null };
  const head = text.indexOf(`"slug":"${slug}","startDate"`);
  if (head >= 0) {
    const nameAt = text.lastIndexOf('"name":"', head);
    auction.name = nameAt >= 0 ? str(JSON.parse(`"${/^"name":"((?:[^"\\]|\\.)*)"/.exec(text.slice(nameAt))?.[1] ?? ''}"`)) : null;
    const seg = text.slice(head, head + 1500);
    auction.startDate = /"startDate":"([^"]+)"/.exec(seg)?.[1] ?? null;
    auction.endDate = /"endDate":"([^"]+)"/.exec(seg)?.[1] ?? null;
    auction.bastaSaleId = /"bastaSaleId":"([^"]+)"/.exec(seg)?.[1] ?? null;
    const hf = /"hideFinalPrice":(true|false)/.exec(seg)?.[1];
    auction.hideFinalPrice = hf ? hf === 'true' : null;
  }
  const closedFlag = /"auctionClosed":(true|false)/.exec(text)?.[1];
  auction.closed = closedFlag ? closedFlag === 'true' : null;

  const lots: JoopiterLotRef[] = [];
  const lotsAt = text.indexOf('"lots":[{"sys"');
  if (lotsAt >= 0) {
    const arr = jsonAt(text, lotsAt + 7);
    if (Array.isArray(arr)) {
      for (const l of arr as Record<string, any>[]) {
        const lotSlug = str(l.slug);
        if (!lotSlug) continue;
        lots.push({
          name: str(l.name) ?? lotSlug, slug: lotSlug, auctionSlug: slug, url: lotUrl(slug, lotSlug),
          brand: str(l.brand), lotNumber: num(l.lotNumber), estimateLow: num(l.estimatedMinPrice), estimateHigh: num(l.estimatedMaxPrice),
          buyersPremiumPct: num(l.buyersPremium), bastaItemId: str(l.bastaItemId), productType: str(l.productType?.name),
          isPrivateSale: l.isPrivateSale === true, lotStatus: null, pagePriceUsd: null, hideFinalPrice: null, bastaSaleId: auction.bastaSaleId,
        });
      }
    }
  }
  // Closed single-lot sale: the Shopify product with custom.lotStatus.
  const prodAt = text.indexOf('"custom":{"category":"Lot"');
  if (!lots.length && prodAt >= 0) {
    const custom = jsonAt(text, prodAt + 9) as Record<string, any> | null;
    const before = text.slice(Math.max(0, prodAt - 1400), prodAt);
    const handle = /"handle":"([^"]+)"/.exec(before)?.[1] ?? null;
    const title = /"title":"((?:[^"\\]|\\.)*)"/.exec(before)?.[1] ?? null;
    const ptype = /"productType":"([^"]*)"/.exec(before)?.[1] ?? null;
    const price = /"maxVariantPrice":\{"amount":"([0-9.]+)"/.exec(before)?.[1] ?? null;
    if (custom && handle) {
      lots.push({
        name: title ? JSON.parse(`"${title}"`) : handle, slug: handle, auctionSlug: slug, url: lotUrl(slug, handle),
        brand: str(custom.maker), lotNumber: num(custom.lotNumber), estimateLow: num(custom.estimatedMinPrice), estimateHigh: num(custom.estimatedMaxPrice),
        buyersPremiumPct: null, bastaItemId: str(custom.bastaItemId), productType: ptype, isPrivateSale: false,
        lotStatus: str(custom.lotStatus), pagePriceUsd: price ? Number(price) : null,
        hideFinalPrice: custom.hideFinalPrice === 'true' ? true : custom.hideFinalPrice === 'false' ? false : null,
        featuredImage: shopifyImage(text, handle), bastaSaleId: auction.bastaSaleId,
      });
    }
  }
  return { ...auction, lots: lots.filter(isCarLotRef) };
}

/** The product's featured image on the Shopify CDN, bare url (the `?v=` cache key dropped). */
function shopifyImage(text: string, handle: string): string | null {
  const i = text.indexOf(`"handle":"${handle}","featuredImage":{`);
  const u = i >= 0 ? /"url":"(https:\/\/cdn\.shopify\.com\/[^"?]+)/.exec(text.slice(i, i + 600))?.[1] : null;
  return u ?? null;
}

const titleCaseBrand = (b: string) => b.toLowerCase().replace(/(^|[\s-])([a-z])/g, (_, p, c) => p + c.toUpperCase());

/** "Mike Tyson 1996 Lamborghini Diablo VT Roadster" -> { year: 1996, rest: "Lamborghini Diablo VT Roadster" }. */
export function splitTitle(title: string): { year: number | null; rest: string } {
  const m = /\b((?:19|20)\d{2})\b\s+(.+)$/.exec(title);
  return m ? { year: Number(m[1]), rest: m[2].trim() } : { year: null, rest: title.trim() };
}

const unitOf = (s: string): 'mi' | 'km' | null => (/\bkm|kilomet/i.test(s) ? 'km' : /\bmiles?\b|\bmi\b/i.test(s) ? 'mi' : null);

/** "32,244 km (approximately 20,036 miles), confirmed by ..." -> the figure in the unit the house stated first. */
export function parseOdometer(s: string | null): { value: number; unit: 'mi' | 'km' | null } | null {
  if (!s) return null;
  const m = /([0-9][0-9,]*)\s*(km|kilomet\w*|miles?|mi)\b/i.exec(s);
  if (!m) return null;
  const value = Number(m[1].replace(/,/g, ''));
  return Number.isFinite(value) ? { value, unit: unitOf(m[2]) } : null;
}

const VIN17 = /\b[A-HJ-NPR-Z0-9]{17}\b/;

function bullets(lines: string[], heading: string, stops: string[]): string[] {
  const i = lines.indexOf(heading);
  if (i < 0) return [];
  const out: string[] = [];
  for (let j = i + 1; j < lines.length; j++) {
    if (stops.includes(lines[j])) break;
    if (lines[j].startsWith('•')) out.push(lines[j].replace(/^•\s*/, ''));
  }
  return out;
}

const SECTION_HEADINGS = ['Specification', 'Ownership History', 'Service History', 'Documentation', 'Provenance', 'Condition Report', 'Auction Inquiries', 'Auction Notice'];

function bulletValue(spec: string[], label: RegExp): string | null {
  for (const b of spec) {
    const m = /^([^:]{1,40}):\s*(.+)$/.exec(b);
    if (m && label.test(m[1].trim())) return m[2].trim();
  }
  return null;
}

/** A lot page (live or closed multi-lot form). `ref` carries what the auction page already read. */
export function parseLotPage(html: string, ref: JoopiterLotRef): JoopiterLot {
  const text = flightText(html);
  const lines = flightLines(text);
  // The lot copy: the chunk holding the "Product Description" heading (not the i18n message table).
  let copy: string[] = [];
  for (const [, v] of lines) {
    const js = JSON.stringify(v);
    if (js.includes('"Product Description"') && !js.includes('"messages"') && js.length < 400_000) {
      const r = renderLines(lines, v);
      if (r.length > copy.length) copy = r;
    }
  }
  const pdAt = copy.indexOf('Product Description');
  const detAt = copy.indexOf('Product Details');
  const descLines = pdAt >= 0 ? copy.slice(pdAt + 1, detAt > pdAt ? detAt : undefined).filter((l) => !l.startsWith('•')) : [];
  const spec = bullets(copy, 'Specification', SECTION_HEADINGS.filter((h) => h !== 'Specification'));
  const ownership = bullets(copy, 'Ownership History', SECTION_HEADINGS.filter((h) => h !== 'Ownership History'));
  const service = bullets(copy, 'Service History', SECTION_HEADINGS.filter((h) => h !== 'Service History'));

  const brand = ref.brand ?? str(/"children":"([A-Z][A-Z0-9 &-]{2,30})"\}\],\["\$","h1"/.exec(text)?.[1]);
  const { year: titleYear, rest } = splitTitle(ref.name);
  const modelYear = num(bulletValue(spec, /^model year$/i));
  const year = modelYear ?? titleYear;
  // The lot name is the house's own title: make = the brand it opens with, model = the remainder.
  let make: string | null = null, model: string | null = null;
  if (brand && rest.toUpperCase().startsWith(brand.toUpperCase())) {
    make = rest.slice(0, brand.length).trim();
    model = rest.slice(brand.length).trim() || null;
  } else if (brand) { make = titleCaseBrand(brand); model = rest || null; }

  const vinRaw = bulletValue(spec, /chassis|vin/i);
  const vinFromBullet = vinRaw && VIN17.test(vinRaw.toUpperCase()) ? VIN17.exec(vinRaw.toUpperCase())![0] : null;
  const chassis = vinRaw && !vinFromBullet ? vinRaw : null;

  const imgs: string[] = [];
  const seen = new Set<string>();
  const gAt = text.indexOf('"galleryImages":[');
  if (gAt >= 0) {
    const arr = jsonAt(text, gAt + 16);
    if (Array.isArray(arr)) for (const g of arr as { url?: string }[]) {
      const u = typeof g.url === 'string' ? g.url.replace(/\?.*$/, '') : null;
      if (u && /^https:\/\/images\.ctfassets\.net\//.test(u) && !seen.has(u)) { seen.add(u); imgs.push(u); }
    }
  }

  if (!imgs.length && ref.featuredImage) imgs.push(ref.featuredImage);

  // Basta live bidding state (cents). Closed pages carry no bidding state.
  const pre = valueAfter(text, 'preSubscriptionData') as Record<string, any> | null;
  const bids: JoopiterBid[] = Array.isArray(pre?.bids)
    ? (pre!.bids as Record<string, any>[]).filter((b) => typeof b.amount === 'number' && typeof b.date === 'string' && (!ref.bastaItemId || b.itemId === ref.bastaItemId))
      .map((b) => ({ amountUsd: b.amount / 100, date: b.date as string }))
    : [];
  const bidders = new Set<string>();
  if (Array.isArray(pre?.bids)) for (const b of pre!.bids as Record<string, any>[]) if (typeof b.bidderIdentifier === 'string') bidders.add(b.bidderIdentifier);
  const current = pre && typeof pre.currentBid === 'number' && (!ref.bastaItemId || pre.id === ref.bastaItemId) ? pre.currentBid / 100 : null;

  const est = /"estimate":"USD \$([0-9,]+) - ([0-9,]+)"/.exec(text);
  const lastOwner = ownership.length ? ownership[ownership.length - 1] : null;
  const consignor = lastOwner && /^CURATED\b/i.test(lastOwner) ? 'CURATED' : null;
  // This lot's close, from the page. A single-lot (Shopify) page states it as the lot_status metafield. A multi-lot (Basta) page
  // carries no such key: it states `status` ITEM_CLOSED with `reserveStatus` MET (sold) or NOT_MET (unsold) and, when sold, `finalPrice`.
  const ownItem = !!pre && (!ref.bastaItemId || pre.id === ref.bastaItemId);
  const itemBids = ownItem && Array.isArray(pre?.bids)
    ? (pre!.bids as Record<string, any>[]).filter((b) => typeof b.amount === 'number' && (!ref.bastaItemId || b.itemId === ref.bastaItemId))
    : [];
  const won = itemBids.filter((b) => b.bidStatus === 'WON');
  const house: JoopiterLot['house'] = ownItem
    ? {
      itemStatus: str(pre?.status), reserveStatus: str(pre?.reserveStatus),
      finalPriceUsd: typeof pre?.finalPrice === 'number' ? pre.finalPrice / 100 : null,
      wonBidUsd: won.length ? Math.max(...won.map((b) => b.amount as number)) / 100 : null, wonBidCount: won.length,
    }
    : null;
  const metaStatus = /"key":"lot_status","value":"([A-Z_]+)"/.exec(text)?.[1];
  const lotStatus = metaStatus ?? bastaLotStatus(house) ?? ref.lotStatus;

  return {
    ...ref,
    brand,
    estimateLow: est ? Number(est[1].replace(/,/g, '')) : ref.estimateLow,
    estimateHigh: est ? Number(est[2].replace(/,/g, '')) : ref.estimateHigh,
    lotStatus,
    year, make, model,
    vin: vinFromBullet ?? (descLines.join(' ').match(/\bChassis\s+([A-HJ-NPR-Z0-9]{17})\b/)?.[1] ?? null),
    chassisNumber: chassis,
    engineNumber: bulletValue(spec, /^engine number$/i),
    odometer: parseOdometer(bulletValue(spec, /^odometer|mileage$/i)),
    exteriorColor: bulletValue(spec, /^exterior/i),
    interiorColor: bulletValue(spec, /^interior/i),
    engine: bulletValue(spec, /^engine$/i),
    power: bulletValue(spec, /^power$/i),
    transmission: bulletValue(spec, /^transmission$/i),
    drive: bulletValue(spec, /^drive/i),
    description: descLines.length ? descLines.join('\n\n') : null,
    ownershipHistory: ownership,
    serviceHistory: service,
    consignor,
    images: imgs,
    openDate: str(pre?.dates?.openDate),
    closeDate: str(pre?.dates?.closingEnd),
    currentBidUsd: current,
    bids,
    house,
    uniqueBidders: bidders.size,
    sourceRef: { bidding: pre ? 'basta_presubscription' : 'none' },
  };
}

/** Basta's close record to the house vocabulary: ITEM_CLOSED + MET = CLOSED_SOLD, ITEM_CLOSED + NOT_MET = CLOSED_UNSOLD; anything else (open, or a reserve state not seen yet) is null. */
export function bastaLotStatus(h: { itemStatus: string | null; reserveStatus: string | null } | null): 'CLOSED_SOLD' | 'CLOSED_UNSOLD' | null {
  if (!h || h.itemStatus !== 'ITEM_CLOSED') return null;
  return h.reserveStatus === 'MET' ? 'CLOSED_SOLD' : h.reserveStatus === 'NOT_MET' ? 'CLOSED_UNSOLD' : null;
}

/** Where a lot is in its life, from the page's own clocks and status; null when the page does not say. A private-sale lot Basta holds open is `listed` (no bidding, so no clocks). */
export function lotPhase(lot: Pick<JoopiterLot, 'lotStatus' | 'openDate' | 'closeDate'> & Partial<Pick<JoopiterLot, 'isPrivateSale' | 'listing' | 'house'>>, now: Date): 'upcoming' | 'live' | 'sold' | 'unsold' | 'ended' | 'listed' | null {
  if (lot.lotStatus === 'CLOSED_SOLD') return 'sold';
  if (lot.lotStatus === 'CLOSED_UNSOLD' || lot.lotStatus === 'CLOSED_NOT_SOLD') return 'unsold';
  if (lot.isPrivateSale && !lot.house) return lot.listing?.itemStatus === 'ITEM_OPEN' ? 'listed' : null;
  const open = lot.openDate ? Date.parse(lot.openDate) : NaN;
  const close = lot.closeDate ? Date.parse(lot.closeDate) : NaN;
  if (Number.isFinite(open) && now.getTime() < open) return 'upcoming';
  if (Number.isFinite(close)) return now.getTime() < close ? 'live' : 'ended';
  return null;
}
