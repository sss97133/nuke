// Prerendered /vehicle/:id face. Identity comes from the public vehicles row.
// Recorded sale amounts come only from vehicle_events sold rows that pass the
// same filters as get_make_model_terminal (sold, verified, not duplicate, USD
// or fx_to_usd), and an amount vehicle_price_facts refuses for this vehicle is
// left out of them too. vehicles.sale_price and nuke_estimate never appear as
// prices. A sale in another currency is written in that currency.
// The one asking price shown is the listing event's buy_now_price — a fixed
// price the seller named — labelled as asking; a bid is never shown as asking.
// Empty fields and failed reads are omitted rather than invented.

import type { FacePage } from './discoveryFace';
import { sameAmount, type SoldAnswer } from './vehicleSoldPrice';
import {
  SITE,
  escapeHtml,
  cohortPath,
  displayToken,
  parseCohortTerminal,
  recentComps,
  type CohortComp,
  type CohortReport,
} from './cohortReport';

type J = Record<string, unknown>;
const obj = (v: unknown): J | null => (v && typeof v === 'object' && !Array.isArray(v) ? (v as J) : null);
const str = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null);
const num = (v: unknown): number | null => {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string' && v.trim() && Number.isFinite(Number(v))) return Number(v);
  return null;
};
const dayOf = (iso: string | null) => (iso ? iso.slice(0, 10) : null);
const money = (n: number) => `$${Math.round(n).toLocaleString('en-US')}`;


// Public report claims are bound to an exact source address, never just a car.
// Keep path case (Cars & Bids native keys are case-sensitive).
function sourceKey(value: unknown): string | null {
  const raw = str(value);
  if (!raw) return null;
  try {
    const u = new URL(raw);
    if (!['http:', 'https:'].includes(u.protocol) || u.username || u.password) return null;
    return u.hostname.replace(/^www\./, '') + (u.port ? ':' + u.port : '') + u.pathname.replace(/\/+$/, '') + u.search;
  } catch { return null; }
}

type ReportClaim = {
  value: string | number;
  source_url: string;
  source_observation_id: string;
  observation_id: string;
  observed_at: string | null;
  source_statement: string | null;
  true_mileage_status: 'unknown' | null;
  approximate: boolean;
};

function reportClaim(row: J, specs: unknown, key: string): ReportClaim | null {
  if (!Array.isArray(specs)) return null;
  const values = specs.map(obj).filter(x => x?.vehicle_id === row.id);
  const rawClaims = values[0]?.typed_claims;
  if (values.length !== 1 || !Array.isArray(rawClaims)) return null;
  const url = sourceKey(row.listing_url);
  if (!url) return null;
  const claims = rawClaims.map(obj).filter(c =>
    c?.property_key === key && c.status === 'current_canonical_claim' &&
    obj(c.qualifiers)?.claim_role === 'listing_claim' &&
    sourceKey(c.source_url) === url && str(c.observation_id) && str(c.source_observation_id));
  if (claims.length !== 1) return null;
  const c = claims[0]!;
  const q = obj(c.qualifiers)!;
  const isMileage = key === 'mileage_miles';
  if (isMileage && (c.unit !== 'miles' || typeof c.value !== 'number' ||
      !Number.isSafeInteger(c.value) || c.value < 0 ||
      q.reading_role !== 'odometer_display' || q.true_mileage_status !== 'unknown')) return null;
  if (!isMileage && (typeof c.value !== 'string' || !c.value.trim())) return null;
  return { value: c.value as number | string, source_url: str(c.source_url)!,
    source_observation_id: str(c.source_observation_id)!, observation_id: str(c.observation_id)!,
    observed_at: str(c.observed_at), source_statement: str(q.source_value)?.slice(0, 1000) ?? null,
    true_mileage_status: isMileage ? 'unknown' : null,
    approximate: q.value_is_approximate === true };
}

/** A read projection only: retain raw fields separately and label what the source
 * actually says. Missing/failed custody is not verified total mileage. */
export function qualifyVehicleReportRow(row: J, specs: unknown): J {
  const mileage = reportClaim(row, specs, 'mileage_miles');
  const engine = reportClaim(row, specs, 'engine_configuration');
  return {
    ...row,
    retained_record_mileage: num(row.mileage),
    mileage: mileage?.value ?? num(row.mileage),
    mileage_basis: mileage ? 'source_reported_odometer' : 'retained_record_unassayed',
    true_mileage_status: 'unknown',
    mileage_claim: mileage,
    retained_record_engine_type: str(row.engine_type),
    engine_type: engine?.value ?? str(row.engine_type),
    engine_type_basis: engine ? 'source_reported_configuration' : 'retained_record_unassayed',
    engine_type_claim: engine,
  };
}

