import "jsr:@supabase/functions-js/edge-runtime.d.ts";
/**
 * Collecting Cars results: settles sold lots from the house's own sold index.
 *
 * Why (2026-12-09): no Collecting Cars sale had landed since 2026-02-20. sync-live-auctions ends lots that leave the
 * live list ("ended", no price) and its sold-index step was deferred on every run ("results deferred: reserved live
 * capture time": the five-house run spends its 25 s before the step starts), and that step only posts sale_result
 * observations, which nothing projects onto vehicles for this house. The history lane (poll-listing-feeds,
 * collecting_cars_history) walks auction ids upward from 0 through Firecrawl, years away from current results.
 *
 * This reads the public, search-only Typesense index the site itself uses (the same key and collection as
 * sync-live-auctions and collecting-cars-discovery; no Firecrawl, no credits), and for each sold car lot that has no
 * sold event yet:
 *   1. a lot Nuke never saw live gets its vehicles row through upsert_live_auction_vehicles (the live board's writer),
 *   2. a sold vehicle_events row is written by key through writeVehicleEventByKey (fill-only clocks, merged metadata).
 *      A shown price is marked verified against the house index, so trg_sync_vehicle_sale_price_from_verified_event
 *      carries sale_price / sale_status / sale_date / currency (with fx) to the vehicle through
 *      correct_vehicle_sale_provenance_batch, the audited correction path.
 * Idempotent: a lot whose listing key already has a sold event is skipped.
 *
 * POST {"mode": "recent", "days": 3, "limit": 60}            - lots that ended in the last N days (cron)
 * POST {"mode": "backfill", "since": 1769904000, "limit": 40} - oldest unsettled lots since a unix time (cron, throttled)
 * POST {"mode": "unsold", "settle_hours": 12, "limit": 100}  - closed lots Nuke followed that the index does not list: not sold
 * POST {..., "dry_run": true}                                - read and report only
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { writeVehicleEventByKey } from "../_shared/vehicleEventWrite.ts";
import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";
import { type CcClosedEvent, type CcSoldDocument, lotUrl, PLATFORM, slugOfLot, soldEventRow, unsoldEventRow, validDoc, vehicleRow, WRITER } from "./results.ts";

const TYPESENSE_API_KEY = "0I2WvLvRUeeHNaDV74u0KRlkLnhhgH9S"; // the site's public search-only client key
const TYPESENSE_COLLECTION = "production_listings";
const TYPESENSE_ENDPOINT = "https://dora.production.collecting.com/multi_search";
const PAGE_SIZE = 250;
const FIELDS = "auctionId,slug,title,makeName,modelName,productYear,mainImageUrl,priceSold,currentBid,noBids,isSoldPriceHidden," +
  "currencyCode,dtAuctionEndedUTC,dtSoldUTC,priceNormalisedUSD,reserveMet,noReserve,lotType";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body, null, 2), { status, headers: { "Content-Type": "application/json" } });
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function soldPage(since: number, page: number): Promise<{ docs: CcSoldDocument[]; found: number }> {
  const res = await fetch(`${TYPESENSE_ENDPOINT}?x-typesense-api-key=${TYPESENSE_API_KEY}`, { // guardrail-allow: raw-fetch (house JSON API)
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ searches: [{ collection: TYPESENSE_COLLECTION, q: "*", query_by: "title", per_page: PAGE_SIZE, page,
      filter_by: `stage:=sold && lotType:=car && tsAuctionEndedUTC:>=${since}`, sort_by: "tsAuctionEndedUTC:asc",
      include_fields: FIELDS }] }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) throw Error(`sold index HTTP ${res.status}`);
  const body = await res.json();
  const r = body?.results?.[0];
  if (!r || r.error || !Array.isArray(r.hits)) throw Error(`sold index malformed: ${String(r?.error ?? "no hits").slice(0, 120)}`);
  return { docs: r.hits.map((h: { document: CcSoldDocument }) => h.document), found: Number(r.found) || 0 };
}

Deno.serve(async (req) => {
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });

  const started = Date.now();
  const deadline = started + 110_000;
  const db = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
  const body = await req.json().catch(() => ({}));
  const mode = body.mode === "backfill" ? "backfill" : body.mode === "unsold" ? "unsold" : "recent";
  const limit = Math.min(100, Math.max(1, Number(body.limit) || (mode === "recent" ? 60 : 40)));
  const dryRun = body.dry_run === true;
  const createMissing = body.create_missing !== false;
  const since = mode === "recent"
    ? Math.floor(Date.now() / 1000) - Math.min(30, Math.max(1, Number(body.days) || 3)) * 86_400
    : Math.max(0, Math.floor(Number(body.since) || 0));
  const maxPages = Math.min(40, Math.max(1, Number(body.max_pages) || (mode === "recent" ? 4 : 20)));
  const readAt = new Date().toISOString();
  const runId = `${WRITER}:${readAt.slice(0, 10)}:${crypto.randomUUID()}`;

  const out = { mode, since, limit, dry_run: dryRun, run_id: runId, found: 0, pages: 0, seen: 0, already_settled: 0,
    candidates: 0, vehicles_created: 0, inserted: 0, updated: 0, skipped: 0, errors: [] as string[],
    priced: 0, price_hidden: 0, oldest_candidate_end: null as string | null, newest_candidate_end: null as string | null,
    exhausted: false, duration_ms: 0 };

  try {
    if (mode === "unsold") {
      // Closed lots Nuke followed (active or ended, no result) that the house index no longer lists as live or sold.
      const settleMs = Math.min(96, Math.max(6, Number(body.settle_hours) || 12)) * 3_600_000;
      const cutoff = new Date(Date.now() - settleMs).toISOString();
      const floor = new Date(Date.now() - 60 * 86_400_000).toISOString();
      const { data, error } = await db.from("vehicle_events")
        .select("vehicle_id, source_listing_id, source_url, ended_at, current_price, high_bid, bid_count, currency_code")
        .eq("source_platform", PLATFORM).in("event_status", ["active", "ended"]).lt("ended_at", cutoff).gt("ended_at", floor)
        .order("ended_at", { ascending: true }).limit(limit);
      if (error) throw Error(`closed events: ${error.message}`);
      const closed = ((data ?? []) as CcClosedEvent[]).filter((e) => slugOfLot(e.source_url));
      out.seen = closed.length; out.candidates = closed.length;
      out.oldest_candidate_end = closed[0]?.ended_at ?? null;
      const listed = new Map<string, string>(); // slug -> stage in the house index
      for (let i = 0; i < closed.length; i += 40) {
        const slugs = closed.slice(i, i + 40).map((e) => "`" + slugOfLot(e.source_url) + "`").join(",");
        const res = await fetch(`${TYPESENSE_ENDPOINT}?x-typesense-api-key=${TYPESENSE_API_KEY}`, { // guardrail-allow: raw-fetch (house JSON API)
          method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ searches: [{ collection: TYPESENSE_COLLECTION, q: "*", query_by: "title", per_page: 100,
            filter_by: `slug:=[${slugs}]`, include_fields: "slug,stage" }] }),
          signal: AbortSignal.timeout(15_000),
        });
        const b = await res.json().catch(() => null);
        const r = b?.results?.[0];
        if (!res.ok || !r || r.error || !Array.isArray(r.hits)) throw Error(`index lookup failed: ${String(r?.error ?? res.status).slice(0, 120)}`);
        for (const h of r.hits) listed.set(String(h.document.slug).toLowerCase(), String(h.document.stage));
        await sleep(300);
      }
      // a lot the index lists (sold: the sold path settles it; live or coming soon: not closed after all) is left alone
      const unsold = closed.filter((e) => !listed.has(slugOfLot(e.source_url)!));
      out.already_settled = closed.length - unsold.length;
      if (dryRun) { out.found = unsold.length; out.duration_ms = Date.now() - started; return json(out); }
      for (let i = 0; i < unsold.length && Date.now() < deadline - 5_000; i += 4) {
        await Promise.all(unsold.slice(i, i + 4).map(async (e) => {
          const row = unsoldEventRow(e, readAt, runId);
          const r = await writeVehicleEventByKey(db, row, { writer: WRITER, runId });
          if (r.action === "inserted") out.inserted++;
          else if (r.action === "updated" || r.action === "updated_clock_locked") out.updated++;
          else { out.skipped++; out.errors.push(`${e.source_url}: ${r.action === "skipped" ? r.reason : r.error}`.slice(0, 200)); }
        }));
      }
      out.found = unsold.length; out.exhausted = closed.length < limit;
      out.duration_ms = Date.now() - started;
      console.log(`[${WRITER}] unsold ${JSON.stringify({ ...out, errors: out.errors.length })}`);
      return json(out, out.errors.length && !out.inserted && !out.updated ? 500 : 200);
    }
    // 1. collect the oldest unsettled sold lots, page by page
    const todo: CcSoldDocument[] = [];
    for (let page = 1; page <= maxPages && todo.length < limit && Date.now() < deadline - 60_000; page++) {
      const { docs, found } = await soldPage(since, page);
      out.pages = page; out.found = found;
      const valid = docs.filter(validDoc);
      out.seen += valid.length;
      const keys = valid.map((d) => normalizeListingUrlKey(lotUrl(d))!);
      const settled = new Set<string>();
      for (let i = 0; i < keys.length; i += 100) {
        const { data, error } = await db.from("vehicle_events").select("source_listing_id")
          .eq("source_platform", PLATFORM).eq("event_status", "sold").in("source_listing_id", keys.slice(i, i + 100));
        if (error) throw Error(`settled check: ${error.message}`);
        for (const r of (data ?? []) as { source_listing_id: string }[]) settled.add(r.source_listing_id);
        // older sold rows (orphan-backfill-v1) carry no listing key, only the lot URL: a lot sold on record by URL is settled
        const urls = valid.slice(i, i + 100).map(lotUrl);
        const byUrl = await db.from("vehicle_events").select("source_url")
          .eq("source_platform", PLATFORM).eq("event_status", "sold").in("source_url", urls);
        if (byUrl.error) throw Error(`settled check by url: ${byUrl.error.message}`);
        for (const r of (byUrl.data ?? []) as { source_url: string }[]) settled.add(normalizeListingUrlKey(r.source_url)!);
      }
      for (const d of valid) {
        if (settled.has(normalizeListingUrlKey(lotUrl(d))!)) { out.already_settled++; continue; }
        if (todo.length < limit) todo.push(d);
      }
      if (docs.length < PAGE_SIZE) { out.exhausted = todo.length < limit; break; }
      await sleep(400); // a gentle pace on the house's search API
    }
    out.candidates = todo.length;
    out.oldest_candidate_end = todo[0]?.dtAuctionEndedUTC ?? null;
    out.newest_candidate_end = todo[todo.length - 1]?.dtAuctionEndedUTC ?? null;
    if (dryRun || todo.length === 0) { out.duration_ms = Date.now() - started; return json(out); }

    // 2. owners: the lot's vehicles row by listing_url; a lot Nuke never saw live gets one through the live writer
    const vehicleOf = new Map<string, string>();
    const lookup = async (urls: string[]) => {
      for (let i = 0; i < urls.length; i += 100) {
        const { data, error } = await db.from("vehicles").select("id, listing_url")
          .in("listing_url", urls.slice(i, i + 100)).is("deleted_at", null);
        if (error) throw Error(`owner lookup: ${error.message}`);
        for (const v of (data ?? []) as { id: string; listing_url: string }[]) vehicleOf.set(v.listing_url, v.id);
      }
    };
    await lookup(todo.map(lotUrl));
    const missing = todo.filter((d) => !vehicleOf.has(lotUrl(d)));
    if (missing.length && createMissing) {
      for (let i = 0; i < missing.length; i += 20) {
        const { data, error } = await db.rpc("upsert_live_auction_vehicles", { p_rows: missing.slice(i, i + 20).map((d) => vehicleRow(d, readAt)) });
        if (error) out.errors.push(`upsert_live_auction_vehicles: ${error.message}`.slice(0, 200));
        else out.vehicles_created += typeof data === "number" ? data : 0;
      }
      await lookup(missing.map(lotUrl));
    }

    // 3. the sold event, by key, a few at a time
    const ready = todo.filter((d) => vehicleOf.has(lotUrl(d)));
    out.skipped += todo.length - ready.length;
    for (let i = 0; i < ready.length && Date.now() < deadline - 5_000; i += 4) {
      await Promise.all(ready.slice(i, i + 4).map(async (d) => {
        const row = soldEventRow(d, vehicleOf.get(lotUrl(d))!, readAt, runId);
        const r = await writeVehicleEventByKey(db, row, { writer: WRITER, runId });
        if (r.action === "inserted") out.inserted++;
        else if (r.action === "updated" || r.action === "updated_clock_locked") out.updated++;
        else if (r.action === "skipped") { out.skipped++; out.errors.push(`${d.slug}: skipped ${r.reason}`.slice(0, 200)); }
        else { out.skipped++; out.errors.push(`${d.slug}: ${r.error}`.slice(0, 200)); }
        if (r.action !== "error" && r.action !== "skipped") { if (row.final_price != null) out.priced++; else out.price_hidden++; }
      }));
    }
  } catch (e) {
    out.errors.push((e instanceof Error ? e.message : String(e)).slice(0, 300));
  }
  out.errors = out.errors.slice(0, 20);
  out.duration_ms = Date.now() - started;
  console.log(`[${WRITER}] ${JSON.stringify({ ...out, errors: out.errors.length })}`);
  return json(out, out.errors.length && !out.inserted && !out.updated ? 500 : 200);
});
