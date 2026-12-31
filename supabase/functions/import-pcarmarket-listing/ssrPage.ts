// PCarMarket's current pages are server-rendered: the stats band, the "Car Details" and "Auction Details" <dl>
// blocks and the gallery are in the HTML, so a plain fetch carries every field (measured 2026-10-15).
// Pure, no I/O. Returns null for a page that is not an auction page (no Car Details block, e.g. a watch or sign).

export interface SsrListing {
  title: string;
  year?: number;
  make?: string;
  model?: string;
  vin?: string;
  mileage?: number;
  transmission?: string;
  color?: string;
  interiorColor?: string;
  location?: string;
  auctionType?: string;
  sellerType?: string;
  auctionEndDate?: string;
  salePrice?: number; // sold price when outcome is sold, otherwise the final high bid
  /** An open lot's "Current bid", once a bid is placed: never a result. */
  currentBid?: number;
  /** ISO code of the prices and bids, from this lot's own item record; absent when the page does not state one. */
  currency?: string;
  auctionOutcome: "sold" | "reserve_not_met" | "ended_unknown";
  /** The stats band reads "Current bid": the lot is still open, whatever its end clock says. */
  auctionLive?: boolean;
  bidCount?: number;
  viewCount?: number;
  description?: string;
  images: string[];
  photosClaimed?: number;
  reserveMet?: boolean;
  bids: { user: string; at: string | null; amount: number; kind: "bid" | "sold" | "offer" }[];
  canonicalUrl?: string;
}