export const VEHICLE_SALE_LIMIT = 10;

const REJECTED_VERIFICATION = new Set(['unverified', 'contradicted']);

export type VehicleSale = {
  id: string | null;
  /** US dollars; null for a sale in another currency with no stored rate. */
  price: number | null;
  /** What was paid, in the currency of the sale. */
  amount: number;
  currency: string;
  sold_date: string | null;
  platform: string | null;
  source_url: string | null;
};

export type VehicleIdentity = {
  id: string;
  label: string;
  year: number | null;
  make: string | null;
  model: string | null;
  trim: string | null;
  series: string | null;
  vin: string | null;
  color: string | null;
  interior_color: string | null;
  engine_type: string | null;
  transmission: string | null;
  drivetrain: string | null;
  body_style: string | null;
  mileage: number | null;
  mileage_claim: ReportClaim | null;
  engine_type_claim: ReportClaim | null;
  city: string | null;
  state: string | null;
  listing_location: string | null;
  description: string | null;
  listing_url: string | null;
  primary_image_url: string | null;
  updated_at: string | null;
};

export type VehicleReport = {
  identity: VehicleIdentity;
  path: string;
  url: string;
  sales: VehicleSale[] | null;
  /** The sale the page header shows, when its reader gives one. */
  headline: VehicleSale | null;
  /** Sold events left out because the reader refuses their amount. */
  withheld: number;
  listing: VehicleListing | null;
  images: string[];
  cohort: CohortReport | null;
  comps: CohortComp[];
};

/** Same sold-USD rule as get_make_model_terminal: non-USD only with fx_to_usd. */
export function soldUsd(row: J): number | null {
  const price = num(row.final_price);
  if (price == null || price <= 0) return null;
  const currency = (str(row.currency_code) ?? 'USD').toUpperCase();
  if (currency === 'USD') return price;
  const fx = num(row.fx_to_usd);
  if (fx == null) return null;
  return Math.round(price * fx);
}

const saleMoney = (s: VehicleSale): string => {
  if (s.currency === 'USD') return money(s.amount);
  const native = `${s.currency} ${Math.round(s.amount).toLocaleString('en-US')}`;
  return s.price != null ? `${native} (about ${money(s.price)})` : native;
};

export function isSafeHttpUrl(url: string): boolean {
  try {
    const u = new URL(url);
    return u.protocol === 'http:' || u.protocol === 'https:';
  } catch {
    return false;
  }
}

export function parseSoldEvent(row: unknown): VehicleSale | null {
  const r = obj(row);
  if (!r) return null;
  if (str(r.event_status)?.toLowerCase() !== 'sold') return null;
  const verification = str(r.price_verification)?.toLowerCase();
  if (verification && REJECTED_VERIFICATION.has(verification)) return null;
  if (str(r.sale_truth_role)?.toLowerCase() === 'duplicate') return null;
  const amount = num(r.final_price);
  if (amount == null || amount <= 0) return null;
  const sold_date = dayOf(str(r.sold_at) ?? str(r.ended_at));
  const source = str(r.source_url);
  return {
    id: str(r.id),
    price: soldUsd(r),
    amount,
    currency: (str(r.currency_code) ?? 'USD').toUpperCase(),
    sold_date,
    platform: str(r.source_platform),
    source_url: source && isSafeHttpUrl(source) ? source : null,
  };
}

export function parseVehicleSales(rows: unknown[] | null): VehicleSale[] | null {
  if (rows == null) return null;
  const sales = rows.map(parseSoldEvent).filter((s): s is VehicleSale => s != null);
  return [...sales].sort((a, b) => {
    const da = a.sold_date && Number.isFinite(Date.parse(a.sold_date)) ? Date.parse(a.sold_date) : null;
    const db = b.sold_date && Number.isFinite(Date.parse(b.sold_date)) ? Date.parse(b.sold_date) : null;
    if (da != null && db != null) return db - da;
    if (da != null) return -1;
    if (db != null) return 1;
    return 0;
  }).slice(0, VEHICLE_SALE_LIMIT);
}

