/**
 * Hagerty Marketplace's open auctions, for the board and the monitored_auctions schedule. Its search page carries every open
 * lot's bid, count and close, so one page read covers what a lot page each would.
 */
import { retainFetchedCapture } from "../_shared/archiveFetch.ts";
import { fetchPage } from "../_shared/hybridFetcher.ts";
import { softWrite } from "../_shared/writeResult.ts";

/** One open lot on Hagerty Marketplace's search page, from the Apollo state the page server-renders. */
export interface HagertyLot {
  id: string;
  url: string;
  title: string;
  year: number | null;
  make: string | null;
  model: string | null;
  ends: string;
  current_bid: number | null; // dollars (the page carries cents)
  bid_count: number | null;
  has_reserve: boolean | null;
  image: string | null;
  node: Record<string, unknown>; // the page's own document for the lot
}

/**
 * The open auctions on one search page. The page lists auctions first, by close, then classifieds: `full` says every place
 * on it is an auction, so the next page may hold more. Null when the page is not in the shape read here: never an empty board.
 */
export function parseHagertyBoard(html: string, now: number): { lots: HagertyLot[]; full: boolean; unread: number } | null {
  const text = html.match(/<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]+?)<\/script>/)?.[1];
  let state: any, places: any[] | undefined; // deno-lint-ignore-line no-explicit-any
  try {
    state = JSON.parse(text ?? "null")?.props?.pageProps?.__APOLLO_STATE__;
    const under = (o: any, name: string) => Object.entries(o ?? {}).find(([k]) => k.startsWith(name))?.[1] as any; // deno-lint-ignore-line no-explicit-any
    places = under(under(state?.ROOT_QUERY?.marketplaceSearch?.search, "marketplaceExplore"), "paginated")?.edges;
  } catch { return null; }
  if (!Array.isArray(places) || places.length === 0) return null;
  const href = new Map([...html.matchAll(/href="(\/marketplace\/auction\/[^"?#]+\/([A-Za-z0-9-]+))"/g)].map((m) => [m[2], m[1]]));
  const auctions = places.map((p) => state[p?.node?.__ref]).filter((n) => n?.__typename === "AuctionVehicleSearchNode");
  const lots: HagertyLot[] = [];
  let unread = 0;
  for (const n of auctions) {
    if (n.status !== "ACTIVE" || Date.parse(n.endDateTime) <= now) continue;
    const path = href.get(n.id);
    if (!path || !Number.isFinite(Date.parse(n.endDateTime))) { unread++; continue; }
    const cents = n.currentHighestBid?.amount;
    lots.push({
      id: n.id, url: `https://www.hagerty.com${path}`, title: n.auctionTitle ?? [n.year, n.make, n.model].filter(Boolean).join(" "),
      year: /^\d{4}$/.test(n.year ?? "") ? Number(n.year) : null, make: n.make ?? null, model: n.model ?? null, ends: n.endDateTime,
      current_bid: typeof cents === "number" && cents > 0 ? cents / 100 : null,
      bid_count: Number.isInteger(n.successfulBidCount) ? n.successfulBidCount : null,
      has_reserve: typeof n.hasReserve === "boolean" ? n.hasReserve : null, image: n.mainPhoto?.url ?? null, node: n,
    });
  }
  return { lots, full: auctions.length === places.length, unread };
}

const HAGERTY_REFUSED = "Hagerty refused ";
const HAGERTY_STOP_MS = 24 * 3_600_000;

/** The source row's error when a page was refused. Its time is what hagertyStopped() reads, so the text is the stop. */
export function hagertyRefusal(page: { html: string | null; error?: string; statusCode?: number }, now: number): string | null {
  const refused = !page.html && ([401, 403, 429, 451].includes(page.statusCode ?? 0)
    || /blocked|forbidden|captcha|challenge|auth_required|login/i.test(page.error ?? ""));
  return refused ? `${HAGERTY_REFUSED}${new Date(now).toISOString()} (${page.error ?? `HTTP ${page.statusCode}`}): no request for 24 hours` : null;
}

/** True for 24 hours after a refusal: no page is asked for, by this route or another. */
export function hagertyStopped(lastError: string | null | undefined, now: number): boolean {
  if (!lastError?.startsWith(HAGERTY_REFUSED)) return false;
  const at = Date.parse(lastError.slice(HAGERTY_REFUSED.length).split(" ")[0]);
  return !Number.isFinite(at) || now - at < HAGERTY_STOP_MS;
}

/** Lots whose bid, count or close differs from the last read; a lot not read before counts as changed. */
export function hagertyChanged(
  lots: HagertyLot[],
  last: { external_auction_id: string; current_bid_cents: number | null; bid_count: number | null; auction_end_time: string | null }[],
): HagertyLot[] {
  const was = new Map(last.map((r) => [r.external_auction_id, r]));
  return lots.filter((l) => {
    const r = was.get(l.id);
    return !r || (r.current_bid_cents === null ? null : Number(r.current_bid_cents)) !== (l.current_bid === null ? null : Math.round(l.current_bid * 100))
      || r.bid_count !== l.bid_count || Date.parse(r.auction_end_time ?? "") !== Date.parse(l.ends);
  });
}

/** The board lot sync-live-auctions stores (its LiveAuction). */
export interface HagertyAuction {
  url: string; title: string; platform: string; auction_end_date: string; current_bid: number | null; bid_count: number | null;
  currency: null; no_reserve: boolean; reserve_met: null; year: number | null; make: string | null; model: string | null;
  thumbnail_url: string | null; external_id: string; schedule_only: boolean; raw_data: Record<string, unknown>;
}

export const HAGERTY = "hagerty-marketplace"; // live_auction_sources.slug, live_board_houses.house and vehicles.platform_source
const HAGERTY_SEARCH = "https://www.hagerty.com/marketplace/search";
const HAGERTY_PAGES = 2;

/**
 * Hagerty's open auctions. One request a page under our own name, with no retry, proxy or paid route; after one refusal
 * nothing is asked for 24 hours, and the source row carries the refusal (sync-live-hagerty-check raises on it).
 */
export async function syncHagerty(
  supabase: any, // deno-lint-ignore-line no-explicit-any
  link: boolean,
  get: typeof fetchPage = fetchPage,
  keep: typeof retainFetchedCapture = retainFetchedCapture,
): Promise<{ auctions: HagertyAuction[]; error: string | null; write_errors?: string[]; truncated?: boolean }> {
  try {
    const src = await supabase.from("live_auction_sources").select("id, last_sync_error").eq("slug", HAGERTY).single();
    if (src.error) throw new Error(`source row: ${src.error.message}`); // the stop is unknown, so nothing is asked
    if (hagertyStopped(src.data.last_sync_error, Date.now())) return { auctions: [], error: src.data.last_sync_error };

    const lots = new Map<string, HagertyLot>();
    let full = true, unread = 0, pageError: string | null = null;
    for (let page = 1; full && page <= HAGERTY_PAGES; page++) {
      const got = await get(page === 1 ? HAGERTY_SEARCH : `${HAGERTY_SEARCH}?page=${page}`, { publicOnly: true });
      const refusal = hagertyRefusal(got, Date.now());
      if (refusal) return { auctions: [], error: refusal };
      const board = got.html ? parseHagertyBoard(got.html, Date.now()) : null;
      if (!board) {
        pageError = `Hagerty search page ${page}: ${got.error ?? "not in the shape read here"}`;
        if (page === 1) return { auctions: [], error: pageError };
        break; // page 1 stands; the board is incomplete, so it ends nothing
      }
      for (const lot of board.lots) lots.set(lot.id, lot);
      full = board.full;
      unread += board.unread;
    }
    const readAt = new Date().toISOString();
    const open = [...lots.values()];
    const writeErrors: string[] = pageError ? [pageError] : [];

    // The vehicles already holding these lots, by listing key and by URL. About half carry no listing_url (2026-12-31).
    const held = new Map<string, { id: string; listing_url: string | null; platform_source: string | null }>();
    for (const [column, valueOf] of [["listing_url", (l: HagertyLot) => l.url], ["source_listing_key", (l: HagertyLot) => `hagerty:${l.id}`]] as const) {
      for (let i = 0; i < open.length; i += 40) { // long URLs: a longer list overflows the request line
        const some = open.slice(i, i + 40);
        const { data, error } = await supabase.from("vehicles").select("id, listing_url, platform_source, source_listing_key")
          .in(column, some.map(valueOf)).is("deleted_at", null);
        if (error) throw new Error(`vehicle lookup: ${error.message}`);
        for (const l of some) {
          const v = data?.find((x: Record<string, unknown>) => x[column] === valueOf(l));
          if (v) held.set(l.id, v);
        }
      }
    }

    const auctions: HagertyAuction[] = [];
    for (const lot of open) {
      const v = held.get(lot.id);
      let known = !!v;
      if (v && link && (!v.listing_url || !v.platform_source)) {
        // fill only: the live upsert finds a car by listing_url, and a close is confirmed by platform_source
        const fill = { listing_url: v.listing_url ?? lot.url, platform_source: v.platform_source ?? HAGERTY };
        let q = supabase.from("vehicles").update(fill).eq("id", v.id);
        for (const c of ["listing_url", "platform_source"] as const) q = v[c] === null ? q.is(c, null) : q.eq(c, v[c]);
        const claimed = await q.select("id");
        // the upsert inserts a lot whose URL no car holds, so an unproven claim keeps the lot off it: never write a twin
        if (softWrite(`hagerty listing_url claim ${v.id}`, claimed, writeErrors) || claimed.data?.length !== 1) known = false;
      }
      auctions.push({
        url: v?.listing_url ?? lot.url, title: lot.title, platform: HAGERTY, auction_end_date: lot.ends,
        current_bid: lot.current_bid, bid_count: lot.bid_count, currency: null, // the page names no currency
        no_reserve: lot.has_reserve === false, reserve_met: null, year: lot.year, make: lot.make, model: lot.model,
        thumbnail_url: lot.image, external_id: lot.id, schedule_only: !known,
        raw_data: { source: "hagerty_search_page", synced_at: readAt },
      });
    }

    // Keep what changed since the last read, as the page's own documents: not the page.
    const last = await supabase.from("monitored_auctions").select("external_auction_id, current_bid_cents, bid_count, auction_end_time")
      .eq("source_id", src.data.id).in("external_auction_id", open.map((l) => l.id));
    if (last.error) writeErrors.push(`last read: ${last.error.message}`);
    const changed = last.error ? [] : hagertyChanged(open, last.data ?? []);
    if (changed.length) {
      const kept = await keep(supabase, {
        platform: HAGERTY, url: HAGERTY_SEARCH, httpStatus: 200, fetchedAt: readAt, html: JSON.stringify(changed.map((l) => l.node)),
        metadata: { producer: "sync-live-auctions", capture_kind: "changed_lot_documents", lots: changed.length, open_lots: open.length },
      });
      if ("reason" in kept) writeErrors.push(`changed lots not kept: ${kept.reason}`);
    }
    console.log(`[sync-live-auctions] Hagerty: ${open.length} open lots, ${held.size} on a vehicle, ${changed.length} changed`);
    return { auctions, error: null, write_errors: writeErrors, truncated: full || unread > 0 || pageError !== null };
  } catch (e: unknown) {
    return { auctions: [], error: `Hagerty sync failed: ${e instanceof Error ? e.message : String(e)}` };
  }
}
