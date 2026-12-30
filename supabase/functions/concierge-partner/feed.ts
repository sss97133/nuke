/**
 * Reads a Shopify shop's published catalogue, slowly, and says how the shop answered (store.ts reads WooCommerce). It decides nothing about rows:
 * concierge_partner_land (migration 20261230093700) lands the pieces, and only when the reading proves its currency.
 *
 *   Currency  products.json gives prices without one, and Shopify converts them to the money of whoever asks. So every request
 *             names the shop's own country, every page whose cart cookie names another currency stops the run, and one piece's
 *             own page must show the feed's price in the shop's currency (the witness).
 *   Whole     the shop's own count of published products says when the feed was read to its end.
 *   Refusal   A 429 can ask the reader to sign its requests ("accept-signature: ... web-bot-auth"), with a signature only the shop's
 *             owner can make. Waiting it out did not help, so the run stops there and says so, and the job asks again hours later.
 *             It goes by who asks and from where: on 2026-12-30 five shops refused this reader run on a Mac, and the deployed
 *             function then read the first two it asked to their end, unsigned. Any other "too many" is waited out for the time the
 *             shop asks, up to a minute and twice at most. Requests go out under the runtime's own name, from the function's address.
 */

export type Io = {
  get: (url: string, init: RequestInit) => Promise<Response>;
  sleep: (ms: number) => Promise<void>;
  now: () => number;
};

type Variant = {
  id: number; price: string; sku?: string | null; compare_at_price?: string | null;
  /** The public feed says it; the Admin API gives the stock behind it instead. */
  available?: boolean; inventory_management?: string | null; inventory_policy?: string; inventory_quantity?: number;
};
export type Product = {
  id: number; title: string; handle?: string; body_html?: string | null; product_type?: string; vendor?: string;
  tags?: string[] | string; published_at?: string | null; images?: { src: string }[]; variants?: Variant[];
};

/** What a shop gave us to read with: nothing, the signature its owner made for crawlers, or an Admin API token. */
export type Key = { headers: Record<string, string>; admin: boolean } | null;

/** The columns of concierge_products a feed fills. */
export type Piece = {
  name: string; description: string | null; kind: string; price: number | null; price_unit?: string;
  media: { images?: string[] } | { url: string; copy?: string; type: "image"; source: string }[]; // copy: about 800 px wide, where the store keeps one
  structured_data: Record<string, unknown>; observed_at: string; provenance: { external_id: string; url: string };
};

/** Stored on the run (concierge_partner_sync_runs.reading). */
export type Reading = {
  method: "shopify_public_feed" | "shopify_admin_api" | "woocommerce_store_api";
  published: number | null; country: string | null; currency: string | null;
  other_language?: number; // listings of a translated store left out, and not counted in published
  pages: number; ended: boolean; waited_s: number;
  witness?: { external_id: string; price: number | null; price_currency: string | null; url: string };
  stopped?: string;
  refused?: { status: number; path: string; at: string; retry_after_s: number | null; wants?: "signature" | "left_alone" };
};

const PAGE = 250; // the most products one page holds
const PAUSE_MS = 1_000; // between two requests to a shop
const WAITS = 2;
const WAIT_MAX_S = 60; // a longer wait belongs to the next run
const WAIT_UNSAID_S = 15; // the shop said "too many" and not for how long
const ANSWER_MS = 20_000;
const READ_MS = 110_000; // the gateway drops a request at 150 s, and landing needs the rest
const ADMIN = "/admin/api/2024-10"; // Shopify answers an older version with the oldest it still supports

/** The shop did not let us read on, or answered something that is not its catalogue. Never our own fault. */
export class Stop extends Error {}

/**
 * The connection's stored secret. A crawler signature is the three header values Shopify shows the shop's owner (Online Store >
 * Preferences > Crawler access): one domain, 90 days at most. https://help.shopify.com/en/manual/promoting-marketing/seo/crawling-your-store
 */
export function keyOf(secret: string | null): Key {
  if (!secret) return null;
  if (!secret.startsWith("{")) return { headers: { "X-Shopify-Access-Token": secret }, admin: true };
  const s = JSON.parse(secret);
  return {
    headers: { "Signature-Input": s.signature_input, "Signature": s.signature, "Signature-Agent": s.signature_agent ?? '"https://shopify.com"' },
    admin: false,
  };
}

/** Shopify sends "" for an unset field, and "" hides from every IS NULL downstream. */
export function text(raw: string | null | undefined): string | null {
  // deno-lint-ignore no-control-regex
  return (raw ?? "").replace(/\u0000/g, "").trim() || null;
}

