export const presetSlug = 'cheap-running-5k-7k';
export const runningCars = '/search?band=' + presetSlug + '&from=1960&through=1991&condition=driving';
export const sources = ['craigslist', 'facebook_marketplace'] as const;
export type ClassifiedSource = typeof sources[number];
export interface Preset {
  price_min: number; price_max: number; year_min: number | null; year_max: number | null;
  query_text: string | null; sources: ClassifiedSource[]; require_running: boolean; exclude_needs_work: boolean;
}
export interface Criteria {
  min: number; max: number; from: number | null; through: number | null; words: string; state: string;
  source: ClassifiedSource | 'both'; condition: 'driving' | 'running' | 'any'; excludeWork: boolean;
  photos: boolean; sort: 'rank' | 'newest' | 'lowest'; days: number | null;
}
export interface Listing {
  vehicle_id: string; year: number | null; make: string | null; model: string | null; trim: string | null;
  city: string | null; state: string | null; listing_location?: string | null;
  latitude: number | null; longitude: number | null;
  mileage: number | null; primary_image_url: string | null; listing_url: string; discovery_source: ClassifiedSource;
  listing_started_at: string | null; listing_clock_source: string; display_price: number; asking_price: number;
  price_source: string; last_recorded_at: string; native_listing_id: string; listing_event_id: string; listing_status: string;
  running_phrase: string | null; condition_field: string | null; driving_phrase: string | null;
  odometer_phrases?: string[] | null;
  concern_phrase: string | null; negotiation_phrase: string | null; total_count: number;
  needs_work: boolean; parts_or_bait: boolean; title_issue: boolean; needs_tires: boolean;
}

export const price = (amount: number) => '$' + Number(amount).toLocaleString('en-US', { maximumFractionDigits: 0 });
const postedFields = new Set(['vehicles.listing_posted_at','marketplace_listings.listing_created_at','vehicle_events.metadata.listing_posted_at']);
export const isPosted = (row: Listing) => postedFields.has(row.listing_clock_source);
export function dateLabel(iso: string | null, now = new Date()) {
  if (!iso) return '';
  const d = new Date(iso);
  if (!Number.isFinite(d.getTime())) return '';
  return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', ...(d.getFullYear() !== now.getFullYear() && { year: 'numeric' }) });
}
export function timeLabel(iso: string | null, now = new Date()) {
  if (!iso) return '';
  const age = Math.floor((now.getTime() - Date.parse(iso)) / 60000);
  if (age >= 0 && age < 60) return age < 1 ? 'just now' : age + 'm ago';
  if (age >= 60 && age < 1440) return Math.floor(age / 60) + 'h ago';
  return dateLabel(iso, now);
}

const integer = (p: URLSearchParams, name: string, fallback: number | null): number | null => {
  const raw = p.get(name);
  if (raw === null) return fallback;
  if (raw === 'all') return null;
  return /^\d{1,9}$/.test(raw) ? Number(raw) : NaN;
};
const value = <T extends string>(raw: string | null, values: readonly T[], fallback: T) =>
  values.find(x => x === raw) ?? fallback;

export function criteria(p: URLSearchParams, saved: Preset): Criteria {
  const days = integer(p, 'days', null);
  const state = (p.get('state') ?? '').toUpperCase();
  return {
    min: integer(p,'min',saved.price_min) ?? NaN, max: integer(p,'max',saved.price_max) ?? NaN,
    from: integer(p,'from',saved.year_min), through: integer(p,'through',saved.year_max),
    words: (p.get('model') ?? saved.query_text ?? '').trim().slice(0,80),
    state: /^[A-Z]{2}$/.test(state) ? state : '',
    source: value(p.get('source'), [...sources, 'both'], saved.sources.length === 1 ? saved.sources[0] : 'both'),
    condition: value(p.get('condition'), ['driving','running','any'], saved.require_running ? 'running' : 'any'),
    excludeWork: p.has('work') ? p.get('work') !== 'include' : saved.exclude_needs_work,
    photos: p.get('photos') === 'yes', days: days && [1,3,7,30].includes(days) ? days : null,
    sort: value(p.get('sort'), ['rank','newest','lowest'], 'rank'),
  };
}
export function validation(c: Criteria) {
  if (![c.min,c.max].every(n => Number.isSafeInteger(n) && n > 0 && n <= 999999999) || c.min > c.max)
    return 'Use positive whole dollar amounts. The upper price must be at least the lower price.';
  if ([c.from,c.through].some(n => n !== null && (!Number.isInteger(n) || n < 1800 || n > new Date().getFullYear() + 2))
    || (c.from !== null && c.through !== null && c.from > c.through)) return 'Check the years, or leave them blank for any year.';
  return null;
}

