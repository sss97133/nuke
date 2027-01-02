/**
 * Display helpers for the Live Floor cards: human source names, usable titles,
 * and a price label that never renders as a bare em dash.
 */

import { resolveSourceLogo } from '../kit/sourceLogo';
import { getPlatformDisplayName, normalizePlatform } from '../services/platformNomenclature';

/** Labels for slugs the shared platform map does not (yet) cover. */
const SOURCE_LABELS: Record<string, string> = {
  bat: 'Bring a Trailer',
  bringatrailer: 'Bring a Trailer',
  bring_a_trailer: 'Bring a Trailer',
  collecting_cars: 'Collecting Cars',
  'collecting-cars': 'Collecting Cars',
  collectingcars: 'Collecting Cars',
  gr_auto_gallery: 'GR Auto Gallery',
  'gr-auto-gallery': 'GR Auto Gallery',
  gmtv_garage: 'GMTV Garage',
  'gmtv-garage': 'GMTV Garage',
  'gmtv garage': 'GMTV Garage',
  fourbie_exchange: 'Fourbie Exchange',
  maple_motors: 'Maple Motors',
  affordable_classics: 'Affordable Classics',
  motorcars_111: '111 Motorcars',
  cascio_motors: 'Cascio Motors',
  city_of_cars: 'City of Cars',
  garage_kept_motors: 'Garage Kept Motors',
  blue_chip_fleet: 'Blue Chip Fleet',
  motorcars_international: 'Motorcars International',
  the_shop_clubs: 'The Shop Clubs',
  fantasy_junction: 'Fantasy Junction',
  mohr_imports: 'Mohr Imports',
  grand_prix_classics: 'Grand Prix Classics',
  wob_cars: 'Wob',
  hartek: 'Hartek',
  griots_motors: 'Griots Motors',
  motor_vault: 'Motor Vault',
  autosport_designs: 'Autosport Designs',
  jamesedition: 'JamesEdition',
  'rm-sothebys': "RM Sotheby's",
  rm_sothebys: "RM Sotheby's",
  rmsothebys: "RM Sotheby's",
};

const ACRONYMS = new Set([
  'bmw', 'gm', 'gmc', 'vw', 'gt', 'gto', 'gts', 'gtb', 'gt6', 'rs', 'ss', 'svt', 'trd', 'sr5',
  'ltd', 'rwd', 'fwd', 'awd', '4wd', 'yj', 'tj', 'cj', 'lj', 'xj', 'zj', 'wj',
  'k5', 'k10', 'k20', 'k30', 'c10', 'c20', 'c30', 'pt', 'amg', 'srt',
  'xlt', 'fx4', 'fx2', 'lariat', 'f150', 'f250', 'f350', 'f450', 'f550',
  'c1500', 'c2500', 'c3500', 'k1500', 'k2500', 'k3500', 'suv', 'suvs',
]);

const SMALL_WORDS = new Set(['a', 'an', 'and', 'at', 'by', 'for', 'from', 'in', 'of', 'on', 'or', 'the', 'to', 'with']);

/** eBay Motors (and similar) leave the category in the model field when no trim is known. */
const CATEGORY_SUFFIX =
  /(?:^|\s)Other(?:\s+(Pickups?|Pickup\s+Trucks?|Cars(?:\s*&\s*Trucks)?|Trucks?|Vehicles?|Motorcycles?|Trailers?|Vans?|SUVs?))?$/i;

export function humanSourceName(raw: string | null | undefined): string {
  const s = String(raw ?? '').trim();
  if (!s) return '';
  const key = s.toLowerCase();
  if (SOURCE_LABELS[key]) return SOURCE_LABELS[key];
  if (normalizePlatform(s) !== 'unknown') return getPlatformDisplayName(s);
  return s
    .split(/[_-]+/g)
    .filter(Boolean)
    .map((word, i) => titleCaseWord(word, i === 0))
    .join(' ');
}

export function sourceLogoUrl(raw: string | null | undefined): string | null {
  const label = humanSourceName(raw);
  return resolveSourceLogo(label, raw) ?? resolveSourceLogo(raw) ?? null;
}

export function formatCardPrice(amount: number | null | undefined, bid = false): string {
  if (amount == null || !Number.isFinite(Number(amount)) || Number(amount) <= 0) return 'no price yet';
  const formatted = `$${Math.round(Number(amount)).toLocaleString('en-US')}`;
  return bid ? `BID ${formatted}` : formatted;
}

export function cardPriceText(row: {
  live_bid_cents?: number | null;
  asking_price?: number | null;
  sold_price?: number | null;
}): string {
  if (row.live_bid_cents != null && row.live_bid_cents > 0) {
    return formatCardPrice(Math.round(row.live_bid_cents / 100), true);
  }
  if (row.asking_price != null && row.asking_price > 0) return formatCardPrice(row.asking_price);
  if (row.sold_price != null && row.sold_price > 0) return formatCardPrice(row.sold_price);
  return 'no price yet';
}

export function displayVehicleTitle(row: {
  year?: number | string | null;
  make?: string | null;
  model?: string | null;
}): string {
  const year = row.year == null || row.year === '' ? '' : String(row.year);
  const make = cleanPart(row.make);
  const model = cleanPart(row.model);
  return [year, make, model].filter(Boolean).join(' ') || 'Vehicle';
}

export function hasUsableImage(url: string | null | undefined): boolean {
  if (!url) return false;
  const t = url.trim();
  return /^(https?:\/\/|\/\/|\/)/i.test(t);
}

function cleanPart(raw: string | null | undefined): string {
  if (!raw) return '';
  let s = raw.replace(/\s+/g, ' ').trim();
  s = s.replace(CATEGORY_SUFFIX, (match, category: string | undefined) => {
    const prefix = match.startsWith(' ') ? ' ' : '';
    if (category && /pickup/i.test(category)) return `${prefix}Pickup`;
    if (category && /truck/i.test(category) && !/cars/i.test(category)) return `${prefix}Truck`;
    return '';
  }).trim();
  return titleCaseName(s);
}

function titleCaseName(s: string): string {
  return s
    .split(' ')
    .map((word, i) => {
      if (word.includes('-')) {
        return word
          .split('-')
          .map((part, j) => titleCaseWord(part, i === 0 && j === 0))
          .join('-');
      }
      return titleCaseWord(word, i === 0);
    })
    .join(' ');
}

function titleCaseWord(word: string, isFirst: boolean): string {
  if (!word) return word;
  const lower = word.toLowerCase();
  const alnum = lower.replace(/[^a-z0-9]/g, '');
  if (ACRONYMS.has(alnum)) {
    return word.toUpperCase();
  }
  if (/^\d+x\d+$/i.test(word)) return lower;
  if (!isFirst && SMALL_WORDS.has(lower)) return lower;
  return word.charAt(0).toUpperCase() + word.slice(1).toLowerCase();
}