export function kindOf(productType: string | null | undefined): string {
  const t = (productType ?? "").toLowerCase();
  // Whole words: "ESPADRILLES" is not a spa and "Party" is not art.
  if (/\b(art|artworks?|paintings?|sculptures?|prints?|photograph\w*)\b/.test(t)) return "artwork";
  if (/\b(spa|massages?|treatments?)\b/.test(t)) return "treatment";
  if (/\b(experiences?|excursions?|charters?|class|classes)\b/.test(t)) return "experience";
  return "retail_item";
}

/** The words of a page's text, 600 characters at most. `read` turns the page's escapes into letters before the cut. */
export function plain(html: string | null | undefined, read = (s: string) => s): string | null {
  const words = text(read((html ?? "").replace(/<(style|script)\b[^>]*>[\s\S]*?<\/\1>/gi, " ").replace(/<[^>]+>/g, " ")).replace(/\s+/g, " "));
  // Never half an emoji: PostgreSQL refuses it, and the whole landing with it.
  return words && words.slice(0, 600).replace(/[\uD800-\uDBFF]$/, "");
}

const buyable = (v: Variant): boolean =>
  v.available ?? (!v.inventory_management || v.inventory_policy === "continue" || (v.inventory_quantity ?? 0) > 0);

/** `available` stays true for a pre-order, because it can be bought; that it is one is only in the tags. Both are kept. */
export function availability(variants: Variant[], tags: string[]) {
  const preorder = tags.filter((t) => /^(pre.?order|pre.?sale)/i.test(t.trim()));
  const open = variants.filter(buyable).length;
  return {
    in_stock: variants.length ? open > 0 : null, variants_available: open, variants_total: variants.length,
    preorder: preorder.length > 0, preorder_tags: preorder,
  };
}

export const amount = (raw: string | null | undefined): number | null => {
  const n = Number(text(raw) ?? NaN);
  return Number.isFinite(n) ? n : null;
};

export function pieceOf(p: Product, shop: string, readAt: string): Piece {
  const variants = p.variants ?? [];
  const tags = (typeof p.tags === "string" ? p.tags.split(",") : p.tags ?? []).map(text).filter((t) => t !== null);
  const images = (p.images ?? []).slice(0, 4).map((i) => i.src);
  return {
    name: text(p.title) ?? p.handle ?? String(p.id),
    description: plain(p.body_html),
    kind: kindOf(p.product_type),
    price: amount(variants[0]?.price),
    media: images.length ? { images } : {},
    structured_data: {
      product_type: text(p.product_type), vendor: text(p.vendor), tags, sku: text(variants[0]?.sku),
      compare_at_price: amount(variants[0]?.compare_at_price) || null, // "0.00" is Shopify's "not set"
      variants: variants.length, availability: availability(variants, tags), published_at: text(p.published_at),
    },
    observed_at: readAt,
    provenance: { external_id: String(p.id), url: p.handle ? `https://${shop}/products/${p.handle}` : `https://${shop}` },
  };
}

/** Retry-After in seconds: a number, or a date. */
export function retryAfter(header: string | null, now: number): number | null {
  if (!text(header)) return null;
  const s = Number(header);
  if (Number.isFinite(s)) return Math.max(0, Math.ceil(s));
  const at = Date.parse(header!);
  return Number.isNaN(at) ? null : Math.max(0, Math.ceil((at - now) / 1000));
}

const cartCurrency = (h: Headers) => h.getSetCookie().map((c) => c.match(/^cart_currency=([A-Z]{3})\b/)?.[1]).find(Boolean);

/**
 * One shop, asked for one page at a time. A refusal stops the run and is written on the reading; "too many" is waited out for the time the shop
 * asks, twice at most.
 */
export function asker(shop: string, key: Key, io: Io, reading: Reading) {
  const start = io.now();
  let asked = 0, waits = 0;
  // deno-lint-ignore no-explicit-any
  return async function ask(path: string, { missingIsFine = false, words = false, pause = PAUSE_MS } = {}): Promise<{ body: any; headers: Headers } | null> {
    for (;;) {
      if (asked++) await io.sleep(pause);
      if (io.now() - start > READ_MS) throw new Stop(`out of time before ${path}`);
      let res: Response, raw: string;
      try {
        // A key is for this shop's address alone: never carried along a redirect.
        res = await io.get(`https://${shop}${path}`, {
          headers: key?.headers ?? {}, redirect: key ? "manual" : "follow", signal: AbortSignal.timeout(ANSWER_MS),
        });
        raw = await res.text();
      } catch (e) {
        throw new Stop(`${path}: no answer (${e instanceof Error ? e.message : e})`);
      }
      if (res.ok) {
        try {
          return { body: words ? raw : JSON.parse(raw), headers: res.headers };
        } catch {
          throw new Stop(`${path} answered a page, not the feed`);
        }
      }
      if (missingIsFine && res.status === 404) return null;
      const said = retryAfter(res.headers.get("retry-after"), io.now());
      const wait = said ?? WAIT_UNSAID_S;
      const unsigned = (res.headers.get("accept-signature") ?? "").includes("web-bot-auth");
      if (!unsigned && [429, 430, 503].includes(res.status) && waits < WAITS && wait <= WAIT_MAX_S && io.now() - start + wait * 1000 < READ_MS) {
        waits++;
        reading.waited_s += wait;
        await io.sleep(wait * 1000);
        continue;
      }
      reading.refused = {
        status: res.status, path, at: new Date(io.now()).toISOString(), retry_after_s: said, ...(unsigned && { wants: "signature" as const }),
      };
      throw new Stop(`${path} answered ${res.status}` + (
        unsigned && key ? ": the shop does not take our crawler signature (another domain, or past its date)"
        : unsigned ? ": it asked for a crawler signature, which the shop's owner can make (Shopify admin, Online Store > Preferences > Crawler access)"
        : said === null ? "" : `, ask again in ${said} s`));
    }
  };
}

