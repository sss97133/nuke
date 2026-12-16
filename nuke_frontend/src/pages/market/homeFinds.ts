import type { Assessment } from '../../lib/projectBoard';
import type { Step } from './discoveryGuide';
import { filterProjects } from './projectRead';
import { titleFacts } from '../../lib/discoveryBoard';
import { listingDescriptionsFromSpecs, listingDescriptionText, listingOwnershipEvidence } from '../../components/vehicle/listingDescriptions';
import { decodeHtmlEntities } from '../../utils/htmlEntities';
import { currentLead, historyWindowMs, profileFromKey, rankFinds, uuid, type Look } from './finds';
import { listingAgeLabel, listingPrice, tidyName } from './listingLabels';
import type { AskRow } from './useAskBoard';
import { sourceLink } from './useCapturedListings';
import type { LiveAuction } from './useMarketPulse';

export const themes = {
  project: 'Projects at auction', family: 'In the family', held: 'Twenty years or more', original: 'First owners',
  miles: 'Low miles', classified: 'From the classifieds', closing: 'Closing within a day',
};
type Theme = keyof typeof themes;
type Entry = {
  key: string;
  id: string;
  year: number;
  make: string;
  model: string;
  photo: string;
  url: string;
  source: string;
  title: string;
  headline: string;
  themes: Theme[];
  observed: number;
};
export type Auction = Entry & { kind: 'auction'; end: number; bid: number | null; noReserve: boolean; years: number };
export type DiscoveryOffer = AskRow & { project?: Assessment; reviewedAt?: number };
export type Ask = Entry & { kind: 'ask'; row: DiscoveryOffer; review?: Assessment };
export type Project = Ask & { review: Assessment };
export type Find = Auction | Ask;

export const hour = 3600_000;
export { profileFromKey };
const parts = /\b(?:body cart|parts only|for parts|part(?:ing|ed) out|wheel set|wheels and tires|engines? only|rolling chassis|kits? only|hardtop only|washer nozzles?|wanted|service manual|repair service|literature|brochures?|tool kits?|posters?|memorabilia|scale model|pedal car|replica sign|neon sign)\b/i;
const component = /\b(?:fiberglass top|intercooler|floor mats?|body panels?|parts|carburetors?|tailgates?|bumpers?|fenders?|interior|seat covers?|grilles?|wheels?|headlights?|doors?|dash pads?|axles?|windshields?|exhaust system|wiper motor|frames?)\s*$/i;
export const nameOf = (f: Pick<Entry, 'year' | 'make' | 'model'>) => [f.year, f.make, f.model].join(' ');
export const money = (dollars: number) => '$' + dollars.toLocaleString('en-US', { maximumFractionDigits: 0 });

export function keyFor(id: string, url: string, event?: string) {
  return event ? 'ask.' + id + '.' + event : 'lot.' + id + '.' + new URL(url).pathname.split('/')[2];
}

// The observation page shows a restricted field projection. The preserved
// text is a separate disclosure on this vehicle, identified by that same ID.
export function sourcePaths(key: string, id?: string) {
  const profile = profileFromKey(key);
  if (!profile || typeof id !== 'string' || !uuid.test(id)) return { profile, record: null, listing: null };
  return { profile, record: profile + '/observation/' + id, listing: profile + '#listing-' + id };
}

export function photoFor(value: string | null, source: string, id: string) {
  if (!value) return null;
  try {
    const { protocol, hostname, port, username, password, pathname } = new URL(value);
    if (protocol !== 'https:' || port || username || password) return null;
    if (source === 'bat' && hostname === 'bringatrailer.com' && pathname.startsWith('/wp-content/uploads/')) return value;
    if (source === 'craigslist' && hostname === 'images.craigslist.org') return value;
    if (source === 'ebay_motors' && hostname === 'i.ebayimg.com') return value;
    if (hostname.endsWith('.supabase.co') &&
        pathname.startsWith('/storage/v1/object/public/vehicle-data/vehicles/' + id + '/images/')) return value;
  } catch { /* No usable cover. */ }
  return null;
}

