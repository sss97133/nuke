import { COLORS_LOWER, MAKES_LOWER, MAKE_ALIASES } from '../../lib/search/dictionaries';
import { getVehicleIdentityTokens, sanitizeIdentityToken, type VehicleIdentitySource, type VehicleIdentityToken } from '../../utils/vehicleIdentity';
import { cleanListingishTitle, escapeRegExp } from './vehicleHeaderUtils';

/** Listing prose and titles the header can use to name the car without inventing a trim or body. */
export type ListingDisplayContext = {
  listingTitle?: string | null;
  batListingTitle?: string | null;
  description?: string | null;
  bodyStyle?: string | null;
  color?: string | null;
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

// An auction heading can describe ownership, mileage or a modification
// before naming the car. These words belong to the listing, not the make.
function listingQualifier(text: string): boolean {
  if (!text || /\b(?:19|20)\d{2}\b/.test(text)) return false;
  const distance = /^\d{1,3}(?:k|,\d{3})?[- ](?:mile|kilometer)s?$/i;
  const owner = /^(?:(?:original|one)-owner|single-family-owned|\d{1,2}-years-(?:family-)?owned)$/i;
  const equipment = /^(?:modified|customized|supercharged|turbocharged|euro|row)$/i;
  const engine = /^(?:fuel-injected, )?(?:(?:twin-plug|stroker) )?[a-z0-9.]+(?: six pack)?[-–]powered$/i;
  if (distance.test(text) || owner.test(text) || equipment.test(text) || engine.test(text)) return true;
  const words = text.split(' ');
  return words.length === 2 && (
    (equipment.test(words[0].replace(/,$/, '')) && distance.test(words[1])) ||
    (distance.test(words[0]) && equipment.test(words[1]))
  );
}

function paintQualifier(lead: string, color?: string | null): boolean {
  const paint = lead.match(/^Individual (?:[A-Za-z]+ ){0,2}([A-Za-z]+)(?:, \d{1,3}(?:k|,\d{3})[- ]miles?)?$/i);
  if (paint && COLORS_LOWER.has(paint[1].toLowerCase())) return true;
  return /^[a-z][a-z -]{2,36}$/i.test(lead) && norm(lead) === norm(color ?? '').replace(/^(?:pts|two-tone) /, '');
}

// A named builder or previous owner can also lead the title. Require
// the description to start with this car and name that party separately.
function attributedLead(lead: string, remaining: string, make: string, description?: string | null): boolean {
  const who = lead.replace(/^ex[-–]/i, '');
  if (!/^[A-Z][A-Za-z]+(?: [A-Z][A-Za-z]+){0,2}$/.test(who)) return false;
  const opening = listingLeadName(description);
  if (!opening || !(norm(remaining) + ' ').startsWith(norm(opening) + ' ')) return false;
  // "This 1983 Land Rover" without a model could refer to a different car.
  if (!norm(opening).startsWith(norm(remaining.slice(0, 4) + ' ' + make) + ' ')) return false;
  const attribution = lead !== who
    ? '(?:owned|acquired|purchased)'
    : '(?:rebuilt|built|restored|build completed(?: in \\d{4})?)';
  const phrase = new RegExp('\\b' + attribution + ' by ' + escapeRegExp(who) + '\\b', 'i');
  return phrase.test((description ?? '').slice(0, 320));
}

// Split only at the recorded year followed by the make and the specific
// model as whole words. Keep any more detailed variant and the source text.
function identityTitle(title: string, year: number | null, make: string, model: string, listing?: ListingDisplayContext | null): string {
  if (!year || !make || !model || /\b(replica|re-?creation|tribute|clone|style|kit|homage)\b/i.test(title)) return title;
  const marker = ' ' + year + ' ';
  const at = title.indexOf(marker);
  if (at < 1) return title;
  const lead = title.slice(0, at);
  if (!listingQualifier(lead) && !paintQualifier(lead, listing?.color) &&
      !attributedLead(lead, title.slice(at + 1), make, listing?.description)) return title;
  const rest = title.slice(at + marker.length);
  // Match a damaged recorded multiplication sign only against an explicit
  // 4×4 in the title. Never supply drive information from punctuation alone.
  const compared = /\b4×4\b/.test(rest) ? model.replace(/\b4'4\b/, '4×4') : model;
  const agrees = (brand: string) => (norm(rest) + ' ').startsWith(norm(brand + ' ' + compared) + ' ');
  if (agrees(make)) return title.slice(at + 1);
  // A longer registered form such as International Harvester should not
  // push part of the manufacturer's name into the Scout model control.
  const alias = Object.keys(MAKE_ALIASES).find(name => name.startsWith(norm(make) + ' ') &&
    norm(MAKE_ALIASES[name]) === norm(make) && agrees(name));
  return alias ? year + ' ' + make + rest.slice(alias.length) : title;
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

// Compare the entire recorded name with the listing before assigning its
// last words to a trim button. Join only boundaries such as "2.0 Si"
// and "SV Autobiography". Decimal points and model numbers stay intact.
function repeatedTrim(identity: VehicleIdentitySource, title: string, model: string, trim: string) {
  const base = identity.normalized_model?.trim();
  if (!base || !trim || identity.series?.trim() || identity.is_replica || !identity.year || !identity.make ||
      /\b(replica|re-?creation|tribute|clone|style|kit|homage)\b/i.test(title) ||
      norm(stripTransmissionTail(identity.model ?? '')) !== norm(model) ||
      norm(stripTransmissionTail(title)) !== norm([identity.year, identity.make, model].join(' '))) return null;

  const prefix = model.slice(0, base.length);
  if (norm(prefix) !== norm(base)) return null;
  const rest = model.slice(base.length);
  const badge = (name: string, value: string) => {
    if (norm(name).includes(norm(value)) || sanitizeIdentityToken(value) !== value) return null;
    return { model: name, trim: value };
  };
  const closed = (text: string) => norm(text.replace(/([A-Z0-9]) (?=[A-Z][a-z])/g, '$1'));
  if (rest.startsWith(' ') && closed(rest.trim()) === closed(trim)) {
    return badge(prefix, rest.trim());
  }
  // Keep the hyphen on the model when a badge such as "V-Blackwing"
  // is written "CT5-V Blackwing" in both the listing and the recorded model.
  const joined = rest.match(/^-([A-Z]) ([A-Z][a-z]+)$/);
  if (joined && trim === joined[1] + '-' + joined[2]) return badge(prefix + '-' + joined[1], joined[2]);
  return null;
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
  listedAs?: string;
};

/** One display name: the listing title, checked against the description, else the specific recorded model. */
export function canonicalDisplayParts(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null): CanonicalDisplayParts {
  const yearNum = typeof identity.year === 'number' ? identity.year
    : typeof identity.year === 'string' ? Number.parseInt(identity.year, 10) : null;
  const year = Number.isFinite(yearNum as number) ? yearNum as number : null;
  const recordedMake = String(identity.make ?? '').trim();
  const recordedModel = preferSpecificModel(String(identity.model ?? ''), String(identity.normalized_model ?? ''));
  const sources = [listing?.listingTitle, listing?.batListingTitle];
  const labels = uniq(sources.map(cleanSourceTitle));
  const titles = labels.map(title => identity.is_replica ? title : identityTitle(title, year, recordedMake, recordedModel, listing));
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
  const full = split.model || recordedModel;
  const suppressTrim = trim && sourceConflicts(trim, full, style, mark);
  const badge = titles.length === 1 && !suppressTrim ? repeatedTrim(identity, titles[0], full, trim) : null;
  const model = badge?.model ?? full;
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
    trim: suppressTrim ? null : badge?.trim ?? identity.trim,
  };
  let listedAs: string | undefined;
  if (badge || labels[0] !== titles[0]) {
    const original = sources.find(s => cleanSourceTitle(s) === labels[0])?.trim();
    listedAs = original && original.length <= 80 && original.endsWith(labels[0]) ? original : labels[0];
  }
  return { year: yearToken, make, model, source: next, listedAs };
}

export function canonicalIdentityTokens(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null) {
  const parts = canonicalDisplayParts(identity, listing);
  return { ...getVehicleIdentityTokens(parts.source, { transmissionStrategy: 'never' }), listedAs: parts.listedAs };
}

export function canonicalVehicleTitle(identity: VehicleIdentitySource, listing?: ListingDisplayContext | null): string {
  const tokens = canonicalIdentityTokens(identity, listing);
  return [...tokens.primary, ...tokens.differentiators].map((token: VehicleIdentityToken) => token.value).join(' ').trim();
}
