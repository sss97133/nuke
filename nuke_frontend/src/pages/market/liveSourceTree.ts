// The live source tree: every source with listings open now, by kind of source (live_source_tree), and one source's open
// listings (live_source_listings_read). No source is named here: names, order and counts are the readers'. Decoding is
// tolerant: a missing list is [], a missing count 0, and a payload without groups is no tree.
import { supabase } from '../../lib/supabase';

export type LiveSource = {
  slug: string; name: string; logoUrl: string | null; businessType: string | null;
  live: number; bidding: number; upcoming: number; undated: number; preferred: number; new24h: number;
  lastLanded: string | null;
  /** Nothing new for longer than this source usually goes. */
  late: boolean;
};
export type QuietSource = { slug: string; name: string; lastLanded: string | null };
export type ElsewhereSource = { slug: string; name: string; lots: number };
export type LiveGroup = {
  species: string; label: string; live: number; preferred: number;
  sources: LiveSource[]; quiet: QuietSource[]; elsewhere: ElsewhereSource[];
};
export type LiveTree = { asOf: string; foldedAt: string | null; live: number; preferred: number; sources: number; quiet: number; groups: LiveGroup[] };

export type LiveListingKind = 'ask' | 'bidding' | 'upcoming';
export type LiveListing = {
  eventId: string; vehicleId: string; year: number | null; make: string; model: string | null; kind: LiveListingKind;
  price: number | null; currency: string | null; preferred: boolean; listedAt: string | null; endsAt: string | null; seenAt: string | null;
  place: string | null; imageUrl: string | null; listingUrl: string | null;
};
export type LiveMake = { make: string; n: number; preferred: number };
export type LiveListings = { total: number; page: number; pageSize: number; makes: LiveMake[]; rows: LiveListing[] };
export type LiveSort = 'preferred' | 'newest';

type Obj = Record<string, unknown>;
const obj = (x: unknown): Obj | null => (x && typeof x === 'object' && !Array.isArray(x) ? x as Obj : null);
const objs = (x: unknown): Obj[] => (Array.isArray(x) ? x.map(obj).filter((o): o is Obj => !!o) : []);
const str = (x: unknown) => (typeof x === 'string' && x.trim() ? x : null);
const num = (x: unknown) => {
  const n = typeof x === 'number' ? x : typeof x === 'string' && x.trim() ? Number(x) : NaN;
  return Number.isFinite(n) ? n : null;
};
const web = (x: unknown) => { const s = str(x); return s && /^https?:\/\/\S+$/i.test(s) ? s : null; };

/** What people call each kind of source. A kind added later reads by the registry's own label. */
const GROUP_WORDS: Record<string, string> = {
  auth_walled_marketplace: 'Marketplaces', classifieds: 'Classifieds', timed_auction: 'Online auctions',
  block_house: 'Auction houses', dealer: 'Dealers', aggregator: 'Listing sites',
};

