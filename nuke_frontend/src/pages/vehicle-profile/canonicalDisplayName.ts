import { COLORS_LOWER, MAKES_LOWER } from '../../lib/search/dictionaries';
import { getVehicleIdentityTokens, sanitizeIdentityToken, type VehicleIdentitySource, type VehicleIdentityToken } from '../../utils/vehicleIdentity';
import { cleanListingishTitle, escapeRegExp } from './vehicleHeaderUtils';

/** Listing prose and titles the header can use to name the car without inventing a trim or body. */
export type ListingDisplayContext = {
  listingTitle?: string | null;
  batListingTitle?: string | null;
  description?: string | null;
  bodyStyle?: string | null;
  auctionOutcome?: string | null;
  reserveStatus?: string | null;
  saleStatus?: string | null;
};

const BODY_STYLES = [
  'landaulet', 'shooting brake', 'convertible', 'cabriolet', 'speedster', 'roadster',
  'targa', 'spyder', 'spider', 'fastback', 'hatchback', 'coupe', 'coupé', 'sedan',
  'saloon', 'wagon', 'estate', 'limousine', 'pickup', 'van',
];

const TRANSMISSION_TAIL = /\s+(?:\d+\s*[-\s]*speed(?:\s+(?:manual|automatic|auto|pdk|tiptronic|dct|cvt))?|(?:manual|automatic)\b|pdk)\s*$/i;
const MARK_RE = /\bmark\s*([ivxlcdm]+|\d+)\b/gi;
const LEAD_STOP = /\s+(?:is|was|has|will|features|spent|received|sold|offered|finished|powered|purchased|imported|refurbished|built|produced|acquired|comes|remains|underwent|represents|in\s+original\s+condition)\b/i;

function norm(value: string): string {
  return value.trim().toLowerCase().replace(/\s+/g, ' ');
}

function uniq(values: Array<string | null | undefined>): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const value of values) {
    const text = String(value ?? '').trim();
    if (!text) continue;
    const key = norm(text);
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(text);
  }
  return out;
}