// A title is testimony by the auction house. Don't work backwards from the
// model year to claim original ownership, or from paint to condition.
export function readLot(lot: LiveAuction, syncedAt: number | null, now: number): Auction | null {
  const { id, year, endsAt: end } = lot;
  if (!syncedAt || syncedAt > now + 60_000 || now - syncedAt > 45 * 60_000 ||
      lot.house !== 'bringatrailer' || !uuid.test(id) || !(end > now) || !year || !Number.isInteger(year) ||
      !lot.make || !lot.model || !lot.title || typeof lot.model !== 'string' ||
      typeof lot.title !== 'string' || lot.currency !== 'USD') return null;
  const url = sourceLink('bat', lot.listingUrl);
  const photo = photoFor(lot.imageUrl, 'bat', id);
  const title = decodeHtmlEntities(lot.title).trim();
  if (!url || !url.startsWith('https:') || !photo || parts.test(title) || !title.includes(String(year))) return null;
  const afterYear = title.split(String(year)).pop()?.trim() || '';
  const make = afterYear.toUpperCase().startsWith(lot.make.toUpperCase() + ' ')
    ? afterYear.slice(0, lot.make.length)
    : tidyName(lot.make.toLowerCase().replace(/-([a-z])/g, (_, c) => '-' + c.toUpperCase()));
  const model = decodeHtmlEntities(lot.model).replace(/4'4/g, '4×4').replace(/\s+Project\b.*$/i, '').trim();
  if (!model || model.length > 72) return null;

  const { years, family, original, project, miles } = titleFacts(title);
  const topics: Theme[] = [];
  if (project) topics.push('project');
  if (family) topics.push('family');
  if (years >= 20) topics.push('held');
  if (original) topics.push('original');
  if (miles) topics.push('miles');
  if (end < now + 24 * hour) topics.push('closing');
  if (!topics.length) return null;
  const headline = years ? years + (years === 1 ? ' year' : ' years') + (family ? ' in one family.' : ' with one owner?')
    : family ? 'One family since new.'
    : original ? 'One owner since new.'
    : project ? 'Listed as a project.'
    : miles ? miles + (miles === '1' ? ' mile' : ' miles') + ' on the clock.'
    : lot.noReserve ? 'Offered without reserve.' : 'Closing within a day.';
  return {
    key: keyFor(id, url), id, year, make, model, title, photo, url, source: 'bat', observed: syncedAt,
    kind: 'auction', headline, themes: topics, end, years, bid: lot.currentBid && lot.currentBid > 0 ? lot.currentBid : null,
    noReserve: lot.noReserve,
  };
}

export function readClassified(row: DiscoveryOffer, now: number): Ask | null {
  const { vehicle_id: id, year, event_id, source } = row;
  if (!currentLead(row, now) || !year || !uuid.test(id) || !uuid.test(event_id) || row.seller_type === 'dealer' ||
      !['craigslist', 'facebook_marketplace', 'ebay_motors'].includes(source) ||
      (source === 'ebay_motors' && (row.seller_type !== 'private seller' || !row.observation_id)) ||
      parts.test(row.model || '') || component.test(row.model || '')) return null;
  // A tiny search-page price without any listing evidence is frequently
  // a component, a deposit or a payment. Keep documented project cars.
  if (row.asking_price! < 1000 && !row.observation_id && !row.title_status && !row.condition && !row.listing_mileage) return null;
  // Don't turn an expired assessment back into an unqualified discount.
  // Both the observation and the comparison must still support the offer.
  if (row.project) return readProject({ ...row, project: row.project }, row.reviewedAt ?? NaN, now);
  return offer(row, year);
}

function offer(row: AskRow, year: number, review?: Assessment): Ask | null {
  const { vehicle_id: id, event_id, source } = row;
  const photo = photoFor(row.image, source, id);
  const url = sourceLink(source, row.url);
  if (!photo || !url || !url.startsWith('https:') || (!review && parts.test(new URL(url).pathname.replace(/[-_]/g, ' ')))) return null;
  const make = tidyName(row.make), model = tidyName(row.model);
  const title = nameOf({ year, make, model });
  const headline = listingPrice(row);
  return { kind: 'ask', key: keyFor(id, url, event_id), id, year, make, model, photo, url, source,
    title, themes: ['classified'], observed: Date.parse(row.witnessed_at!), headline, row, review };
}

// This is an evidence sample, with no price-promotion or taste gate.
// Keep the exact ad and observation links, including on a $300 donor.
export function readProject(row: AskRow & { project: Assessment }, asOf: number, now: number): Project | null {
  const { project: r, vehicle_id: id, source, year, asking_price: ask } = row;
  const seen = Date.parse(row.first_seen_at);
  const witness = Date.parse(row.witnessed_at || '');
  const end = Date.parse(row.live_until || '');
  const observed = Date.parse(r.recorded_at);
  const ingested = Date.parse(r.ingested_at);
  const method = source === 'facebook_marketplace' ? 'fb_direct_input' : source === 'craigslist' ? 'html_parse'
    : source === 'ebay_motors' ? 'ebay_browse_api_v1' : null;
  if (!method || r.method !== method || !uuid.test(id) || !uuid.test(row.event_id) || !uuid.test(row.observation_id || '') ||
      !year || !Number.isInteger(year) || !row.make || !row.model || !row.region ||
      !Number.isFinite(ask) || !ask || ask < 100 || !row.image ||
      (source === 'ebay_motors' ? row.price_kind !== 'buy_it_now' : !!row.price_kind && row.price_kind !== 'asking') ||
      !(now >= asOf && now - asOf < 20 * 60_000 && seen <= witness && witness <= asOf &&
        now < end && now - seen < 72 * hour && observed <= asOf && ingested <= asOf &&
        (r.matched_by === 'pointer' || (r.matched_by === 'item' && source === 'facebook_marketplace' &&
          Math.abs(observed - witness) <= 5 * 60_000)))) return null;
  const item = offer(row, year, r);
  return item ? { ...item, review: r } : null;
}

export function readAuctions(auctions: LiveAuction[], syncedAt: number | null, now: number) {
  const pool = new Map<string, Auction>();
  for (const lot of auctions) {
    const f = readLot(lot, syncedAt, now);
    if (f && !pool.has(f.id)) pool.set(f.id, f);
  }
  return [...pool.values()];
}

export function readClassifieds(rows: DiscoveryOffer[], looks: Look[], now: number) {
  const qualified = rows.flatMap(row => {
    const find = readClassified(row, now);
    return find ? [find] : [];
  });
  const byEvent = new Map(qualified.map(f => [f.row.event_id, f]));
  const ranked = rankFinds(qualified.map(f => f.row), looks, now, qualified.length);
  // Give the first visit a few older cars with actual seller testimony.
  // Familiar models earn those places instead as the reader explores.
  const vintage = new Date(now).getUTCFullYear() - 30;
  const first = ranked.filter(c => c.interest > 0).sort((a,b) => b.interest - a.interest).slice(0, 2)
    .map(c => byEvent.get(c.row.event_id)!);
  const seen = new Set(looks.map(l => l.id));
  const older = qualified.filter(f => f.year <= vintage && f.row.observation_id && !seen.has(f.id)).slice(0, 6);
  // Retain every listing by event for bookmarked and previously opened links.
  return [...new Set([...first, ...older, ...ranked.map(c => byEvent.get(c.row.event_id)!), ...qualified])];
}

// Follow a deliberately chosen scope with one more car on the next visit.
// This is an example from the existing home board, never a US ranking.
// Neither a seller label nor a low price is a substitute for an assessment.
export function followProjects(step?: Step) {
  return step?.kind === 'browse' || step?.kind === 'compare' ||
    (step?.kind === 'source' && step.filters !== undefined);
}

export function arrange(auctions: Auction[], asks: Ask[], now: number, interests: Look[] = [],
  openingAds: string[] = [], step?: Step, shelf?: { first?: string }) {
  const used = new Set<string>();
  const urls = new Set<string>();
  const take = (rows: Find[], count: number) => {
    const picked: Find[] = [];
    for (const f of rows) {
      if (used.has(f.id) || urls.has(f.url)) continue;
      used.add(f.id);
      urls.add(f.url);
      picked.push(f);
      if (picked.length === count) break;
    }
    return picked;
  };
  // An ad already shown as a feature keeps its place when auctions
  // arrive. Resolve keys against *current* offers so terms still expire.
  const opening = take(openingAds.flatMap(key => asks.find(f => f.key === key) ?? []), 3);
  // Feature different stories. Prefer near-term deadlines within each
  // subject, with long holds ahead of unquantified claims in that window.
  const recent = interests.filter(l => l.at <= now && now - l.at < historyWindowMs);
  const seen = new Set(recent.map(l => l.id));
  let matches: Project[] = [];
  if (!opening.length && !shelf?.first && followProjects(step) && step && 'filters' in step) {
    const skip = new Set(seen);
    const previous = step.kind === 'compare' ? step.cars : step.kind === 'source' ? [step.car] : [];
    for (const car of previous) skip.add(car.key.split('.')[1]);
    const pool = asks.filter((a): a is Project => !!a.review && !skip.has(a.id));
    const { shown } = filterProjects(pool, new URLSearchParams(step.filters));
    if (shelf) matches = shown;
    else opening.push(...take(shown, 1));
  }
  const score = (f: Auction) => {
    const familiar = recent.slice(0, 4).some(l => f.make.toLowerCase() === l.make && l.year && Math.abs(f.year - l.year) <= 15);
    return (seen.has(f.id) ? 10000 : 0) + Math.floor((f.end - now) / (24 * hour)) * 100 - f.years - (familiar ? 120 : 0);
  };
  const sorted = [...auctions].sort((a,b) => score(a) - score(b));
  const lead = (['family', 'project', 'held', 'original', 'miles'] as const)
    .flatMap(t => take(sorted.filter(f => f.themes[0] === t), 1))
    .sort((a,b) => Number(seen.has(a.id)) - Number(seen.has(b.id)));
  if (step?.kind === 'source') {
    const prior = auctions.find(a => a.key === step.car.key);
    const topic = prior?.themes.find(t => t !== 'closing');
    const index = topic ? lead.findIndex(f => f.themes.includes(topic) && !seen.has(f.id)) : -1;
    if (index > 0) lead.unshift(...lead.splice(index, 1));
  }
  lead.unshift(...opening);
  if (!lead.length) lead.push(...take([...auctions, ...asks], 3));
  // When the auction was visible first, reserve it and its pager. Take
  // one matching ad at the start of the existing row. The same vehicle
  // and URL exclusions apply, including on a return to this visit.
  const first = shelf?.first ? asks.find(f => f.key === shelf.first)
    : matches.find(f => !used.has(f.id) && !urls.has(f.url));
  const classified = first ? [first, ...asks] : asks;
  const sections = (['classified', 'project', 'family', 'held', 'original', 'miles', 'closing'] as const)
    .map(t => ({ theme: t, title: themes[t], items: take(t === 'classified' ? classified :
      auctions.filter(f => f.themes.includes(t)), 12) })).filter(s => s.items.length);
  return { lead, sections, firstAd: first?.key };
}

export function related(f: Find, all: Find[]) {
  const others = all.filter(x => x.id !== f.id && x.url !== f.url);
  if (f.kind === 'ask' && f.review) {
    const more = others.filter(x => x.kind === 'ask' && x.review?.call === f.review?.call);
    if (more.length) return { title: f.review.call === 'donor' ? 'More donor leads' :
      f.review.call === 'project' ? 'More projects' : 'More open questions', items: more.slice(0, 3) };
  }
  const circumstance = f.themes.find(t => t !== 'closing' && t !== 'classified' && others.some(x => x.themes.includes(t)));
  if (circumstance) return { title: themes[circumstance], items: others.filter(x => x.themes.includes(circumstance)).slice(0, 3) };
  const make = others.filter(x => x.make.toLowerCase() === f.make.toLowerCase());
  if (make.length) return { title: 'More from ' + f.make, items: make.slice(0, 3) };
  const era = others.filter(x => Math.abs(x.year - f.year) <= 3).sort((a,b) => Math.abs(a.year - f.year) - Math.abs(b.year - f.year));
  return { title: 'From the same era', items: era.slice(0, 3) };
}

export type Excerpt = {
  text: string;
  detail?: string;
  ownershipQuestion?: string;
  purchasePrefix?: string;
  // Only short, verbatim condition phrases can travel with a saved ask.
  caution?: string;
  observation: string;
  recorded: string;
  captured: string | null;
  ingested: string;
  confidence: number | null;
  method: string | null;
};

export function readsAccount(f: Find) {
  return f.kind === 'auction' || f.source === 'facebook_marketplace' ||
    (['craigslist', 'ebay_motors'].includes(f.source) && !!f.row.observation_id);
}

// Select literal words from the published listing. Never put free-form
// Marketplace text or eBay templates on a shelf or in a saved receipt.
function conditionQuote(body: string) {
  const lines = body.split(/\n+|(?<=[.!?])\s+/).map(s => s.trim());
  for (const line of lines) {
    if (/^frame rot, (?:\d{2,3} )?(?:motor|engine) needs work[.!]?$/i.test(line)) return line;
    if (/^(?:the )?(?:engine|motor|transmission) (?:is bad and )?needs (?:to be replaced|replacement|a rebuild|work)[.!]?$/i.test(line)) return line;
    if (/^(?:does not run|non[- ]?running|no title|frame rot|no (?:motor|engine)(?: or transmission)?)[.!]?$/i.test(line)) return line;
    if (/\b(?:not|unless|but|if|maybe|except)\b/i.test(line)) continue;
    const clause = line.replace(/^(?:the )?(?:main |major )?(?:problem|issue) is[;:,] +/i, '').split(', ', 1)[0];
    if (/^(?:(?:(?:this|the) (?:truck|car|vehicle)|it) )?needs (?:an? )?(?:new )?(?:rear end|engine|motor|transmission|frame|rebuild)[.!]?$/i.test(clause)) return clause;
  }
}

// Show only short, complete lines about the car. A phone number, contact
// instruction or address is not a research excerpt. Keep the seller's words.
function hasContactNumber(line: string) {
  const digits = line.replace(/\b(?:zero|one|two|three|four|five|six|seven|eight|nine)\b/gi, '0');
  return /(?:\d[\s().\u2010-\u2015-]*){7}/.test(digits);
}

function classifiedExcerpt(body: string) {
  const lines = body.split(/\n+|(?<=[.!?])\s+/).map(s => s.trim()).filter(s => s && s.length <= 145 && !hasContactNumber(s) &&
    !/[<>@:$]|www\.|\b(?:call|text|contact|email|address|phone|reach|message|ask for|street|avenue|drive|lane|blvd|zip|vin|cell|name is|located at|pick up at|apt|st|ave|rd|ln|dr)\b/i.test(s) &&
    !/[a-z0-9]{12,}/i.test(s.replace(/\btransmission\b/gi, ' ')) &&
    !/\broad\b/i.test(s.replace(/\boff (?:the )?road since (?:19|20)\d\d\b/i,'')));
  // Give a complete line about paperwork or operating condition a place
  // even when a seller leads with several lines of background.
  const condition = /\b(?:no title|no drivetrain|no radiator|not run|does not start|won[’']t (?:start|shift)|stuck in (?:(?:first|second|third|fourth|fifth|sixth|[1-6](?:st|nd|rd|th)) )?gear)\b/i;
  const warning = lines.find(s => condition.test(s));
  // Only a complete, literal instruction travels with a new saved receipt.
  // Possibilities, equipment and contact instructions cannot qualify.
  const instruction = /^(?:(?:the )?buyer must tow(?: it)?|(?:(?:(?:the )?(?:car|truck|vehicle)|it) )?must be towed(?: away)?|tow only)[.!]?$/i;
  const tow = lines.find(s => instruction.test(s));
  const selected = new Set<string>();
  if (warning) selected.add(warning);
  if (tow) selected.add(tow);
  const topic = /\b(?:since (?:19|20)\d\d|barn|stor(?:ed|age)|re-?home|project|restore[ds]?|engine turns|start it|sitting|tow|needs work|rust|wrecked)\b/i;
  for (const line of lines) {
    if (selected.size === 3) break;
    if (condition.test(line) || topic.test(line)) selected.add(line);
  }
  if (!selected.size) return null;
  const picked = [...selected].sort((a, b) => lines.indexOf(a) - lines.indexOf(b));
  return { detail: warning || tow || picked[0], text: picked.join(' … '), caution: tow };
}

// A longer, complete line about the family should win over a shorter line
// about the gearbox. Only consider sentences the reader can see in the quote.
function storyDetail(lot: Auction, lines: string[]) {
  const subject = lot.themes.includes('family') ? /\b(inherit\w*|mother|father|grand(?:parents?|father|mother)|family|son|daughter|parents?|aunt|uncle|brother|sister)\b/i
    : lot.years || lot.themes.includes('original') ? /\b(since|purchased|acquired|bought|new by|original owner)\b/i
    : lot.themes.includes('project') ? /\b(project|non-running|stored|storage|dismantled|disassembled|inoperable|does not run|has not run|got the (?:engine|car|truck) running|freed the brakes|last ran)\b/i
    : lot.themes.includes('miles') ? /\b(miles?|odometer|mileage)\b/i : null;
  const matches = subject && lines.filter(line => subject.test(line));
  if (matches?.length) return matches.find(line => line.length <= 215);
  return lines.find(s => /\b(inherit\w*|family|non-running|since|purchased|acquired|restored|original owner)\b/i.test(s) && s.length <= 160)
    ?? lines.find(s => s.length <= 160);
}

// The vehicle reader gates the subject, public visibility and knowledge
// clocks. Keep its qualifications and additionally match this exact ad.
export function descriptionFor(f: Find, specs: unknown, now: number): Excerpt | null {
  const matches = listingDescriptionsFromSpecs(specs).filter(r =>
    Date.parse(r.recorded_observed_at || '') <= now && Date.parse(r.ingested_at || '') <= now &&
    sourceLink(f.source, r.source_url)?.replace(/\/$/, '') === f.url.replace(/\/$/, ''));
  const row = matches.find(r => {
    if (f.kind === 'auction') return r.extraction_method === 'html_description_capture';
    const same = r.source_observation_id === f.row.observation_id;
    if (f.source === 'craigslist') return same && r.extraction_method === 'html_parse';
    if (f.source === 'ebay_motors') return same && r.extraction_method === 'ebay_browse_api_v1';
    // The Marketplace board can lack the observation pointer. Use only a
    // single public account of the exact item recorded since this witness.
    // Never use URL matching as a fallback for a conflicting pointer.
    if (f.source !== 'facebook_marketplace' || r.extraction_method !== 'fb_direct_input') return false;
    if (f.row.observation_id != null) return same;
    const recorded = Date.parse(r.recorded_observed_at || '');
    return matches.length === 1 && recorded >= f.observed && Date.parse(r.ingested_at || '') >= recorded;
  });
  if (!row?.recorded_observed_at || !row.ingested_at) return null;
  const receipt = {
    observation: row.source_observation_id, recorded: row.recorded_observed_at, ingested: row.ingested_at,
    captured: row.source_captured_at && Date.parse(row.source_captured_at) <= now ? row.source_captured_at : null,
    confidence: Number.isFinite(row.confidence) ? row.confidence : null,
    method: row.extraction_method,
  };
  const body = decodeHtmlEntities(listingDescriptionText(row.text)).trim();
  if (f.kind === 'ask') {
    if (f.source !== 'craigslist') {
      // The classified reader owns price eligibility. This short quote is
      // seller testimony only, never a classification of the offer.
      const caution = conditionQuote(body);
      return caution ? { text: caution, detail: caution, caution, ...receipt } : { text: '', ...receipt };
    }
    const snippet = classifiedExcerpt(body);
    return snippet ? { ...snippet, ...receipt } : f.review ? { text: '', ...receipt } : null;
  }
  // Never push links, contact information or incomplete fragments into the feature.
  const sentences = body.slice(0, 1000).match(/.*?[.!?](?<!\bSt\.)(?=\s+[A-Z“"]|$)/g) || [];
  const pair = sentences.slice(0, 2).map(s => s.trim());
  const copy = pair.join(' ');
  if (!copy || /<|@|https?:|(?:\d[\s().-]*){7}/i.test(copy)) return null;
  // A long second sentence shouldn't hide the first or its source link.
  // Keep the contact check above on both, even if only one fits.
  const first = copy.length > 550 ? pair.slice(0, 1) : pair;
  if (first[0].length > 550) return null;
  const detail = storyDetail(f, first);
  const ownership = listingOwnershipEvidence(specs, row, f, detail, now);
  return { text: first.join(' '), detail, ...ownership, ...receipt };
}

export function clockLabel(item: Find, now: number) {
  if (item.kind === 'ask') return listingAgeLabel(item.row, now);
  const left = item.end - now;
  if (left <= 0) return 'Scheduled close passed';
  if (left < hour) return 'Auction ends in ' + Math.ceil(left / 60_000) + ' min';
  if (left < 24 * hour) return 'Auction ends in ' + Math.floor(left / hour) + ' h ' + Math.floor((left % hour) / 60_000) + ' min';
  return 'Auction ends ' + new Date(item.end).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
}
