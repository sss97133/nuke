/**
 * Reads the catalogue a WooCommerce store publishes for anyone at /wp-json/wc/store. These shops did not sign up, so a store is asked less
 * often than a partner (migration 20261230194700), and its no is the end of it.
 *
 *   robots.txt  Read first, every time. What it closes to every reader is not asked for, and its crawl-delay is kept.
 *   Visible     Only what the shop shows in its catalogue. Left to itself the API also lists hidden products, and shops use those for one
 *               client's order or deposit.
 *   Once        A translated store lists every piece once per language. The English listing is kept and the others are counted.
 *   Whole       The store counts its own products on every page.
 *   Currency    Every price names its own. Prices in two currencies prove neither, and nothing is handed on.
 *   Refusal     401, 403, 451, or a robots.txt that closes the catalogue: concierge_partner_miss leaves the shop alone from then on.
 */
import { amount, asker, type Io, kindOf, type Piece, plain, type Reading, Stop, text } from "./feed.ts";

type Named = { name: string; link?: string };
export type StoreProduct = {
  id: number; name: string; permalink?: string; sku?: string; on_sale?: boolean; is_in_stock?: boolean; is_on_backorder?: boolean;
  short_description?: string; description?: string; price_html?: string;
  prices?: {
    price?: string; regular_price?: string; price_range?: { min_amount: string; max_amount: string } | null;
    currency_code?: string; currency_minor_unit?: number;
  };
  images?: { src: string; srcset?: string }[]; categories?: Named[]; brands?: Named[]; variations?: unknown[];
};

const PAGE = 100; // the most one page holds
const PATHS = ["/wp-json/wc/store/v1/products", "/wp-json/wc/store/products"]; // an old store knows only the second

/** What a robots.txt lets us read (RFC 9309): the rules for our name, or else for everyone; the longest that matches wins, a tie allows. */
export function robots(file: string, me = "deno"): { allows: (path: string) => boolean; delay_s: number } {
  const groups: { who: string[]; rules: { allow: boolean; path: string }[]; delay_s: number }[] = [];
  let naming = false;
  for (const line of file.split(/\r?\n/)) {
    const [, key = "", value = ""] = line.replace(/#.*/, "").match(/^\s*([a-z-]+)\s*:\s*(.*?)\s*$/i) ?? [];
    if (key.toLowerCase() === "user-agent") {
      if (!naming) groups.push({ who: [], rules: [], delay_s: 0 });
      groups.at(-1)!.who.push(value.toLowerCase());
      naming = true;
    } else if (key && groups.length) {
      naming = false;
      if (/^(dis)?allow$/i.test(key) && value) groups.at(-1)!.rules.push({ allow: /^allow$/i.test(key), path: value });
      if (/^crawl-delay$/i.test(key)) groups.at(-1)!.delay_s = Number(value) || 0;
    }
  }
  const named = groups.filter((g) => g.who.includes(me));
  const ours = named.length ? named : groups.filter((g) => g.who.includes("*"));
  const matches = (rule: string, path: string) =>
    new RegExp("^" + rule.replace(/\*+/g, "*").replace(/[.+?^{}()|[\]\\]|\$(?!$)/g, "\\$&").replaceAll("*", ".*")).test(path);
  return {
    delay_s: Math.max(0, ...ours.map((g) => g.delay_s)),
    allows: (path) => {
      const hits = ours.flatMap((g) => g.rules).filter((r) => matches(r.path, path));
      const longest = Math.max(0, ...hits.map((r) => r.path.length));
      return !hits.length || hits.some((r) => r.allow && r.path.length === longest);
    },
  };
}

const NAMED: Record<string, string> = { amp: "&", quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " " };
/** WordPress writes for a page: &#8211; is a dash. Half a surrogate pair is no letter, and PostgreSQL refuses it. */
export function letters(s: string): string {
  return s.replace(/&(?:#(\d{1,7})|#x([0-9a-f]{1,6})|(amp|quot|apos|lt|gt|nbsp));/gi, (_, dec, hex, name) => {
    if (name) return NAMED[name.toLowerCase()];
    const code = dec ? Number(dec) : parseInt(hex, 16);
    return !code || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff) ? " " : String.fromCodePoint(code);
  });
}

/** The broadest of a piece's categories: "Shoes", not "Mid Heels". A category's address names its parents. */
function sectionOf(p: StoreProduct): string | null {
  const depth = (c: Named) => (c.link ?? "").split("/").filter(Boolean).length;
  const filed = (p.categories ?? []).filter((c) => !/^(uncategori[sz]ed|non class)/i.test(c.name)).sort((a, b) => depth(a) - depth(b));
  return plain(filed[0]?.name, letters);
}

const PER: [RegExp, string][] = [
  [/^(day|jour)/, "day"], [/^(hour|heure)/, "hour"], [/^(week|semaine)/, "week"], [/^(night|nuit)/, "night"], [/^(month|mois)/, "month"],
  [/^person/, "person"], [/^(each|unit|item|pi[eè]ce|article)/, "each"],
];
/** What a price buys. A rental's is for a time, and only the price as the shop shows it says so: "25,00 € / day". */
function unitOf(shown: string | undefined): string {
  const per = plain(shown, letters)?.toLowerCase().match(/(?:\/|\bper\b|\bpar\b)\s*(\p{L}\S*)/u)?.[1];
  return per ? PER.find(([word]) => word.test(per))?.[1] ?? per.slice(0, 20) : "each";
}