/** Keep the year and make; drop mileage, site tails, and other listing boilerplate. */
export function cleanSourceTitle(raw: string | null | undefined): string {
  let s = String(raw ?? '').trim();
  if (!s) return '';
  s = s.split('|')[0].trim();
  s = s.replace(/\bon\s+BaT\s+Auctions\b/gi, '').replace(/\bBaT\s+Auctions\b/gi, '').replace(/\bBring\s+a\s+Trailer\b/gi, '').trim();
  s = s.replace(/\(\s*Lot\s*#.*?\)\s*/gi, ' ').replace(/\bending\b[\s\S]*$/i, '').trim();
  s = s.replace(/^\s*\d{1,3}(?:,\d{3})?\s*[kK]\s*[-\s]*[Mm]ile[s]?\s+/i, '').trim();
  s = s.replace(/^\s*\d{1,3}(?:,\d{3})+\s*[-\s]*[Mm]ile[s]?\s+/i, '').trim();
  s = s.replace(/\s+/g, ' ').trim().replace(/[-\u2013\u2014]\s*$/g, '').trim();
  return s.length > 80 ? '' : s;
}

/** The listing's opening "This 1995 Porsche 911 Carrera RS is…" identity, when that sentence is present. */
export function listingLeadName(description: string | null | undefined): string | null {
  const text = String(description ?? '').replace(/\s+/g, ' ').trim();
  if (!text) return null;
  const start = text.match(/^this\s+((?:19|20)\d{2}\b.+)$/i);
  if (!start) return null;
  const rest = start[1];
  const stop = rest.search(LEAD_STOP);
  const lead = (stop > 0 ? rest.slice(0, stop) : rest).trim().replace(/[,\s]+$/, '');
  if (lead.length < 8 || lead.length > 80 || /,\s+known\s+as\b/i.test(lead)) return null;
  return lead;
}

function bodyStylesIn(text: string): string[] {
  const lower = norm(text);
  return BODY_STYLES.filter(style => new RegExp(`\\b${escapeRegExp(style)}s?\\b`, 'i').test(lower));
}

function marksIn(text: string): string[] {
  return [...text.matchAll(MARK_RE)].map(match => `mark ${String(match[1]).toLowerCase()}`);
}

function styleFamily(style: string): string {
  const s = norm(style).replace(/é/g, 'e').replace(/s$/, '');
  if (['convertible', 'cabriolet', 'cabrio'].includes(s)) return 'convertible';
  if (['spyder', 'spider'].includes(s)) return 'spider';
  return s;
}

function stylesConflict(a: string[], b: string[]): boolean {
  const left = new Set(a.map(styleFamily));
  const right = [...new Set(b.map(styleFamily))];
  return right.some(style => left.size > 0 && !left.has(style) && [...left].some(other => other !== style));
}

function preferredStyle(listingStyles: string[], descriptionStyles: string[], recorded?: string | null): string | null {
  const agreed = listingStyles.map(styleFamily).filter(style => descriptionStyles.map(styleFamily).includes(style));
  if (agreed.length) return agreed[0];
  if (descriptionStyles.length && !listingStyles.length) return styleFamily(descriptionStyles[0]);
  if (listingStyles.length && !descriptionStyles.length) return styleFamily(listingStyles[0]);
  if (descriptionStyles.length) return styleFamily(descriptionStyles[0]);
  if (recorded) {
    const hit = bodyStylesIn(recorded);
    if (hit.length) return styleFamily(hit[0]);
  }
  return listingStyles[0] ? styleFamily(listingStyles[0]) : null;
}

function preferredMark(listingMarks: string[], descriptionMarks: string[]): string | null {
  const agreed = listingMarks.filter(mark => descriptionMarks.includes(mark));
  if (agreed.length) return agreed[0];
  if (descriptionMarks.length === 1 && !listingMarks.length) return descriptionMarks[0];
  if (listingMarks.length === 1 && !descriptionMarks.length) return listingMarks[0];
  if (descriptionMarks.length === 1) return descriptionMarks[0];
  if (listingMarks.length === 1) return listingMarks[0];
  return null;
}

function applyPreferredTokens(name: string, mark: string | null, style: string | null): string {
  let s = name;
  if (mark) {
    const written = mark.replace(/^mark\s+/i, 'Mark ').replace(/\b(iv|vi{0,3}|i{1,3}|x+)\b/i, m => m.toUpperCase());
    if (/\bmark\s*([ivxlcdm]+|\d+)\b/i.test(s)) s = s.replace(/\bmark\s*([ivxlcdm]+|\d+)\b/i, written);
  }
  if (style) {
    const label = style === 'coupe' ? 'Coupe' : style === 'convertible' ? 'Convertible' : style.charAt(0).toUpperCase() + style.slice(1);
    const current = bodyStylesIn(s);
    if (current.length) {
      if (styleFamily(current[0]) !== style) {
        s = s.replace(new RegExp(`\\b${escapeRegExp(current[0])}s?\\b`, 'i'), label);
      }
    }
  }
  return s.replace(/\s+/g, ' ').trim();
}

function stripTransmissionTail(model: string): string {
  return model.replace(TRANSMISSION_TAIL, '').trim();
}

/** Prefer the recorded model when normalization dropped the trim or invented a conflicting one. */
export function preferSpecificModel(model: string, normalized: string): string {
  const recorded = sanitizeIdentityToken(model);
  const short = sanitizeIdentityToken(normalized);
  if (!short) return recorded;
  if (!recorded) return short;
  if (norm(recorded) === norm(short)) return recorded;
  if (norm(recorded).includes(norm(short))) return recorded;
  if (norm(short).includes(norm(recorded))) return short;
  return recorded;
}

// A paint name can precede both the mileage and the year. Only remove the
// lead when the remainder starts with this record's year, make and model.
function identityTitle(title: string, year: number | null, make: string, model: string): string {
  if (!year || !make || !model) return title;
  const paint = title.match(/^Individual (?:[A-Za-z]+ ){0,2}([A-Za-z]+), (?=\d{1,3}(?:k|,\d{3})[- ]miles? )/i);
  if (!paint || !COLORS_LOWER.has(paint[1].toLowerCase()) ||
      /\b(replica|recreation|tribute|clone|style)\b/i.test(paint[0])) return title;
  const remainder = cleanSourceTitle(title.slice(paint[0].length));
  const recorded = norm(`${year} ${make} ${model}`);
  return (norm(remainder) + ' ').startsWith(recorded + ' ') ? remainder : title;
}

// A badge can be recorded as the make and also start a trim. Require
// the entire title to agree before separating "Ford Mustang Shelby GT/SC"
// into its three actions. A marque such as Lincoln Continental stays intact.
function splitBadgedTrim(title: string, year: number | null, make: string, model: string, trim: string) {
  if (!year || !make || !model || !norm(trim).startsWith(norm(make) + ' ')) return null;
  const suffix = new RegExp(`^${year} (.+?) (${escapeRegExp(model)}) ${escapeRegExp(trim)}$`, 'i');
  const match = stripTransmissionTail(title).match(suffix);
  if (!match || !MAKES_LOWER.has(norm(match[1])) || norm(match[1]) === norm(make)) return null;
  return { year: String(year), make: match[1], model: match[2] };
}

function splitYearMakeModel(fullName: string, recordedMake: string | null, year?: number | null): { year: string | null; make: string; model: string } {
  const cleaned = cleanListingishTitle(fullName, year ?? null, null);
  const yearMatch = fullName.trim().match(/^(19|20)\d{2}\b/);
  const yearStr = year != null ? String(year) : yearMatch?.[0] ?? null;
  let rest = cleaned;
  const make = String(recordedMake ?? '').trim();
  if (make) {
    const match = fullName.trim().replace(/^(?:19|20)\d{2}\s+/, '').match(new RegExp(`^(.*?\\b)${escapeRegExp(make)}\\b`, 'i'));
    if (match) {
      const makePhrase = match[0].trim();
      rest = sanitizeIdentityToken(cleanListingishTitle(fullName, year ?? null, makePhrase) || rest, { year: year ?? null, make: makePhrase });
      return { year: yearStr, make: makePhrase, model: stripTransmissionTail(rest) };
    }
    rest = sanitizeIdentityToken(rest, { year: year ?? null, make });
  }
  return { year: yearStr, make, model: stripTransmissionTail(rest) };
}

function sourceConflicts(seriesOrTrim: string, model: string, allowedStyle: string | null, allowedMark: string | null): boolean {
  const text = seriesOrTrim;
  if (allowedStyle && stylesConflict(allowedStyle ? [allowedStyle] : [], bodyStylesIn(text))) return true;
  if (allowedMark && marksIn(text).length && !marksIn(text).includes(allowedMark)) return true;
  if (norm(model) && (norm(text) === norm(model) || norm(model).includes(norm(text)))) return true;
  // Decoder families like "Corvette & Convertible" are not a trim.
  if (/&/.test(text) && bodyStylesIn(text).length) return true;
  return false;
}

export function isReserveNotMet(listing?: ListingDisplayContext | null): boolean {
  if (!listing) return false;
  const sale = String(listing.saleStatus ?? '').trim().toLowerCase();
  if (sale === 'auction_live' || sale === 'live' || sale === 'active') return false;
  return [listing.auctionOutcome, listing.reserveStatus]
    .map(value => String(value ?? '').trim().toLowerCase())
    .some(value => value === 'reserve_not_met' || value === 'rnm');
}

/** Keep a live bid label; otherwise name an unsold high bid "Reserve not met". */
export function displayPriceLabel(priceLabel: string | null | undefined, listing?: ListingDisplayContext | null): string | null | undefined {
  if (!isReserveNotMet(listing)) return priceLabel;
  if (!priceLabel || /^current bid$/i.test(priceLabel)) return priceLabel;
  if (/high bid/i.test(priceLabel) || /^recorded price$/i.test(priceLabel)) return 'Reserve not met';
  return priceLabel;
}

export type CanonicalDisplayParts = {
  year: string | null;
  make: string;
  model: string;
  source: VehicleIdentitySource;
};

/** One display name: the listing title, checked against the description, else the specific recorded model. */
export function canonicalDisplayParts(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null): CanonicalDisplayParts {
  const yearNum = typeof identity.year === 'number' ? identity.year
    : typeof identity.year === 'string' ? Number.parseInt(identity.year, 10) : null;
  const year = Number.isFinite(yearNum as number) ? yearNum as number : null;
  const recordedMake = String(identity.make ?? '').trim();
  const recordedModel = preferSpecificModel(String(identity.model ?? ''), String(identity.normalized_model ?? ''));
  const titles = uniq([listing?.listingTitle, listing?.batListingTitle].map(cleanSourceTitle))
    .map(title => identity.is_replica ? title : identityTitle(title, year, recordedMake, recordedModel));
  const lead = listingLeadName(listing?.description);
  const titleText = titles.join(' ');
  const descriptionText = String(listing?.description ?? '');
  const listingStyles = bodyStylesIn([titleText, lead].filter(Boolean).join(' '));
  const descriptionStyles = bodyStylesIn(lead || descriptionText.slice(0, 280));
  const style = preferredStyle(listingStyles, descriptionStyles, listing?.bodyStyle || recordedModel);
  const mark = preferredMark(marksIn([titleText, lead].filter(Boolean).join(' ')), marksIn(lead || descriptionText.slice(0, 280)));

  const preferredName = titles[0] || lead || (year && recordedMake && recordedModel ? `${year} ${recordedMake} ${recordedModel}` : recordedModel);
  const corrected = applyPreferredTokens(preferredName, mark, style);
  const trim = String(identity.trim ?? '').trim();
  const split = splitBadgedTrim(corrected, year, recordedMake, recordedModel, trim)
    ?? splitYearMakeModel(corrected, recordedMake, year);
  const model = split.model || recordedModel;
  const make = split.make || recordedMake;
  const yearToken = split.year || (year != null ? String(year) : null);

  const series = String(identity.series ?? '').trim();
  const next: VehicleIdentitySource = {
    ...identity,
    year: yearToken ?? identity.year,
    make,
    model,
    normalized_model: model,
    series: series && sourceConflicts(series, model, style, mark) ? null : identity.series,
    trim: trim && sourceConflicts(trim, model, style, mark) ? null : identity.trim,
  };
  return { year: yearToken, make, model, source: next };
}

export function canonicalIdentityTokens(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null) {
  const parts = canonicalDisplayParts(identity, listing);
  return getVehicleIdentityTokens(parts.source, { transmissionStrategy: 'never' });
}

export function canonicalVehicleTitle(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null): string {
  const tokens = canonicalIdentityTokens(identity, listing);
  return [...tokens.primary, ...tokens.differentiators].map((token: VehicleIdentityToken) => token.value).join(' ').trim();
}
