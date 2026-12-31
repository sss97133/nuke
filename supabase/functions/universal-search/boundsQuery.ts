/**
 * Price limits and year ranges typed in a search: "Ford Bronco 1966-1977 under 25k", "Porsche 911 over $50,000".
 * The reader must apply them before it takes a page. Without that, "Ford Bronco under 25k" returned the 94 dearest
 * Broncos (2026-12-20) and the page's own price filter then removed every one.
 * Same price phrases and year ranges as the page's parser (nuke_frontend/src/lib/search/queryParser.ts), plus
 * "before 1980" and "after 1990". A single year stays a search word.
 * The rest of the query is what the vehicle must match.
 */
export interface BoundsQuery {
  words: string;
  priceMin?: number;
  priceMax?: number;
  yearMin?: number;
  yearMax?: number;
}

const AMOUNT = String.raw`\$?\s*(\d[\d,]*(?:\.\d+)?)\s*(k)?\b`;
const YEARS = /\b((?:18|19|20)\d{2})\s*[-–]\s*((?:18|19|20)\d{2})\b/;
const BEFORE = /(?:^|\s)(?:before|pre|prior to|older than)[\s-]*((?:18|19|20)\d{2})\b(?!\s*[-–]\s*\d)/i;
const AFTER = /(?:^|\s)(after|post|newer than|since)[\s-]*((?:18|19|20)\d{2})\b(?!\s*[-–]\s*\d)/i;
const PRICES = new RegExp(String.raw`(?:^|\s)\$?\s*(\d[\d,]*(?:\.\d+)?)\s*(k)?\s*[-–]\s*${AMOUNT}`, 'i');
const UNDER = new RegExp(String.raw`(?:^|\s)(?:under|below|less than|up to|at most|max|budget(?:\s+of)?|<)\s*:?\s*${AMOUNT}`, 'i');
const OVER = new RegExp(String.raw`(?:^|\s)(?:over|above|more than|at least|min|>)\s*:?\s*${AMOUNT}`, 'i');

const dollars = (digits: string, k: string | undefined) => Number(digits.replace(/,/g, '')) * (k ? 1000 : 1);
// "under 25" on a car search is not a price, and "over 4 doors" is not one either.
const isPrice = (n: number) => Number.isFinite(n) && n >= 500 && n <= 100_000_000;

/** The limits and the remaining words, or null when the query types no limit or nothing else. */
export function parseBoundsQuery(query: string): BoundsQuery | null {
  let rest = query.trim().replace(/\s+/g, ' ');
  const out: Omit<BoundsQuery, 'words'> = {};

  const years = rest.match(YEARS);
  if (years && Number(years[1]) < Number(years[2])) {
    out.yearMin = Number(years[1]);
    out.yearMax = Number(years[2]);
    rest = rest.replace(years[0], ' ');
  }
  if (out.yearMin === undefined) {
    const before = rest.match(BEFORE);
    if (before) {
      out.yearMax = Number(before[1]) - 1;
      rest = rest.replace(before[0], ' ');
    }
    const after = rest.match(AFTER);
    if (after) {
      out.yearMin = Number(after[2]) + (/since/i.test(after[1]) ? 0 : 1);
      rest = rest.replace(after[0], ' ');
    }
  }
  const range = rest.match(PRICES);
  // "$20k-30k" or "20-30k": a k on the second amount covers the first. A bare "12-15" is not a price.
  if (range && (range[2] || range[4] || /\$/.test(range[0]))) {
    const max = dollars(range[3], range[4]);
    const min = dollars(range[1], range[2] ?? (Number(range[1].replace(/,/g, '')) < 1000 ? range[4] : undefined));
    if (isPrice(min) && isPrice(max) && min < max) {
      out.priceMin = min;
      out.priceMax = max;
      rest = rest.replace(range[0], ' ');
    }
  }
  if (out.priceMax === undefined) {
    const under = rest.match(UNDER);
    if (under && isPrice(dollars(under[1], under[2]))) {
      out.priceMax = dollars(under[1], under[2]);
      rest = rest.replace(under[0], ' ');
    }
    const over = rest.match(OVER);
    if (over && isPrice(dollars(over[1], over[2]))) {
      out.priceMin = dollars(over[1], over[2]);
      rest = rest.replace(over[0], ' ');
    }
  }
  // "for sale" is not a word of any car; live asks come first in these results anyway.
  const words = rest.replace(/\bfor sale\b/gi, ' ').replace(/\s+/g, ' ').trim();
  return Object.keys(out).length && /[a-z0-9]/i.test(words) ? { words, ...out } : null;
}
