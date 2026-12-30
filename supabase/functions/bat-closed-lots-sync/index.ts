/**
 * bat-closed-lots-sync — the daily pass for newly closed BaT lots, server-side.
 *
 * Reads BaT's own listings-filter feed (the same endpoint scripts/bat-keep-fresh.mjs pages on the
 * laptop), newest-first, and for every CLOSED lot it has not seen:
 *   1. upserts the catalog row into bat_listings (conflict key bat_listing_url; the trigger
 *      sync_bat_listing_to_vehicle gap-fills a matching vehicles row) — sold / date / final bid
 *      come from the feed. A different reported result needs the lot record;
 *   2. queues the lot URL in import_queue (unique listing_url) for bat-queue-worker →
 *      extract-bat-core v4, which writes the rows and links (price from the page's sale record,
 *      buyer only when sold, VIN check digit, images as CDN links, a fetch receipt — no HTML).
 *
 * Stops after `caught_up_pages` consecutive pages with nothing new, or `max_pages`, but never before the pages
 * reach lots closed 96 h ago. Idempotent: a re-run sees the same rows and queues nothing. No comment text, no page copies.
 * Sold after the close (1.5.0): a lot is read once, about 12 h after it closes, and BaT lets the seller and the high
 * bidder agree a price for 72 h. A lot in that window the catalog now reports sold, whose auction_events row still says
 * unsold, goes back in the queue through requeue_import_queue_item. Before this the second enqueue was dropped as a
 * duplicate and the lot stayed unsold: 35 of the 79 post-auction sales of 2026-11-20..12-26 (read 2026-12-30).
 *
 * POST { "max_pages": 6, "per_page": 50, "caught_up_pages": 2, "dry_run": false,
 *        "minimum_year": null, "maximum_year": null }
 * Census (1.3.0): an unfiltered, non-dry run also writes one source_census row (census_method api_count) from the
 * feed's own items_total, BaT's count of its completed auctions. It is the population the Sources board divides by
 * (record_market_source_day reads the latest row); before this the only row was a hand read of 2026-10-17.
 * Schedule (jobs-rebuild owns cron): once a day is enough — BaT closes ~150–250 lots/day and the
 * unfiltered feed pages the newest ~10,000. The worker that drains import_queue must run too.
 */

import { catalogTerms, closedInDealWindow, preserveCatalogRow, queuePrice, soldSinceRead } from "../_shared/batCatalogTerms.mjs";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const API = "https://bringatrailer.com/wp-json/bringatrailer/1.0/data/listings-filter";
const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
const SYNC_VERSION = "bat-closed-lots-sync:1.5.0";
const BAT_SOURCE_SLUG = "bat";
// import_queue.source_id for every row this sync queues: the scrape_sources row created by migration
// 20260927083100 (import_queue.source_id has an FK to scrape_sources — the first run without that row
// failed every enqueue with 23503). A drain scoped to this id (bat-settlement-drain, job 504) claims BaT
// rows alone, without waking the dormant extractors behind the 3,600+ failed non-BaT rows of 2026-03/04.
const BAT_SETTLEMENT_SOURCE_ID = "4d3f0c9e-7a6b-5b21-9c0d-2f5e8a1b6c37";

const MAX_PAGES = 40;
const UNSOLD = ["reserve_not_met", "bid_to", "no_sale"];

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