export type VehicleListing = {
  platform: string | null;
  source_url: string | null;
  status: string | null;
  asking_price: number | null;
  posted_at: string | null;
};

const LISTING_PLATFORM_LABELS: Record<string, string> = {
  facebook_marketplace: 'Facebook Marketplace',
  craigslist: 'Craigslist',
  ebay: 'eBay',
  ebay_motors: 'eBay Motors',
  bring_a_trailer: 'Bring a Trailer',
  bringatrailer: 'Bring a Trailer',
  bat: 'Bring a Trailer',
  mecum: 'Mecum',
  cars_and_bids: 'Cars & Bids',
  pcarmarket: 'PCarMarket',
  hemmings: 'Hemmings',
  autotrader: 'AutoTrader',
};

export function listingPlatformLabel(platform: string | null): string | null {
  if (!platform) return null;
  const known = LISTING_PLATFORM_LABELS[platform.toLowerCase()];
  if (known) return known;
  return platform === platform.toLowerCase()
    ? displayToken(platform.replace(/_/g, ' '))
    : platform;
}

/**
 * The vehicle's listing, from its vehicle_events listing rows (newest first).
 * The asking price is buy_now_price only — the fixed price the seller named —
 * and only in USD: current_price is a bid on auction rows and is never read
 * here, and a non-USD asking price is omitted rather than shown as dollars.
 * An active listing wins over an ended one; among peers, one carrying an
 * asking price wins. Posted date: started_at, else the listing_posted_at the
 * writer stamped in metadata, else the event's created_at.
 */
export function parseVehicleListing(rows: unknown[] | null): VehicleListing | null {
  if (!rows) return null;
  const events = rows.map(obj).filter((r): r is J => r != null);
  if (!events.length) return null;
  const statusOf = (r: J) => str(r.event_status)?.toLowerCase() ?? null;
  const askingOf = (r: J): number | null => {
    const price = num(r.buy_now_price);
    if (price == null || price <= 0) return null;
    const currency = (str(r.currency_code) ?? 'USD').toUpperCase();
    return currency === 'USD' ? price : null;
  };
  const postedOf = (r: J): string | null => {
    const meta = obj(r.metadata);
    return dayOf(str(r.started_at) ?? (meta ? str(meta.listing_posted_at) : null) ?? str(r.created_at));
  };
  const active = events.filter((r) => statusOf(r) === 'active');
  const pool = active.length ? active : events;
  const chosen = pool.find((r) => askingOf(r) != null) ?? pool[0];
  const url = str(chosen.source_url);
  return {
    platform: str(chosen.source_platform),
    source_url: url && isSafeHttpUrl(url) ? url : null,
    status: statusOf(chosen),
    asking_price: askingOf(chosen),
    posted_at: postedOf(chosen),
  };
}

/** Gallery order: the vehicles row's primary photo first, then the vehicle's
 * image rows in the order the caller fetched them. Duplicates and non-http
 * URLs are dropped; the list is capped so a page stays a page. */
export function parseGallery(primary: string | null, imageRows: unknown[] | null): string[] {
  const out: string[] = [];
  const push = (u: string | null) => {
    if (u && isSafeHttpUrl(u) && !out.includes(u)) out.push(u);
  };
  push(primary);
  if (imageRows) {
    for (const row of imageRows) push(str(obj(row)?.image_url ?? null));
  }
  return out.slice(0, 12);
}

export function parseVehicleIdentity(row: unknown): VehicleIdentity | null {
  const r = obj(row);
  const id = str(r?.id);
  if (!id) return null;
  const year = num(r?.year);
  const make = r?.make != null ? displayToken(String(r.make)) : null;
  const model = r?.model != null ? displayToken(String(r.model)) : null;
  const trim = str(r?.trim);
  const label = [year, make, model, trim].filter((x) => x != null && x !== '').join(' ').replace(/\s+/g, ' ').trim()
    || 'Vehicle';
  const listing = str(r?.listing_url);
  return {
    id,
    label,
    year: year != null && Number.isInteger(year) ? year : year != null ? Math.round(year) : null,
    make,
    model,
    trim,
    series: str(r?.series),
    vin: str(r?.vin),
    color: str(r?.color),
    interior_color: str(r?.interior_color),
    engine_type: str(r?.engine_type),
    transmission: str(r?.transmission),
    drivetrain: str(r?.drivetrain),
    body_style: str(r?.body_style),
    mileage: num(r?.mileage),
    mileage_claim: obj(r?.mileage_claim) as ReportClaim | null,
    engine_type_claim: obj(r?.engine_type_claim) as ReportClaim | null,
    city: str(r?.city),
    state: str(r?.state),
    listing_location: str(r?.listing_location),
    description: str(r?.description),
    listing_url: listing && isSafeHttpUrl(listing) ? listing : null,
    primary_image_url: str(r?.primary_image_url),
    updated_at: str(r?.updated_at),
  };
}

