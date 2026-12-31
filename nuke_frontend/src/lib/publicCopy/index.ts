/**
 * Public copy layer: what an anonymous (or any non-admin) visitor reads.
 *
 * Three rules, shared by every public surface (/auctions, the vehicle header, /check, comps):
 *  1. One identity string per car: `publicIdentity(vehicle)` -> "1970 Porsche 911T Targa".
 *  2. One cited number per fact: `publicFact(...)` returns the formatted value together with the one source that
 *     states it (name, link, as-of time), or null when there is no number or no source. Never show a bare number.
 *  3. No machine wording: `publicText(text)` returns null for copy that names readers, extractors, queues, jobs,
 *     snapshots, receipts, discovery, internal table names or job ids (`vehicle_labor_appraisal/20261125073000.1`).
 *
 * Admins keep the full operational view; gate it with `useIsPublicViewer()` (true unless the viewer is an admin).
 */
import { getVehicleIdentityParts, type VehicleIdentitySource } from '../../utils/vehicleIdentity';
import { formatCurrencyAmount } from '../../utils/currency';

/* ─── 1. Identity ─── */

/** Model/trim tokens that are placeholders a source wrote when it had no value; they never reach a public title. */
const PLACEHOLDER_TOKENS = new Set(['other', 'others', 'unknown', 'n/a', 'na', 'none', 'null', 'undefined', 'model', 'vehicle', '-', '—']);

/** Short all-capital makes that are acronyms and keep their capitals. */
const ACRONYM_MAKES = new Set(['BMW', 'MG', 'AMC', 'GMC', 'TVR', 'AC', 'DKW', 'NSU', 'BSA', 'KTM', 'MV', 'RUF', 'DMC', 'SSC', 'VW', 'GAZ', 'ZIL', 'AMG', 'BYD', 'NIO', 'JBA', 'TWR', 'GTA']);

/** "PORSCHE" -> "Porsche", "MERCEDES-BENZ" -> "Mercedes-Benz", "BMW" stays. Mixed-case input is left as written. */
export function publicMakeLabel(make: string | null | undefined): string {
  const m = String(make ?? '').trim();
  if (!m || m !== m.toUpperCase() || !/[A-Z]/.test(m)) return m;
  if (ACRONYM_MAKES.has(m)) return m;
  return m.toLowerCase().replace(/(^|[\s\-/&])([a-z])/g, (_, sep: string, c: string) => sep + c.toUpperCase());
}

export type PublicIdentityInput = VehicleIdentitySource & { listing_title?: string | null };

/**
 * One identity string per car: year, make, model and at most `maxDifferentiators` (default 2) differentiators such
 * as trim. Placeholder tokens ("Other", "Unknown") are dropped. Falls back to the listing title, then to "Vehicle".
 */
export function publicIdentity(v: PublicIdentityInput | null | undefined, opts: { maxDifferentiators?: number } = {}): string {
  if (!v) return 'Vehicle';
  const parts = getVehicleIdentityParts({ ...v, make: publicMakeLabel(v.make) }, { maxDifferentiators: opts.maxDifferentiators ?? 2 });
  const keep = (t: string) => !!t && !PLACEHOLDER_TOKENS.has(t.trim().toLowerCase());
  const words = [...parts.primary.filter(keep), ...parts.differentiators.filter(keep)];
  // Drop a token whose text the previous token already ends with ("911 911T" stays, "Targa Targa" collapses).
  const out: string[] = [];
  for (const w of words) if (!out.length || out[out.length - 1].toLowerCase() !== w.toLowerCase()) out.push(w);
  const hasModel = parts.primary.length >= 3 && keep(parts.primary[2]);
  if (!hasModel) {
    const listingTitle = publicText(String(v.listing_title ?? '').trim());
    if (listingTitle && listingTitle.length <= 80) return listingTitle;
  }
  return out.join(' ') || 'Vehicle';
}

/* ─── 2. Sources and cited numbers ─── */

const SOURCE_NAMES: Record<string, string> = {
  bat: 'Bring a Trailer', bringatrailer: 'Bring a Trailer',
  cars_and_bids: 'Cars & Bids', carsandbids: 'Cars & Bids', 'cars-and-bids': 'Cars & Bids',
  collecting_cars: 'Collecting Cars', 'collecting-cars': 'Collecting Cars',
  broad_arrow: 'Broad Arrow', 'broad-arrow': 'Broad Arrow',
  rmsothebys: "RM Sotheby's", gooding: 'Gooding Christie\u2019s', sbx: 'SBX Cars',
  barrettjackson: 'Barrett-Jackson', mecum: 'Mecum',
  ebay_motors: 'eBay Motors', ebay: 'eBay', 'ebay-motors': 'eBay Motors',
  pcarmarket: 'PCarMarket', purplewave: 'Purple Wave', hemmings: 'Hemmings', hagerty: 'Hagerty',
  carscom: 'Cars.com', autotrader: 'Autotrader', craigslist: 'Craigslist', facebook: 'Facebook Marketplace', facebook_marketplace: 'Facebook Marketplace',
  nzero: 'Nuke', nuke: 'Nuke',
};

