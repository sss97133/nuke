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
  /** The price the page prints with the buyer's premium in it, and the premium the page states. */
  printedPrice: number | null; premiumPct: number | null;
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
    makeWhole: a.outcome?.makeWhole ?? null, printedPrice: printed.length === 1 ? printed[0] : null, premiumPct, sellerType: text(a.seller?.type),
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
 * The winning bid of a sold lot, and why it is withheld when it is. A deal made after the auction (acceptedOffer) or a sum the
 * house adds (makeWhole) can differ from the highest bid, and no such page has been seen yet. The printed price must be the bid plus the premium.
 */
export function dupontHammer(lot: DupontLot): { hammer: number | null; withheld: string | null } {
  const no = (withheld: string) => ({ hammer: null, withheld });
  if (lot.acceptedOffer) return no('sold through an accepted offer');
  if (lot.makeWhole != null) return no('the house states a make-whole');
  if (lot.highBid == null) return no('page states no bid');
  if (lot.printedPrice == null || lot.premiumPct == null) return no('page prints no single price or premium');
  if (Math.round(lot.highBid * (100 + lot.premiumPct) / 100) !== lot.printedPrice) return no('printed price is not the highest bid plus the premium');
  return { hammer: lot.highBid, withheld: null };
}