export function parseVehicleReport(
  vehicle: unknown,
  salesRows: unknown[] | null,
  terminal: unknown,
  listingRows: unknown[] | null = null,
  imageRows: unknown[] | null = null,
  answer: SoldAnswer | null = null,
): VehicleReport | null {
  const identity = parseVehicleIdentity(vehicle);
  if (!identity) return null;
  const path = `/vehicle/${identity.id}`;
  const isAmount = (s: VehicleSale, a: number) => sameAmount(s.amount, a) || (s.price != null && sameAmount(s.price, a));
  const refused = (s: VehicleSale | null) => s != null && (answer?.refused ?? []).some((a) => isAmount(s, a));
  const kept = salesRows?.filter((row) => !refused(parseSoldEvent(row))) ?? null;
  const sales = parseVehicleSales(kept);
  const withheld = salesRows && kept ? salesRows.length - kept.length : 0;
  // The header's sale, told as its own event tells it (currency, day, source) when that event is among them.
  const said = answer?.amount ?? null;
  const native = answer?.native ?? null;
  const isHeader = (s: VehicleSale) => (native
    ? s.currency === native.currency && sameAmount(s.amount, native.amount)
    : said != null && isAmount(s, said));
  const event = said == null && !native ? sales?.[0]
    : sales?.find((s) => isHeader(s) && (!answer?.on || s.sold_date === answer.on)) ?? sales?.find(isHeader);
  // One amount in dollars on the page: the header's, which was converted on the day of the sale.
  const headline: VehicleSale | null = event ? { ...event, price: native ? said : event.price }
    : said == null ? null
      : { id: null, price: said, amount: said, currency: 'USD', sold_date: answer?.on ?? null, platform: answer?.platform ?? null, source_url: null };
  if (event && headline && sales) sales[sales.indexOf(event)] = headline;
  const listing = parseVehicleListing(listingRows);
  const images = parseGallery(identity.primary_image_url, imageRows);
  const canCohort = identity.year != null && identity.make && identity.model;
  const cohort = canCohort && terminal != null
    ? parseCohortTerminal(identity.make as string, identity.model as string, identity.year as number, terminal)
    : null;
  const comps = cohort ? recentComps(cohort.comps).filter((c) => c.vehicle_id !== identity.id) : [];
  return { identity, path, url: `${SITE}${path}`, sales, headline, withheld, listing, images, cohort, comps };
}

export function vehicleSaleAnswer(report: VehicleReport): string {
  const { identity, sales, headline: last } = report;
  if (sales == null) {
    return `The recorded sale history for this ${identity.label} could not be read at this moment. This page does not use the vehicles.sale_price field, which can be a high bid on an unsold lot.`;
  }
  if (!last && report.withheld) {
    return `Nuke holds a recorded amount for this ${identity.label} that does not pass its price checks, so no sale price is given here.`;
  }
  if (!last) {
    return `Nuke does not yet have a recorded sold event for this ${identity.label}. A sale amount appears when a sold, verified vehicle_events row is on the ledger. Asking prices and unsold high bids are not sales.`;
  }
  let s = `This ${identity.label} has a recorded sale of ${saleMoney(last)} on Nuke`;
  if (last.sold_date) s += ` on ${last.sold_date}`;
  if (last.platform) s += ` (${last.platform})`;
  s += '.';
  if (sales.length > 1) s += ` ${sales.length.toLocaleString('en-US')} sold events for this vehicle are listed below.`;
  s += ' Amounts are sold prices, in US dollars unless another currency is named; unverified, contradicted, and duplicate events and unsold high bids are excluded.';
  return s;
}