const SOURCE_HOSTS: Array<[RegExp, string]> = [
  [/bringatrailer\.com$/, 'bat'], [/carsandbids\.com$/, 'cars_and_bids'], [/collectingcars\.com$/, 'collecting_cars'],
  [/broadarrowauctions\.com$/, 'broad_arrow'], [/rmsothebys\.com$/, 'rmsothebys'], [/goodingco\.com$/, 'gooding'],
  [/sbxcars\.com$/, 'sbx'], [/barrett-jackson\.com$/, 'barrettjackson'], [/mecum\.com$/, 'mecum'],
  [/ebay\.com$/, 'ebay_motors'], [/pcarmarket\.com$/, 'pcarmarket'], [/purplewave\.com$/, 'purplewave'],
  [/hemmings\.com$/, 'hemmings'], [/hagerty\.com$/, 'hagerty'],
];

/** The public name of a source, from its platform slug or, failing that, its URL host. Never returns a slug. */
export function publicSourceName(platform?: string | null, url?: string | null): string {
  const slug = String(platform ?? '').trim().toLowerCase();
  if (slug && SOURCE_NAMES[slug]) return SOURCE_NAMES[slug];
  if (url) {
    try {
      const host = new URL(url).hostname.toLowerCase().replace(/^www\./, '');
      for (const [re, key] of SOURCE_HOSTS) if (re.test(host)) return SOURCE_NAMES[key];
      return host;
    } catch { /* fall through */ }
  }
  return 'the source listing';
}

/** Google's favicon service for a listing's host (the same treatment /check uses for comps). */
export function publicSourceFavicon(url?: string | null): string | null {
  if (!url) return null;
  try {
    const host = new URL(url).hostname;
    return `https://www.google.com/s2/favicons?domain=${encodeURIComponent(host)}&sz=32`;
  } catch { return null; }
}

export type PublicFact = {
  /** What the number is, in plain words: "Current bid", "Sold for", "High bid". */
  label: string;
  /** The formatted number: "$45,000", "£16,050". */
  text: string;
  value: number;
  /** The one source that states it. */
  source: { name: string; url: string | null };
  /** When the source stated it, if known (ISO). */
  asOf: string | null;
  /** One line for a caption or a tooltip: "Current bid on Bring a Trailer, as of Dec 1, 7:35 AM". */
  citation: string;
};

/**
 * One cited number per fact. Returns null when the value is missing, not positive, or has no source, so a page
 * shows nothing rather than an unsourced number.
 */
export function publicFact(input: {
  label: string;
  amount: number | null | undefined;
  currency?: string | null;
  platform?: string | null;
  sourceUrl?: string | null;
  asOf?: string | null;
}): PublicFact | null {
  const { label, amount } = input;
  if (typeof amount !== 'number' || !Number.isFinite(amount) || amount <= 0) return null;
  if (!input.platform && !input.sourceUrl) return null;
  const name = publicSourceName(input.platform, input.sourceUrl);
  const text = formatCurrencyAmount(amount, { currency: input.currency ?? undefined, maximumFractionDigits: 0, minimumFractionDigits: 0 });
  const asOfMs = input.asOf ? Date.parse(input.asOf) : NaN;
  const asOf = Number.isFinite(asOfMs) ? new Date(asOfMs).toISOString() : null;
  const when = asOf ? `, as of ${new Date(asOf).toLocaleString('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })}` : '';
  return { label, text, value: amount, source: { name, url: input.sourceUrl ?? null }, asOf, citation: `${label} on ${name}${when}` };
}

/** "2d 4h left", "3h 12m left", "8m left", "Ended". Null when there is no clock. */
export function publicTimeLeft(endIso: string | null | undefined, now: number = Date.now()): string | null {
  if (!endIso) return null;
  const end = Date.parse(endIso);
  if (!Number.isFinite(end)) return null;
  const diff = end - now;
  if (diff <= 0) return 'Ended';
  const minutes = Math.floor(diff / 60_000), hours = Math.floor(minutes / 60), days = Math.floor(hours / 24);
  if (days > 0) return `${days}d ${hours % 24}h left`;
  if (hours > 0) return `${hours}h ${minutes % 60}m left`;
  return `${Math.max(1, minutes)}m left`;
}

/* ─── 3. No machine wording ─── */

const INTERNAL_WORDS = /\b(readers?|extractors?|extraction|extracted|queues?|queued|queueing|jobs?|snapshots?|receipts?|ingest\w*|pipelines?|cron|backfill\w*|discovery (?:enabled|failed|feeds?|attempts?|is blocked|disabled)|scrap(?:e|er|ers|ed|ing)|crawl\w*|polled|polling|provenance pending|landing unverified|coverage unverified|inventory check)\b/i;
/** snake_case identifiers (table, function or job names) and job ids such as `name/20261125073000.1`. */
const INTERNAL_IDENTIFIER = /\b[a-z][a-z0-9]*_[a-z0-9_]+\b|\b\w+\/\d{10,}(?:\.\d+)?\b/;

/** True when text names Nuke's machinery rather than the car or the market. */
export function isInternalCopy(text: string | null | undefined): boolean {
  const t = String(text ?? '');
  return INTERNAL_WORDS.test(t) || INTERNAL_IDENTIFIER.test(t);
}

/** The text as written when it is fit for a public reader, else null. */
export function publicText(text: string | null | undefined): string | null {
  const t = String(text ?? '').trim();
  if (!t || isInternalCopy(t)) return null;
  return t;
}