export function asParams(c: Criteria, map: boolean) {
  const p = new URLSearchParams({ band: presetSlug, min: String(c.min), max: String(c.max),
    from: String(c.from ?? 'all'), through: String(c.through ?? 'all'), condition: c.condition,
    source: c.source, work: c.excludeWork ? 'exclude' : 'include' });
  if (c.state) p.set('state',c.state);
  if (c.words) p.set('model',c.words);
  if (c.photos) p.set('photos','yes');
  if (c.days) p.set('days',String(c.days));
  if (c.sort !== 'rank') p.set('sort',c.sort);
  if (map) p.set('view','map');
  return p;
}

export const pageSize = 80;
export function queryFor(c: Criteria, offset: number, asOf: number) {
  return {
    p_price_min:c.min, p_price_max:c.max, p_sources:c.source === 'both' ? [...sources] : [c.source],
    p_year_min:c.from, p_year_max:c.through, p_query:c.words || null, p_require_running:c.condition !== 'any',
    p_exclude_needs_work:c.excludeWork, p_limit:pageSize, p_offset:offset, p_state:c.state || null,
    p_sort:c.sort, p_photos_only:c.photos, p_require_driving:c.condition === 'driving',
    p_posted_since:c.days ? new Date(asOf - c.days * 86400000).toISOString() : null,
  };
}

export function sourcePage(row: Listing) {
  try {
    const u = new URL(row.listing_url);
    if (u.protocol !== 'https:' || u.port || u.username || u.password) return null;
    if (row.discovery_source === 'craigslist' && /(^|\.)craigslist\.org$/.test(u.hostname) &&
        (/^\/view\/d\/[^/]+\/[a-zA-Z0-9]+\/?$/.test(u.pathname) || /\/\d{6,12}\.html\/?$/.test(u.pathname))) return u.href;
    if (row.discovery_source === 'facebook_marketplace' && /^(www\.)?facebook\.com$/.test(u.hostname) &&
        /^\/marketplace\/item\/\d+\/?$/.test(u.pathname)) return u.href;
  } catch { /* Missing or non-web source. */ }
  return null;
}

export function admitted(rows: Listing[], c: Criteria) {
  if (!Array.isArray(rows) || rows.some(r => !r.listing_event_id || !r.native_listing_id || !sourcePage(r)
    || r.listing_status !== 'active' || r.price_source !== 'asking_price' || !(r.display_price > 0)
    || r.display_price !== r.asking_price || r.display_price < c.min || r.display_price > c.max
    || (c.condition !== 'any' && !r.running_phrase) || (c.condition === 'driving' && !r.driving_phrase)
    || (c.excludeWork && (r.parts_or_bait || r.needs_work)))) {
    throw Error('Could not confirm the ads in this search.');
  }
  return rows;
}

// The same ad can move to another page between reads. Never count that
// presentation twice, and never conflate two distinct ads on the same car.
export function distinctPages(pages: Listing[][]) {
  const ids = new Set<string>(), urls = new Set<string>();
  return pages.flat().filter(row => {
    const key = row.discovery_source + '/' + row.native_listing_id;
    const url = row.listing_url.split(/[?#]/)[0].replace(/\/$/,'');
    if (ids.has(key) || urls.has(url)) return false;
    ids.add(key); urls.add(url);
    return true;
  });
}
// Same common odometer placeholders as pricing_deal_gate and pricing_v3.
// Withhold pattern values from the card. The listing stays available.
// An explicit, different dollar ask comes from the seller's words. Keep
// the current listing price attached to the original seller link.
export function priceConflict({negotiation_phrase, display_price}: Pick<Listing,'negotiation_phrase'|'display_price'>) {
  const dollars = negotiation_phrase?.match(/\$ *([0-9,]+)/)?.[1];
  return !!dollars && Number(dollars.replaceAll(',', '')) !== display_price;
}

export function odometerNotes(row: Pick<Listing,'odometer_phrases'|'concern_phrase'>): string[] {
  const notes = row.odometer_phrases ?? [];
  const condition = row.concern_phrase?.toLowerCase();
  // One ad can have a checkbox and the same warning in the seller's prose.
  return notes.filter(phrase => phrase.toLowerCase() !== condition &&
    !(phrase.toLowerCase() === 'odometer rolled over' && condition?.includes('(rolled over)')));
}

export function mileageLabel(value: number | null, year: number | null, concern?: string | null,
  notes?: string[] | null) {
  // The reading cannot stand alone when the seller qualifies it.
  if (notes?.length || /rolled over/i.test(concern ?? '')) return '';
  if (!value || value < 1 || value >= 2000000 || !Number.isInteger(value) ||
      [11111,12345,99999,111111,123456,999999,1010101,1234567].includes(value) ||
      (value <= 1000 && year && year < new Date().getFullYear() - 2)) return '';
  return value.toLocaleString('en-US') + ' mi';
}