export function vehicleWorthAnswer(report: VehicleReport): string {
  const { identity, cohort } = report;
  const label = identity.year && identity.make && identity.model
    ? `${identity.year} ${identity.make} ${identity.model}`
    : identity.label;
  if (!cohort || !(cohort.price.populated && cohort.price.median != null)) {
    return `Nuke does not yet have enough recorded sold prices to state what a ${label} is worth as a cohort. This page is the record of a specific vehicle, not an appraisal.`;
  }
  let s = `The ${label} year cohort has a median recorded sale price of ${money(cohort.price.median)}`;
  if (cohort.price.n != null) s += ` from ${cohort.price.n.toLocaleString('en-US')} sold events`;
  if (cohort.computed_on) s += ` as of ${cohort.computed_on}`;
  s += '. That figure is the cohort, not an appraisal of this vehicle. Condition and equipment are not matched.';
  return s;
}

function ldScript(value: unknown): string {
  return `<script type="application/ld+json">${JSON.stringify(value).replace(/</g, '\\u003c')}</script>`;
}

export function vehicleJsonLd(report: VehicleReport): { '@context': string; '@graph': J[] } {
  const v = report.identity;
  const vehicle: J = {
    '@type': 'Vehicle',
    name: v.label,
    url: report.url,
  };
  if (v.vin) vehicle.vehicleIdentificationNumber = v.vin;
  if (v.year != null) vehicle.modelDate = String(v.year);
  if (v.make) vehicle.manufacturer = v.make;
  if (v.model) vehicle.model = v.model;
  if (v.body_style) vehicle.bodyType = v.body_style;
  if (v.drivetrain) vehicle.driveWheelConfiguration = v.drivetrain;
  if (v.transmission) vehicle.vehicleTransmission = v.transmission;
  if (v.color) vehicle.color = v.color;
  if (v.interior_color) vehicle.vehicleInteriorColor = v.interior_color;
  // A raw or source-reported display is not verified accumulated mileage.
  // Do not publish it as schema.org total odometer mileage.
  if (v.primary_image_url && isSafeHttpUrl(v.primary_image_url)) vehicle.image = v.primary_image_url;
  if (v.description) vehicle.description = v.description.slice(0, 1200);
  const faq: J = {
    '@type': 'FAQPage',
    url: report.url,
    mainEntity: [
      {
        '@type': 'Question',
        name: `What did this ${v.label} sell for?`,
        acceptedAnswer: { '@type': 'Answer', text: vehicleSaleAnswer(report) },
      },
      {
        '@type': 'Question',
        name: `What is a ${v.year && v.make && v.model ? `${v.year} ${v.make} ${v.model}` : v.label} worth?`,
        acceptedAnswer: { '@type': 'Answer', text: vehicleWorthAnswer(report) },
      },
    ],
  };
  return { '@context': 'https://schema.org', '@graph': [vehicle, faq] };
}

function factRows(v: VehicleIdentity): [string, string][] {
  const rows: [string, string][] = [];
  if (v.vin) rows.push(['VIN', v.vin]);
  if (v.color) rows.push(['Color', v.color]);
  if (v.interior_color) rows.push(['Interior', v.interior_color]);
  if (v.engine_type) rows.push([v.engine_type_claim ? 'Engine (source-reported)' : 'Engine (recorded, unassayed)', v.engine_type]);
  if (v.transmission) rows.push(['Transmission', v.transmission]);
  if (v.drivetrain) rows.push(['Drivetrain', v.drivetrain]);
  if (v.body_style) rows.push(['Body', v.body_style]);
  if (v.series) rows.push(['Series', v.series]);
  if (v.mileage != null) rows.push(['Mileage', v.mileage_claim
    ? `${v.mileage_claim.approximate ? 'About ' : ''}${Math.round(v.mileage).toLocaleString('en-US')} miles shown; total unknown${v.mileage_claim.source_statement ? `; source: ${v.mileage_claim.source_statement}` : ''}`
    : `${Math.round(v.mileage).toLocaleString('en-US')} miles (recorded; total unverified)`]);
  if (v.city && v.state) rows.push(['Location', `${v.city}, ${v.state}`]);
  else if (v.listing_location) rows.push(['Location', v.listing_location]);
  return rows;
}

function renderPhotos(report: VehicleReport): string {
  const [first, ...rest] = report.images;
  if (!first) return '';
  const main = `<p><img src="${escapeHtml(first)}" alt="${escapeHtml(report.identity.label)}"></p>`;
  if (!rest.length) return main;
  const more = rest.map((u) => `<img src="${escapeHtml(u)}" alt="">`).join(' ');
  return `${main}<p>${more}</p>`;
}