function decodeEntities(s: string): string {
  return (s || "")
    .replace(/&#8220;|&#8221;/g, '"').replace(/&#8216;|&#8217;/g, "'")
    .replace(/&#8211;/g, "–").replace(/&#8212;/g, "—")
    .replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"');
}

function canonicalLotUrl(raw: string): string | null {
  const m = String(raw || "").match(/bringatrailer\.com\/listing\/([^/?#]+)/i);
  return m ? `https://bringatrailer.com/listing/${m[1].toLowerCase()}/` : null;
}

/** Same row shape as scripts/bat-keep-fresh.mjs toRow(): BaT's catalog is the sold/date authority. */
export { BAT_SETTLEMENT_SOURCE_ID };
export function catalogRow(item: any) {
  const { evidence, ...terms } = catalogTerms(item);
  const { country_flag: _flag, ...raw } = item;
  return {
    bat_listing_url: canonicalLotUrl(item.url) ?? item.url,
    bat_listing_title: decodeEntities(item.title),
    ...terms,
    scraped_at: new Date().toISOString(),
    raw_data: { ...raw, sync: SYNC_VERSION, catalog_result: evidence },
  };
}

async function fetchFeedPage(page: number, perPage: number, filter: Record<string, unknown>) {
  const waits = [5000, 20000];
  for (let attempt = 0; ; attempt++) {
    try {
      const resp = await fetch(API, {
        method: "POST",
        headers: { "Content-Type": "application/json", "User-Agent": UA },
        body: JSON.stringify({ page, per_page: perPage, get_items: 1, get_stats: 0, include_s: "", sort: "td", ...filter }),
        signal: AbortSignal.timeout(30000),
      });
      if (resp.status === 429 || resp.status >= 500) throw new Error(`HTTP ${resp.status}`);
      if (!resp.ok) throw Object.assign(new Error(`HTTP ${resp.status}`), { fatal: true });
      return await resp.json();
    } catch (e: any) {
      if (e?.fatal || attempt >= waits.length) throw e;
      await sleep(waits[attempt]);
    }
  }
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const startedAt = Date.now();
  try {
    const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
    const serviceRoleKey = (projectSecretKey() ?? "").trim();
    if (!supabaseUrl || !serviceRoleKey) throw new Error("Missing SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY");
    const supabase = createClient(supabaseUrl, serviceRoleKey);

    const body = await req.json().catch(() => ({}));
    const maxPages = Math.max(1, Math.min(Number(body?.max_pages) || 6, MAX_PAGES));
    const perPage = Math.max(10, Math.min(Number(body?.per_page) || 50, 50));
    const caughtUpPages = Math.max(1, Math.min(Number(body?.caught_up_pages) || 2, 10));
    const dryRun = body?.dry_run === true;
    const filter: Record<string, unknown> = {};
    if (body?.minimum_year) filter.minimum_year = Number(body.minimum_year);
    if (body?.maximum_year) filter.maximum_year = Number(body.maximum_year);

    const stats = { pages: 0, items: 0, closed: 0, already_known: 0, listings_upserted: 0, queued: 0, queue_dupes: 0, requeued_known: 0, sold_after_read: 0, reread: 0, reread_held: 0, held_sale_terms: 0, preserved: 0, errors: [] as string[] };
    let cleanPages = 0;
    let itemsTotal: number | null = null;

    let inWindow = true;
    for (let page = 1; page <= (inWindow ? MAX_PAGES : maxPages); page++) {
      const data = await fetchFeedPage(page, perPage, filter);
      const items: any[] = Array.isArray(data?.items) ? data.items : [];
      if (page === 1 && Number.isInteger(data?.items_total)) itemsTotal = data.items_total;
      stats.pages++;
      stats.items += items.length;
      if (items.length === 0) break;

      const closed = items.filter((it) => it?.active === false && canonicalLotUrl(it?.url));
      stats.closed += closed.length;
      if (closed.length === 0) { cleanPages++; if (cleanPages >= caughtUpPages) break; await sleep(750); continue; }
      inWindow = closed.some((it) => closedInDealWindow(it, startedAt));

      const urls = closed.map((it) => canonicalLotUrl(it.url)!);
      const { data: known, error: knownErr } = await supabase
        .from("bat_listings")
        .select("bat_listing_url, listing_status, sale_price, final_bid")
        .in("bat_listing_url", urls);
      if (knownErr) throw new Error(`bat_listings read failed: ${knownErr.message}`);
      const knownByUrl = new Map<string, any>((known || []).map((r: any) => [r.bat_listing_url, r]));

      const rows = closed.map(catalogRow);
      stats.held_sale_terms += rows.filter((r) => r.listing_status === "sold" && r.sale_price == null).length;
      const fresh = rows.filter((r) => {
        const k = knownByUrl.get(r.bat_listing_url);
        if (!k) return true;
        if (preserveCatalogRow(k, r)) { stats.preserved++; return false; }
        return k.listing_status !== r.listing_status || Number(k.sale_price ?? 0) !== Number(r.sale_price ?? 0) || Number(k.final_bid ?? 0) !== Number(r.final_bid ?? 0);
      });
      stats.already_known += rows.length - fresh.length;

      // self-heal (1.2.0): a lot the catalog already knows but the queue never got (a failed enqueue, a
      // run that died between the two writes) is queued now — the queue, not bat_listings, decides.
      const { data: queuedAlready, error: qReadErr } = await supabase
        .from("import_queue")
        .select("id, listing_url, status")
        .in("listing_url", urls);
      if (qReadErr) stats.errors.push(`import_queue read p${page}: ${qReadErr.message}`);
      const queuedSet = new Set<string>((queuedAlready || []).map((r: any) => String(r.listing_url)));
      // sold since the one read: the lot row still says unsold, the catalog says sold
      const { data: lotRows, error: lotErr } = await supabase
        .from("auction_events")
        .select("source_url, outcome")
        .eq("source", "bat")
        .in("source_url", urls.flatMap((u) => [u, u.slice(0, -1)]))
        .in("outcome", [...UNSOLD, "sold"]);
      if (lotErr) stats.errors.push(`auction_events read p${page}: ${lotErr.message}`);
      for (const r of soldSinceRead(rows, lotRows || [])) {
        stats.sold_after_read++;
        const item = (queuedAlready || []).find((q: any) => String(q.listing_url) === r.bat_listing_url);
        if (!item || dryRun) continue; // no queue row: the enqueue below adds it
        const { data: requeued, error: reErr } = await supabase.rpc("requeue_import_queue_item", {
          p_id: item.id, p_reason: `${SYNC_VERSION}: catalog reports a sale, the lot row says unsold` });
        if (reErr) stats.errors.push(`requeue ${r.bat_listing_url}: ${reErr.message}`);
        else if (requeued) stats.reread++;
        else if (item.status === "revision") {
          // a thin-landing item never leaves revision through the queue; the reader is called for this lot, as the queue would
          const res = await fetch(`${supabaseUrl}/functions/v1/extract-bat-core`, {
            method: "POST",
            headers: { Authorization: `Bearer ${serviceRoleKey}`, "Content-Type": "application/json" },
            body: JSON.stringify({ url: r.bat_listing_url, save_to_db: true }),
            signal: AbortSignal.timeout(60000),
          }).catch((e: any) => e);
          if (res instanceof Response && res.ok) stats.reread++;
          else stats.errors.push(`re-read ${r.bat_listing_url}: ${res instanceof Response ? `HTTP ${res.status}` : res?.message}`);
        } else stats.reread_held++; // pending or processing: already on its way; skipped: not a vehicle
      }

      const freshUrls = new Set(fresh.map((r) => r.bat_listing_url));
      const unqueuedKnown = rows.filter((r) => !freshUrls.has(r.bat_listing_url) && !queuedSet.has(r.bat_listing_url));
      const toQueue = [...fresh, ...unqueuedKnown];
      stats.requeued_known += unqueuedKnown.length;

      if (toQueue.length === 0) {
        cleanPages++;
        if (cleanPages >= caughtUpPages && !inWindow) break;
        await sleep(750);
        continue;
      }
      cleanPages = 0;

      if (!dryRun) {
        if (fresh.length > 0) {
          const { error: upErr } = await supabase.from("bat_listings").upsert(fresh, { onConflict: "bat_listing_url" });
          if (upErr) { stats.errors.push(`bat_listings upsert p${page}: ${upErr.message}`); }
          else stats.listings_upserted += fresh.length;
        }

        // queue the lot pages for the reader; import_queue.listing_url is unique → duplicates are no-ops
        const queueRows = toQueue.map((r) => ({
          listing_url: r.bat_listing_url,
          source_id: BAT_SETTLEMENT_SOURCE_ID,
          listing_title: r.bat_listing_title,
          listing_price: preserveCatalogRow(knownByUrl.get(r.bat_listing_url), r) ? null : queuePrice(r),
          status: "pending",
          priority: 10,
          raw_data: { source: SYNC_VERSION, listing_status: r.listing_status, auction_end_date: r.auction_end_date, catalog_result: r.raw_data.catalog_result },
        }));
        const { data: queued, error: qErr } = await supabase
          .from("import_queue")
          .upsert(queueRows, { onConflict: "listing_url", ignoreDuplicates: true })
          .select("id");
        if (qErr) stats.errors.push(`import_queue p${page}: ${qErr.message}`);
        else {
          stats.queued += (queued || []).length;
          stats.queue_dupes += queueRows.length - (queued || []).length;
        }
      } else {
        stats.listings_upserted += fresh.length;
        stats.queued += toQueue.length;
      }

      await sleep(750);
    }

    // BaT's own count of completed auctions, once per unfiltered run. A year filter or a dry run counts a slice or
    // nothing, so neither writes. Live auctions are not in this feed's total and are not added.
    let census: string | null = null;
    if (!dryRun && !filter.minimum_year && !filter.maximum_year && itemsTotal != null && itemsTotal > 0) {
      const { data: src } = await supabase.from("observation_sources").select("id").eq("slug", BAT_SOURCE_SLUG).maybeSingle();
      if (!src?.id) stats.errors.push("census: observation_sources.bat missing");
      else {
        const { error: cenErr } = await supabase.from("source_census").insert({
          source_id: src.id, universe_total: itemsTotal, universe_historical: itemsTotal, universe_active: null,
          census_method: "api_count", census_confidence: 0.95, census_at: new Date().toISOString(), census_url: API,
          census_notes: "items_total of BaT's listings-filter feed (unfiltered, sort td): completed auctions. Live auctions are not in this total.",
          raw_response: { items_total: itemsTotal, writer: SYNC_VERSION },
        });
        if (cenErr) stats.errors.push(`census: ${cenErr.message}`);
        else census = "written";
      }
    }

    // one log line per run, errors included — a silent failure is how 400 lots went unqueued on 2026-09-27
    console.log(`bat-closed-lots-sync ${SYNC_VERSION} dry_run=${dryRun} ${JSON.stringify({ ms: Date.now() - startedAt, ...stats })}`);
    return new Response(JSON.stringify({ success: true, dry_run: dryRun, version: SYNC_VERSION, ms: Date.now() - startedAt, items_total: itemsTotal, census, ...stats }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (e: any) {
    const msg = e?.message ? String(e.message) : String(e);
    console.error(`bat-closed-lots-sync ${SYNC_VERSION} error: ${msg}`);
    return new Response(JSON.stringify({ success: false, error: msg, ms: Date.now() - startedAt }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
