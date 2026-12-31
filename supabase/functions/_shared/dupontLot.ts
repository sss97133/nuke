// duPont REGISTRY Live (live.dupontregistry.com) lot pages. Pure: no reads, no writes.
//
// The page carries the lot as one "auction" object in its flight stream: status, clocks, highest bid, outcome, VIN. So reading a
// lot needs no language model. The same page also lists other lots; only the object whose slug is in the address is this lot.
// Measured on 8 closed lots, 2026-12-31: the printed "Sold For ... Including Buyer's Premium" is the highest bid plus 5%, rounded.
// Bidder and seller names are on the page and are not returned here.
import { flightText } from './joopiterLot.ts';

export const DUPONT_ORIGIN = 'https://live.dupontregistry.com';
const LOT_PATH = /^\/auction\/([a-z0-9][a-z0-9-]*-(\d+))\/?$/;

export function canonicalDupontUrl(raw: string): string | null {
  try {
    const u = new URL(raw);
    const m = u.hostname === 'live.dupontregistry.com' ? LOT_PATH.exec(u.pathname) : null;
    return m ? `${DUPONT_ORIGIN}/auction/${m[1]}` : null;
  } catch { return null; }
}

/** The JSON object that starts at `at` in the stream. */
function objectAt(text: string, at: number): Record<string, any> | null {
  let depth = 0, quoted = false;
  for (let i = at; i < text.length; i++) {
    const c = text[i];
    if (quoted) { if (c === '\\') i++; else if (c === '"') quoted = false; continue; }
    if (c === '"') quoted = true;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) { try { return JSON.parse(text.slice(at, i + 1)); } catch { return null; } }
  }
  return null;
}

const iso = (ms: unknown) => (typeof ms === 'number' && Number.isFinite(ms) ? new Date(ms).toISOString() : null);
const text = (v: unknown) => (typeof v === 'string' && v.trim() && !v.startsWith('$') ? v.trim() : null);
const count = (v: unknown) => (Number.isInteger(v) && (v as number) >= 0 ? (v as number) : null);

export interface DupontLot {
  url: string; lotNumber: string; auctionId: string | null; title: string | null;
  year: number | null; make: string | null; model: string | null; vin: string | null;
  status: string; startsAt: string | null; endsAt: string; soldAt: string | null;
  highBid: number | null; bidCount: number | null; commentsCount: number | null; watchers: number | null; views: number | null;
  sold: boolean; unsold: boolean; acceptedOffer: boolean; makeWhole: unknown;
  /** The sold price the page prints, whether it says the buyer's premium is in it, and the premium the page states. */
  printedPrice: number | null; printedWithPremium: boolean; premiumPct: number | null;
  sellerType: string | null;
}

export function parseDupontLot(html: string, rawUrl: string): DupontLot | null {
  const url = canonicalDupontUrl(rawUrl);
  if (!url) return null;
  const slug = url.split('/').pop()!, stream = flightText(html);
  let a: Record<string, any> | null = null;
  for (const m of stream.matchAll(/"auction":\{/g)) {
    const o = objectAt(stream, m.index! + m[0].length - 1);
    if (o?.slug === slug && o.vehicle) { a = o; break; }
  }
  if (!a || typeof a.status !== 'string' || !iso(a.endTime)) return null;
  const v = a.vehicle, year = Number(v.year) || null, make = text(v.make), title = text(a.title);
  // vehicle.model carries the subtitle ("812 GTS | 4,433 Miles | ..."); the name is its first part.
  const model = text(String(v.model ?? '').split('|')[0]);
  const printed = [...new Set([...html.matchAll(/>Sold For \$([\d,]+)</g)].map((m) => Number(m[1].replaceAll(',', ''))))];
  const rates = /"buyerPremiumRates":(\[[^\]]*\])/.exec(stream);
  let premiumPct: number | null = null;
  try {
    const pcts = new Set((JSON.parse(rates?.[1] ?? '[]') as { percentage: number }[]).map((r) => r.percentage));
    if (pcts.size === 1) premiumPct = [...pcts][0];
  } catch { /* the page states no readable rate */ }
  return {
    url, lotNumber: LOT_PATH.exec(new URL(url).pathname)![2], auctionId: text(a.auctionId), title, year, make, model, vin: text(v.vin),
    status: a.status, startsAt: iso(a.startTime), endsAt: iso(a.endTime)!, soldAt: iso(a.outcome?.soldAt),
    highBid: a.highestBid?.amount > 0 ? Number(a.highestBid.amount) : null, bidCount: count(a.bidCount),
    commentsCount: count(a.commentsCount), watchers: count(a.watchers), views: count(a.views),
    sold: a.outcome?.vehicleSold === true, unsold: a.outcome?.vehicleUnsold === true, acceptedOffer: a.outcome?.acceptedOffer === true,
    makeWhole: a.outcome?.makeWhole ?? null, printedPrice: printed.length === 1 ? printed[0] : null,
    printedWithPremium: /Sold For[^<]{0,12}Including Buyer(?:&#x27;|&#39;|'|’)s Premium/.test(html), premiumPct, sellerType: text(a.seller?.type),
  };
}

/** Addresses of the lots the home page shows as open. */
export function openDupontLots(html: string): string[] {
  const stream = flightText(html), out = new Set<string>();
  for (const m of stream.matchAll(/\{"auctionId":/g)) {
    const o = objectAt(stream, m.index!);
    const url = o?.status === 'started' && typeof o.slug === 'string' ? canonicalDupontUrl(`${DUPONT_ORIGIN}/auction/${o.slug}`) : null;
    if (url) out.add(url);
  }
  return [...out];
}

export type DupontPhase = 'active' | 'closing' | 'sold' | 'unsold' | 'ended';

/** 'closing': past its end but not closed on the page yet. 'ended': closed, and the page does not say plainly how. */
export function dupontPhase(lot: DupontLot, now: Date): DupontPhase {
  if (lot.status === 'started') return Date.parse(lot.endsAt) > now.getTime() ? 'active' : 'closing';
  if (lot.status !== 'closed' || lot.sold === lot.unsold) return 'ended';
  return lot.sold ? 'sold' : 'unsold';
}

/**
 * What a sold lot cost: the figure the page prints, premium included, and the winning bid beside it. After an accepted offer the
 * printed price stands but the highest bid is not what was paid, so the hammer stays empty. A make-whole (a sum the house adds)
 * withholds both; no such page has been seen yet.
 */
export function dupontPrice(lot: DupontLot): { price: number | null; hammer: number | null; withheld: string | null } {
  const none = (withheld: string) => ({ price: null, hammer: null, withheld });
  if (lot.makeWhole != null) return none('the house states a make-whole');
  if (lot.printedPrice == null || !lot.printedWithPremium) return none('page prints no single sold price with its premium');
  const only = (withheld: string) => ({ price: lot.printedPrice, hammer: null, withheld: `hammer: ${withheld}` });
  if (lot.acceptedOffer) return only('sold through an accepted offer');
  if (lot.highBid == null || lot.premiumPct == null) return only('page states no bid or no premium');
  if (Math.round(lot.highBid * (100 + lot.premiumPct) / 100) !== lot.printedPrice) return only('highest bid plus the premium is not the printed price');
  return { price: lot.printedPrice, hammer: lot.highBid, withheld: null };
}