function renderListing(report: VehicleReport): string {
  const { identity, listing } = report;
  if (!listing) return '';
  const platform = listingPlatformLabel(listing.platform);
  const facts: string[] = [];
  if (listing.asking_price != null) facts.push(`Asking price ${money(listing.asking_price)}`);
  if (platform) facts.push(`Listed on ${platform}`);
  const where = identity.city && identity.state ? `${identity.city}, ${identity.state}` : identity.listing_location;
  if (where) facts.push(where);
  if (listing.posted_at) facts.push(`Listed ${listing.posted_at}`);
  if (listing.status && listing.status !== 'active') facts.push(`Status ${listing.status}`);
  const url = listing.source_url ?? identity.listing_url;
  const link = url
    ? `<p><a href="${escapeHtml(url)}">View the listing${platform ? ` on ${escapeHtml(platform)}` : ''}</a></p>`
    : '';
  if (!facts.length && !link) return '';
  const heading = listing.status == null || listing.status === 'active' ? 'Current listing' : 'Listing';
  return `<section><h2>${heading}</h2>${facts.length ? `<p>${escapeHtml(facts.join(' · '))}</p>` : ''}${link}</section>`;
}

function renderSales(report: VehicleReport): string {
  if (report.sales == null) {
    return `<section><h2>Recorded sales of this vehicle</h2><p>The sold-event history could not be read at this moment, so no sale amount is shown. This page does not fall back to vehicles.sale_price.</p></section>`;
  }
  if (!report.sales.length && report.withheld) {
    return `<section><h2>Recorded sales of this vehicle</h2><p>A recorded amount for this vehicle does not pass Nuke's price checks and is not shown.</p></section>`;
  }
  if (!report.sales.length) {
    return `<section><h2>Recorded sales of this vehicle</h2><p>No recorded sold event for this vehicle is on the ledger yet.</p></section>`;
  }
  const items = report.sales.map((s) => {
    const parts: string[] = [escapeHtml(saleMoney(s))];
    if (s.sold_date) parts.push(escapeHtml(s.sold_date));
    if (s.platform) parts.push(escapeHtml(s.platform));
    const link = s.source_url ? ` — <a href="${escapeHtml(s.source_url)}">source</a>` : '';
    return `<li>${parts.join(' · ')}${link}</li>`;
  });
  return `<section><h2>Recorded sales of this vehicle</h2><ul>${items.join('')}</ul></section>`;
}

function renderComps(report: VehicleReport): string {
  if (!report.comps.length) return '';
  const items = report.comps.slice(0, VEHICLE_SALE_LIMIT).map((c) => {
    const bits = [c.year != null ? String(c.year) : null, c.make, c.model, c.trim].filter((s): s is string => !!s);
    const parts = [escapeHtml(bits.join(' ') || 'Comparable sale')];
    if (c.sale_price != null) parts.push(escapeHtml(money(c.sale_price)));
    if (c.miles != null) parts.push(escapeHtml(`${Math.round(c.miles).toLocaleString('en-US')} mi`));
    if (c.sold_date) parts.push(escapeHtml(c.sold_date));
    if (c.platform) parts.push(escapeHtml(c.platform));
    const links: string[] = [];
    if (c.listing_url && isSafeHttpUrl(c.listing_url)) links.push(`<a href="${escapeHtml(c.listing_url)}">source</a>`);
    if (c.vehicle_id) links.push(`<a href="${SITE}/vehicle/${escapeHtml(c.vehicle_id)}">on Nuke</a>`);
    return `<li>${parts.join(' · ')}${links.length ? ` — ${links.join(' · ')}` : ''}</li>`;
  });
  return `<section><h2>Recent recorded sales in this year, make, and model</h2><ul>${items.join('')}</ul></section>`;
}

function renderCohort(report: VehicleReport): string {
  const { identity, cohort } = report;
  if (!identity.year || !identity.make || !identity.model) return '';
  const path = cohortPath(identity.make, identity.model, identity.year);
  const href = `${SITE}${path}`;
  if (!cohort || !(cohort.price.populated && cohort.price.median != null)) {
    return `<p><a href="${href}">Year cohort page for the ${escapeHtml(String(identity.year))} ${escapeHtml(identity.make)} ${escapeHtml(identity.model)}</a>.</p>`;
  }
  const bits = [`Median sale ${money(cohort.price.median)}`];
  if (cohort.price.n != null) bits.push(`${cohort.price.n.toLocaleString('en-US')} recorded sales`);
  if (cohort.computed_on) bits.push(`Observed ${cohort.computed_on}`);
  return `<section><h2>Year cohort</h2><p>${escapeHtml(bits.join(' · '))}. Condition and equipment are not matched.</p><p><a href="${href}">Open the year cohort page</a>.</p></section>`;
}