export async function readShop(shop: string, key: Key, io: Io): Promise<{ pieces: Piece[]; reading: Reading }> {
  const reading: Reading = {
    method: key?.admin ? "shopify_admin_api" : "shopify_public_feed",
    published: null, country: null, currency: null, pages: 0, ended: false, waited_s: 0,
  };
  const pieces = new Map<string, Piece>(); // by id: a page that shifts while it is read repeats a piece
  const ask = asker(shop, key, io, reading);

  // One piece's own page, up to three in case one is changing price as we read.
  async function witness(products: Product[]): Promise<boolean> {
    for (const p of products.filter((p) => p.handle && Number(p.variants?.[0]?.price) > 0).slice(0, 3)) {
      const path = `/products/${p.handle}.json?country=${reading.country}`;
      const page = await ask(path, { missingIsFine: true });
      // deno-lint-ignore no-explicit-any
      const v = page?.body?.product?.variants?.find((v: any) => v.id === p.variants![0].id);
      if (!v) continue;
      reading.witness = {
        external_id: String(p.id), price: amount(v.price), price_currency: text(v.price_currency), url: `https://${shop}${path}`,
      };
      if (reading.witness.price === amount(p.variants![0].price) && reading.witness.price_currency === reading.currency) return true;
    }
    return false;
  }

  try {
    if (key?.admin) {
      // No shop has granted a token yet (2026-12-30), so this half has met only the test's copy of the API. Its prices are in the
      // shop's own money by contract: no page needs to vouch for them.
      const about = (await ask(`${ADMIN}/shop.json`))!.body.shop;
      reading.currency = text(about?.currency);
      reading.country = text(about?.country_code);
      reading.published = (await ask(`${ADMIN}/products/count.json?status=active&published_status=published`))!.body.count ?? null;
    } else {
      const about = (await ask("/meta.json"))!.body;
      reading.currency = text(about.currency);
      reading.country = text(about.country);
      reading.published = about.published_products_count ?? null;
    }
    if (!reading.currency || !reading.country) throw new Stop("the shop does not say its currency and country");

    let next: string | null = key?.admin
      ? `${ADMIN}/products.json?limit=${PAGE}&status=active&published_status=published`
      : `/products.json?limit=${PAGE}&country=${reading.country}&page=1`;
    let vouched = false;
    while (next) {
      const path: string = next;
      const { body, headers } = (await ask(path))!;
      const currency = cartCurrency(headers);
      if (currency && currency !== reading.currency) throw new Stop(`${path} answered in ${currency}, and the shop sells in ${reading.currency}`);
      const products: Product[] = body.products;
      if (!Array.isArray(products)) throw new Stop(`${path} answered without products`);
      const readAt = new Date(io.now()).toISOString();
      for (const p of products) pieces.set(String(p.id), pieceOf(p, shop, readAt));
      reading.pages++;

      if (key?.admin) {
        const p = products.find((p) => Number(p.variants?.[0]?.price) > 0);
        if (p && !reading.witness) {
          reading.witness = {
            external_id: String(p.id), price: amount(p.variants![0].price), price_currency: reading.currency, url: `https://${shop}${path}`,
          };
        }
        next = headers.get("link")?.match(/<https:\/\/[^/]+([^>]+)>;\s*rel="next"/)?.[1] ?? null;
        reading.ended = next === null;
      } else {
        // Reading on is pointless when no page vouches for the currency: nothing would land.
        if (!vouched && products.some((p) => Number(p.variants?.[0]?.price) > 0) && !(vouched = await witness(products))) break;
        reading.ended = !products.length || (products.length < PAGE && pieces.size >= (reading.published ?? 0));
        next = reading.ended ? null : `/products.json?limit=${PAGE}&country=${reading.country}&page=${reading.pages + 1}`;
      }
    }
  } catch (e) {
    if (!(e instanceof Stop)) throw e;
    reading.stopped = e.message;
  }
  return { pieces: [...pieces.values()], reading };
}