export function parseLiveTree(value: unknown): LiveTree | null {
  const v = obj(value);
  if (!v || !Array.isArray(v.groups) || !str(v.as_of)) return null;
  const groups = objs(v.groups).flatMap((g): LiveGroup[] => {
    const species = str(g.species);
    if (!species) return [];
    const named = (x: unknown) => objs(x).filter((s) => str(s.slug) && str(s.name));
    return [{
      species, label: GROUP_WORDS[species] ?? str(g.label) ?? species, live: num(g.live) ?? 0, preferred: num(g.preferred) ?? 0,
      sources: named(g.sources).map((s) => ({
        slug: s.slug as string, name: s.name as string, businessType: str(s.business_type),
        logoUrl: str(s.logo_url)?.replace(/^https:\/\/nuke\.ag\/source-logos\//, '/source-logos/') ?? null,
        live: num(s.live) ?? 0, bidding: num(s.bidding) ?? 0, upcoming: num(s.upcoming) ?? 0, undated: num(s.undated) ?? 0,
        preferred: num(s.preferred) ?? 0, new24h: num(s.new_24h) ?? 0, lastLanded: str(s.last_landed), late: s.late === true,
      })),
      quiet: named(g.quiet).map((s) => ({ slug: s.slug as string, name: s.name as string, lastLanded: str(s.last_landed) })),
      elsewhere: named(g.elsewhere).map((s) => ({ slug: s.slug as string, name: s.name as string, lots: num(s.lots) ?? 0 })),
    }];
  });
  return {
    asOf: v.as_of as string, foldedAt: str(v.folded_at), live: num(v.live) ?? 0, preferred: num(v.preferred) ?? 0,
    sources: num(v.sources) ?? 0, quiet: num(v.quiet) ?? 0, groups,
  };
}

export function parseLiveListings(value: unknown): LiveListings | null {
  const v = obj(value);
  if (!v || !Array.isArray(v.rows)) return null;
  const rows = objs(v.rows).flatMap((r): LiveListing[] => {
    const eventId = str(r.event_id), vehicleId = str(r.vehicle_id), make = str(r.make);
    if (!eventId || !vehicleId || !make) return [];
    return [{
      eventId, vehicleId, make, year: num(r.year), model: str(r.model),
      kind: r.kind === 'bidding' || r.kind === 'upcoming' ? r.kind : 'ask',
      price: num(r.price), currency: str(r.currency), preferred: r.preferred === true, listedAt: str(r.listed_at), endsAt: str(r.ends_at),
      seenAt: str(r.seen_at), place: str(r.place), imageUrl: web(r.image_url), listingUrl: web(r.listing_url),
    }];
  });
  return {
    total: num(v.total) ?? 0, page: num(v.page) ?? 1, pageSize: num(v.page_size) ?? 12, rows,
    makes: objs(v.makes).flatMap((m) => (str(m.make) ? [{ make: m.make as string, n: num(m.n) ?? 0, preferred: num(m.preferred) ?? 0 }] : [])),
  };
}

/** The counts the sources table prints as live, by source key, so the table and the tree never disagree. */
export function liveCounts(tree: LiveTree): Record<string, number> {
  const out: Record<string, number> = {};
  for (const g of tree.groups) {
    for (const s of g.quiet) out[sourceKey(s.slug)] = 0;
    for (const s of g.elsewhere) out[sourceKey(s.slug)] = s.lots;
    for (const s of g.sources) out[sourceKey(s.slug)] = s.live;
  }
  return out;
}
export const sourceKey = (slug: string) => slug.toLowerCase().replace(/[^a-z0-9]/g, '');

let held: { at: number; read: Promise<LiveTree | null> } | null = null;
/** The line at the top of the market page and the tree below it share one read; a failed read is never held. */
export function readLiveTree(now = Date.now()): Promise<LiveTree | null> {
  if (held && now - held.at < 60_000) return held.read;
  const read = (async () => {
    const { data, error } = await supabase.rpc('live_source_tree');
    return error ? null : parseLiveTree(data);
  })();
  const mine = { at: now, read };
  held = mine;
  const drop = () => { if (held === mine) held = null; };
  read.then((t) => { if (!t) drop(); }, drop);
  return read;
}
export function clearLiveTree() { held = null; }
export async function readLiveListings(source: string, make: string | null, sort: LiveSort, page: number): Promise<LiveListings | null> {
  const { data, error } = await supabase.rpc('live_source_listings_read', { p_source: source, p_make: make, p_sort: sort, p_page: page });
  return error ? null : parseLiveListings(data);
}

const count = (n: number) => Math.round(n).toLocaleString('en-US');
const day = (iso: string) => {
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
};
const dayYear = (iso: string) => {
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
};

/** What a source has open, in words: ads are for sale, lots are open for bids or still to come. */
export function openWords(s: LiveSource): string {
  const asks = s.live - s.bidding - s.upcoming;
  return [
    asks > 0 ? `${count(asks)} for sale` : null,
    s.bidding > 0 ? `${count(s.bidding)} open for bids` : null,
    s.upcoming > 0 ? `${count(s.upcoming)} coming up` : null,
  ].filter(Boolean).join(', ');
}
/** How fresh the source is: what landed in the last day, or the day the last one did. */
export function freshWords(s: LiveSource): string {
  if (s.late && s.lastLanded) return `nothing new since ${day(s.lastLanded)}`;
  if (s.new24h > 0) return `${count(s.new24h)} new in 24 h`;
  return s.lastLanded ? `last new ${day(s.lastLanded)}` : '';
}
export function quietWords(s: QuietSource): string {
  return s.lastLanded ? `last listing ${dayYear(s.lastLanded)}` : 'no listing recorded';
}
export function priceWords(r: LiveListing): string {
  if (r.price == null || r.price <= 0) return r.kind === 'upcoming' ? 'No price yet' : r.kind === 'bidding' ? 'No bids recorded' : 'No price shown';
  const usd = !r.currency || r.currency.toUpperCase() === 'USD';
  const amount = usd ? `$${count(r.price)}` : `${r.currency!.toUpperCase()} ${count(r.price)}`;
  return r.kind === 'ask' ? `Asking ${amount}` : `Bid ${amount}`;
}
/** An ad with no end is open as of the last time it was seen, so it says when that was, never "now". */
export function whenWords(r: LiveListing): string {
  if (r.kind === 'upcoming') return r.endsAt ? `Sale by ${day(r.endsAt)}` : 'Sale day not recorded';
  if (r.endsAt) return `Ends ${day(r.endsAt)}`;
  return r.seenAt ? `Last seen ${day(r.seenAt)}` : '';
}