export function fixtureMoney(report: VehicleReport): number[] {
  const out: number[] = [];
  const add = (n: number | null | undefined) => { if (n != null) out.push(Math.round(n)); };
  for (const s of report.sales ?? []) add(s.price);
  add(report.headline?.price);
  if (report.listing) add(report.listing.asking_price);
  if (report.cohort) add(report.cohort.price.median);
  for (const c of report.comps) add(c.sale_price);
  return out;
}

export function buildVehicleReport(
  vehicle: unknown,
  salesRows: unknown[] | null,
  terminal: unknown = null,
  listingRows: unknown[] | null = null,
  imageRows: unknown[] | null = null,
  answer: SoldAnswer | null = null,
): FacePage | null {
  const report = parseVehicleReport(vehicle, salesRows, terminal, listingRows, imageRows, answer);
  if (!report) return null;
  const { identity } = report;
  const last = report.sales ? report.headline : null;
  const asking = report.listing?.asking_price != null
    ? `Asking price ${money(report.listing.asking_price)}${listingPlatformLabel(report.listing.platform) ? ` on ${listingPlatformLabel(report.listing.platform)}` : ''}. `
    : '';
  const title = `${identity.label} | Nuke`;
  const description = last
    ? `${identity.label} on Nuke. Last recorded sale ${saleMoney(last)}${last.sold_date ? ` on ${last.sold_date}` : ''}.`
    : `${identity.label} on Nuke. ${asking}Recorded sale amounts appear when a sold, verified event is on the ledger.`;
  const saleQ = `What did this ${identity.label} sell for?`;
  const worthQ = `What is a ${identity.year && identity.make && identity.model ? `${identity.year} ${identity.make} ${identity.model}` : identity.label} worth?`;
  const rows = factRows(identity);
  const facts = rows.length
    ? `<dl>${rows.map(([k, x]) => `<dt>${escapeHtml(k)}</dt><dd>${escapeHtml(x)}</dd>`).join('')}</dl>`
    : '';
  const blurb = identity.description ? `<p>${escapeHtml(identity.description.slice(0, 1200))}</p>` : '';
  const listingSection = renderListing(report);
  const listing = listingSection || (identity.listing_url
    ? `<p><a href="${escapeHtml(identity.listing_url)}">Listing source</a></p>`
    : '');
  const updated = identity.updated_at
    ? `<p>Record last updated ${escapeHtml(dayOf(identity.updated_at) ?? 'unknown')}. This is the record clock, not a sale date.</p>`
    : '';
  const body =
    `<main><article>` +
    `<nav><a href="${SITE}/">Nuke</a>${identity.year && identity.make && identity.model ? ` · <a href="${SITE}${cohortPath(identity.make, identity.model, identity.year)}">Cohort</a>` : ''} · <a href="${SITE}/valuation">Recorded sale prices</a></nav>` +
    `<h1>${escapeHtml(identity.label)}</h1>` +
    renderPhotos(report) +
    facts +
    blurb +
    listing +
    renderSales(report) +
    renderCohort(report) +
    renderComps(report) +
    `<section><h2>${escapeHtml(saleQ)}</h2><p>${escapeHtml(vehicleSaleAnswer(report))}</p></section>` +
    `<section><h2>${escapeHtml(worthQ)}</h2><p>${escapeHtml(vehicleWorthAnswer(report))}</p></section>` +
    updated +
    `<p><a href="${SITE}/api/v1/vehicle/${escapeHtml(identity.id)}">JSON</a> · <a href="${SITE}/methodology">Methodology</a></p>` +
    `</article></main>`;
  const image = identity.primary_image_url && isSafeHttpUrl(identity.primary_image_url)
    ? identity.primary_image_url
    : null;
  return {
    title,
    description,
    path: report.path,
    type: 'website',
    image,
    body,
    head: ldScript(vehicleJsonLd(report)),
  };
}