const ENTITIES: Record<string, string> = { amp: "&", quot: '"', lt: "<", gt: ">", apos: "'", "#39": "'", "#x27": "'" };
// One pass, so "&amp;lt;" decodes to "&lt;" and stops there.
const decode = (s: string) => s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, k: string) => ENTITIES[k.toLowerCase()] ?? m);
const text = (s: string) => decode(s.replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim();
const num = (s?: string) => {
  const n = Number((s ?? "").replace(/[^0-9.]/g, ""));
  return s && Number.isFinite(n) && n > 0 ? n : undefined;
};

// PCARMARKET's first auctions closed in 2016; an end clock earlier than 2015 or more than 45 days ahead is a mis-read
// (2026-12-09: nine episodes held ended_at 1884..2437, e.g. 2265-01-01 and 2437-07-19, from the pre-SSR parsers).
const EARLIEST_END = Date.parse("2015-01-01T00:00:00Z");
const MAX_AHEAD_MS = 45 * 86_400_000;
/** The instant as ISO when it can be a PCARMARKET auction clock, else undefined (refused, never clamped). */
export function plausibleAuctionInstant(value: string | undefined | null, now = Date.now()): string | undefined {
  const t = Date.parse(value ?? "");
  return Number.isFinite(t) && t >= EARLIEST_END && t <= now + MAX_AHEAD_MS ? new Date(t).toISOString() : undefined;
}
// "Oct 8, 2026, 6:58 PM": the page renders it in UTC (the bid history's dateTime stamps agree to the minute).
const CLOCK = /([A-Z][a-z]{2} \d{1,2}, \d{4}, \d{1,2}:\d{2} [AP]M)/;

/**
 * The page carries one record per lot shown, this one and its neighbours, each with its currency:
 *   slugFullPath:"pcar/<lot slug>/<item slug>",…,currency:"USD",currentBid:…
 * Only the records of the page's own lot count (its slug is the end of og:url), and they must agree. Read 2026-12-30
 * on two sold, two passed and one open lot: all state USD. Nothing stated is undefined, never a default.
 */
function lotCurrency(html: string, pageUrl: string | undefined): string | undefined {
  const slug = pageUrl?.replace(/[?#].*$/, "").replace(/\/+$/, "").split("/").pop();
  if (!slug) return undefined;
  const codes = new Set<string>();
  for (const record of html.split('slugFullPath:"').slice(1)) {
    const path = record.slice(0, record.indexOf('"')).split("/");
    const code = record.match(/currency:"([A-Z]{3})"/)?.[1];
    if (path[1] === slug && code) codes.add(code);
  }
  return codes.size === 1 ? [...codes][0] : undefined;
}

/** "48,808 (5-digit)" is 48,808 miles: a remark in brackets, or how many digits the odometer has, is not part of the number. */
export const statedMiles = (s?: string) => num(s?.replace(/\([^)]*\)?/g, " ").replace(/\b\d+-digit\b/gi, " ").replace(/mi.*/i, ""));

/**
 * The chassis number a page prints next to its label ("VIN: …", "Chassis No. …"), read from the text a visitor sees. Reading the raw
 * HTML took script keys and words as numbers: 289 cars held such a VIN on 2026-12-31. Nothing next to a label is undefined.
 */
export function vinByLabel(html: string): string | undefined {
  const seen = text(html.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[\s\S]*?<\/\1\s*>/gi, " "));
  for (const m of seen.matchAll(/\b(?:VIN|Vin|vin|[Cc]hassis|CHASSIS)\b(?:\s+(?:[Nn]umber|NUMBER|[Nn]o\.?|NO\.?))?\s*[:#]?\s*([A-HJ-NPR-Z0-9]{6,17})(?![A-Za-z0-9])/g)) {
    if (/(?:\d.*){4}/.test(m[1]) && !/^(.)\1+$/.test(m[1]) && !/^1234567/.test(m[1])) return m[1];
  }
}

function detailList(html: string): Map<string, string> {
  const dl = new Map<string, string>();
  for (const m of html.matchAll(/<dt[^>]*>([^<]+)<\/dt><dd[^>]*>([\s\S]*?)<\/dd>/g)) {
    const k = text(m[1]);
    if (k && !dl.has(k)) dl.set(k, text(m[2]));
  }
  return dl;
}
function statsBand(html: string): Map<string, string> {
  const band = new Map<string, string>();
  for (const m of html.matchAll(/<span class="flex h-6 items-center"><span[^>]*>([^<]+)<\/span><\/span><p[^>]*>([\s\S]*?)<\/p>/g)) {
    const k = text(m[1]);
    if (k && !band.has(k)) band.set(k, text(m[2]));
  }
  return band;
}

export interface LotResult { status: "sold" | "reserve_not_met" | "ended"; amount?: number; endedAt: string; slug: string }
/**
 * The result any lot's page states, a watch, a tool kit or a sign included ("Auction Details" / "Watch Details" pages have no
 * "Car Details"). Null unless the page names its own lot, a close, and "Sold $n" or "Bid to". "open" while bids are taken.
 */
export function parseLotResult(html: string): LotResult | "open" | null {
  const slug = html.match(/property="og:url" content="https?:\/\/(?:www\.)?pcarmarket\.com\/(?:auction|results|marketplace)\/([^"\/?#]+)/)?.[1];
  const band = statsBand(html);
  if (!slug) return null;
  if (band.has("Current bid")) return "open";
  const clock = detailList(html).get("Ended")?.match(CLOCK)?.[1];
  const endedAt = clock ? plausibleAuctionInstant(`${clock} UTC`) : undefined;
  if (!endedAt || Date.parse(endedAt) > Date.now()) return null;
  const sold = num(band.get("Sold")), bidTo = band.get("Final bid") ?? band.get("Bid to");
  if (sold) return { status: "sold", amount: sold, endedAt, slug };
  if (band.has("Sold") || bidTo === undefined) return null;
  const amount = num(bidTo);
  return { status: amount ? "reserve_not_met" : "ended", amount, endedAt, slug };
}

export function parseSsrPage(html: string): SsrListing | null {
  if (!html.includes("Car Details")) return null;
  const dl = detailList(html);
  const year = num(dl.get("Year"));
  const make = dl.get("Make");
  const model = dl.get("Model");
  if (!year || !make || !model) return null;

  // Stats band: <span ...>Sold|Final bid</span></span><p ...>$127,000</p>
  const band = statsBand(html);
  const stat = (label: string) => {
    const m = html.match(new RegExp(`>${label}</p><p[^>]*>(?:<svg[\\s\\S]*?</svg>)?\\s*([0-9,]+)</p>`));
    return m ? num(m[1]) : undefined;
  };

  const soldPrice = num(band.get("Sold"));
  // An ended lot that did not sell reads "Final bid" (older pages) or "Bid to" (2026-10 onward); an open lot "Current bid".
  const finalBid = num(band.get("Final bid") ?? band.get("Bid to"));
  const live = band.has("Current bid") && soldPrice === undefined && finalBid === undefined;
  const title = decode((html.match(/<title>([\s\S]*?)<\/title>/)?.[1] ?? "").replace(/\s*[—|-]\s*(Sold|Auction Ended)?\s*\|?\s*PCARMARKET\s*$/i, "")).trim();
  // "Ended" on a closed lot; "Ending" on an open one, whose <dd> also holds a calendar button.
  const ended = (dl.get("Ended") ?? dl.get("Ending"))?.match(CLOCK)?.[1];
  const endedDate = ended ? new Date(`${ended} UTC`) : null;

  const images: string[] = [];
  for (const m of html.slice(0, html.indexOf("Car Details")).matchAll(/<img[^>]+src="(https:\/\/assets\.basta\.app\/[^"]+)"/g)) {
    const u = decode(m[1]).replace(/\?.*$/, "");
    if (!images.includes(u)) images.push(u);
  }

  const para = [...html.matchAll(/<div class="prose[^>]*>([\s\S]*?)<\/div>/g)][0]?.[1];
  const mileage = statedMiles(dl.get("Mileage Shown"));

  // Bid History: <li> rows of <span class=truncate>USER</span><time dateTime=ISO> ... <span>Bid|Sold|Offer</span><span>$amount</span>
  const bids: SsrListing["bids"] = [];
  const seenBid = new Set<string>();
  for (const m of html.matchAll(/<li class="[^"]*">[\s\S]*?<span class="truncate[^"]*">([^<]+)<\/span><time dateTime="([^"]+)"[^>]*>[\s\S]*?uppercase tracking-wide opacity-80">([^<]+)<\/span><span[^>]*>\$([0-9,]+)<\/span>/g)) {
    const kind = m[3].trim().toLowerCase();
    if (kind !== "bid" && kind !== "sold" && kind !== "offer") continue;
    const amount = num(m[4]);
    const key = `${m[1]}|${m[2]}|${kind}|${amount}`;
    if (!amount || seenBid.has(key)) continue;
    seenBid.add(key);
    bids.push({ user: decode(m[1]).trim(), at: m[2], amount, kind });
  }

  const bidCount = stat("Bids");
  const canonicalUrl = html.match(/property="og:url" content="([^"]+)"/)?.[1];
  return {
    title,
    year,
    make,
    model,
    vin: dl.get("VIN") || undefined,
    mileage,
    transmission: dl.get("Transmission"),
    color: dl.get("Exterior Color"),
    interiorColor: dl.get("Interior"),
    location: dl.get("Location"),
    auctionType: dl.get("Auction Type"),
    sellerType: dl.get("Seller Type"),
    auctionEndDate: endedDate && !Number.isNaN(endedDate.getTime()) ? plausibleAuctionInstant(endedDate.toISOString()) : undefined,
    salePrice: soldPrice ?? finalBid,
    currentBid: live && (bidCount || bids.some((b) => b.kind === "bid")) ? num(band.get("Current bid")) : undefined,
    currency: lotCurrency(html, canonicalUrl),
    auctionOutcome: soldPrice ? "sold" : finalBid ? "reserve_not_met" : "ended_unknown",
    auctionLive: live,
    bidCount,
    viewCount: num(html.match(/([0-9,]+) views/)?.[1]),
    description: para ? text(para.replace(/<\/p>/g, "\n")).slice(0, 8000) : undefined,
    images,
    photosClaimed: num(html.match(/See all photos \(\s*(?:<!-- -->)?\s*(\d+)/)?.[1] ?? html.match(/See all photos \((\d+)\)/)?.[1]),
    reserveMet: /Reserve met/.test(html) ? true : /Reserve not met/i.test(html) ? false : undefined,
    bids,
    canonicalUrl,
  };
}