/** WordPress keeps copies of a photograph in several sizes. A phone wants the one near 800 px: the original can be megabytes. */
function photo({ src, srcset }: { src: string; srcset?: string }, source: string) {
  const near = [...(srcset ?? "").matchAll(/(https:\/\/\S+) (\d+)w/g)].map(([, url, wide]) => ({ url, off: Math.abs(Number(wide) - 800) }))
    .sort((a, b) => a.off - b.off)[0];
  return { url: src, ...(near && near.off <= 200 && near.url !== src && { copy: near.url }), type: "image" as const, source };
}

export function storePiece(p: StoreProduct, shop: string, readAt: string): Piece {
  // 0 is how a store says that it gives no price. An old store leaves the minor unit out and gives whole euros.
  const money = (raw: string | undefined) => (amount(raw) ?? 0) / 10 ** (p.prices?.currency_minor_unit ?? 0) || null;
  const price = money(p.prices?.price), before = money(p.prices?.regular_price), range = p.prices?.price_range;
  const section = sectionOf(p), unit = unitOf(p.price_html);
  return {
    name: plain(p.name, letters) ?? String(p.id),
    description: plain(p.short_description, letters) ?? plain(p.description, letters),
    kind: kindOf(section), price, price_unit: unit,
    media: [...new Map((p.images ?? []).filter((i) => i.src).map((i) => [i.src, i])).values()].slice(0, 4).map((i) => photo(i, shop)),
    structured_data: {
      product_type: section, brand: plain(p.brands?.[0]?.name, letters),
      categories: (p.categories ?? []).map((c) => plain(c.name, letters)).filter(Boolean), sku: text(p.sku),
      ...(unit === "each" && {
        compare_at_price: p.on_sale && price && before && before > price ? before : null,
        ...(range && { price_min: money(range.min_amount), price_max: money(range.max_amount) }),
      }),
      variant_count: p.variations?.length ?? 0, availability: { in_stock: p.is_in_stock ?? null, backorder: p.is_on_backorder ?? false },
    },
    observed_at: readAt, provenance: { external_id: String(p.id), url: text(p.permalink) ?? `https://${shop}` },
  };
}

export async function readStore(shop: string, io: Io): Promise<{ pieces: Piece[]; reading: Reading }> {
  const reading: Reading = {
    method: "woocommerce_store_api", published: null, country: null, currency: null, pages: 0, ended: false, waited_s: 0,
  };
  const listed = new Map<number, Piece>(); // by id: a page that shifts while it is read repeats a piece
  const ask = asker(shop, null, io, reading);
  const leftAlone = (status: number, path: string) => {
    reading.refused = { retry_after_s: null, at: new Date(io.now()).toISOString(), ...reading.refused, status, path, wants: "left_alone" };
  };
  let root = PATHS[0];
  try {
    const rules = robots((await ask("/robots.txt", { missingIsFine: true, words: true }))?.body ?? "");
    while (!reading.ended) {
      const path = `${root}?catalog_visibility=catalog&per_page=${PAGE}&page=${reading.pages + 1}`;
      if (!rules.allows(path)) {
        leftAlone(200, "/robots.txt");
        throw new Stop(`its robots.txt closes ${path}`);
      }
      const got = await ask(path, { missingIsFine: root === PATHS[0] && !reading.pages, pause: Math.max(1, rules.delay_s) * 1000 });
      if (!got) {
        root = PATHS[1];
        continue;
      }
      const products: StoreProduct[] = got.body;
      if (!Array.isArray(products)) throw new Stop(`${path} answered without products`);
      const readAt = new Date(io.now()).toISOString();
      for (const p of products) {
        const currency = text(p.prices?.currency_code);
        reading.currency ??= currency;
        if (currency !== reading.currency) {
          listed.clear();
          throw new Stop(`its prices are in ${reading.currency} and in ${currency ?? "no currency it names"}`);
        }
        listed.set(p.id, storePiece(p, shop, readAt));
      }
      reading.pages++;
      reading.published = amount(got.headers.get("x-wp-total"));
      reading.ended = products.length < PAGE || reading.pages >= (amount(got.headers.get("x-wp-totalpages")) ?? Infinity);
    }
  } catch (e) {
    if (!(e instanceof Stop)) throw e;
    reading.stopped = e.message;
    if ([401, 403, 451].includes(reading.refused?.status ?? 0)) leftAlone(reading.refused!.status, reading.refused!.path);
  }
  // Nearly every piece: a store that has translated only a few is kept whole, in its own language.
  const all = [...listed.values()], english = all.filter((p) => /^https?:\/\/[^/]+\/en\//.test(p.provenance.url));
  const pieces = english.length * 10 >= (all.length - english.length) * 9 && english.length ? english : all;
  if (pieces.length < all.length) {
    reading.other_language = all.length - pieces.length;
    if (reading.published !== null) reading.published -= reading.other_language;
  }
  const priced = pieces.find((p) => p.price);
  if (priced) {
    reading.witness = { external_id: priced.provenance.external_id, price: priced.price, price_currency: reading.currency, url: `https://${shop}${root}` };
  }
  return { pieces, reading };
}
