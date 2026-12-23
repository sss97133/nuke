/**
 * EXTRACT SBX (WAYBACK) — SBX Cars listings and results from the Internet Archive.
 *
 * sbxcars.com stopped running auctions in spring 2026: from 2026-05-01 every page, listings included, serves the
 * "SBX Cars Private Sales" enquiry form. Nuke's last SBX vehicle was created 2026-03-21. The Wayback Machine kept
 * the live listing pages (each carries its listing and auction result in the Next.js payload; sbxListing.ts).
 *
 * Actions (service key or admin only):
 *   {"action":"discover","from":"20260101","to":"20260430"}  CDX query → sbx_wayback_targets (one row per listing id,
 *        its captures newest first, only captures up to `to`, the last day the site still ran auctions).
 *   {"action":"batch","limit":6}  the oldest pending targets: read the newest capture that carries the listing
 *        (archiveFetch, so each capture is retained as a listing_page_snapshots row), write vehicle + episode.
 *
 * Writes: vehicles fill-only on an existing vehicle (a value already present is never replaced; the two future-dated
 * SBX records named in PR #4629 are untouched), a new vehicle otherwise; vehicle_events by key (source_platform 'sbx',
 * source_listing_id 'sbxcars.com/listing/<id>/<slug>', as the earlier SBX scraper wrote). No result dated after
 * tomorrow is written (sbxListing.ts refuses it). Archive requests are spaced 2.5 s apart.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { mustWrite } from "../_shared/writeResult.ts";
import { archiveFetch } from "../_shared/archiveFetch.ts";
import { writeVehicleEventByKey } from "../_shared/vehicleEventWrite.ts";
import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";
import { deletedVinHolder, liveTarget, reportDeletedTarget, reportHeldVin } from "../_shared/vinHolder.ts";
import { parseSbxListing, type SbxListing } from "./sbxListing.ts";

const VERSION = "sbx-wayback:1";
const UA = "NukeListingCollector/1.0 (+https://nuke.ag; archive backfill)";
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const json = (d: unknown, status = 200) => new Response(JSON.stringify(d, null, 2), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

// deno-lint-ignore no-explicit-any
type Db = any; // untyped client, as elsewhere in these functions

async function cdx(from: string, to: string): Promise<string[][]> {
  const u = `https://web.archive.org/cdx/search/cdx?url=sbxcars.com/listing/*&from=${from}&to=${to}&fl=timestamp,original,statuscode&filter=statuscode:200&limit=20000`;
  for (let attempt = 0; attempt < 4; attempt++) {
    const r = await fetch(u, { headers: { "User-Agent": UA }, signal: AbortSignal.timeout(90_000) }); // guardrail-allow: raw-fetch (archive CDX index)
    if (r.ok) return (await r.text()).split("\n").filter(Boolean).map((l) => l.split(" "));
    await r.body?.cancel();
    await sleep(8000 * (attempt + 1));
  }
  throw new Error("CDX unavailable after 4 attempts");
}

const spellings = (u: string) => {
  const rest = u.replace(/^https?:\/\/(www\.)?/, "").replace(/\/+$/, "");
  return [`https://${rest}`, `https://www.${rest}`, `http://${rest}`, `http://www.${rest}`, `https://${rest}/`, `https://www.${rest}/`];
};

async function foundByListing(db: Db, l: SbxListing): Promise<string | null> {
  const key = normalizeListingUrlKey(l.url);
  // 1. The episode the earlier scraper wrote for this listing id (any slug spelling).
  const { data: ev } = await db.from("vehicle_events").select("vehicle_id, source_listing_id")
    .in("source_platform", ["sbx", "sbx-cars"]).like("source_url", `https://sbxcars.com/listing/${l.listingId}/%`).limit(1).maybeSingle();
  if ((ev as { vehicle_id?: string } | null)?.vehicle_id) return (ev as { vehicle_id: string }).vehicle_id;
  if (key) {
    const { data: ev2 } = await db.from("vehicle_events").select("vehicle_id").in("source_platform", ["sbx", "sbx-cars"]).eq("source_listing_id", key).limit(1).maybeSingle();
    if ((ev2 as { vehicle_id?: string } | null)?.vehicle_id) return (ev2 as { vehicle_id: string }).vehicle_id;
  }
  // 2. A vehicle discovered at this URL.
  const { data: byUrl } = await db.from("vehicles").select("id").in("discovery_url", spellings(l.url)).order("created_at").limit(1).maybeSingle();
  if ((byUrl as { id?: string } | null)?.id) return (byUrl as { id: string }).id;
  const { data: byListing } = await db.from("vehicles").select("id").in("listing_url", spellings(l.url)).order("created_at").limit(1).maybeSingle();
  if ((byListing as { id?: string } | null)?.id) return (byListing as { id: string }).id;
  return null;
}

/** The live vehicle the listing was found on, else (3.) the live holder of its VIN. A deleted row is never written to. */
export async function resolveVehicle(db: Db, l: SbxListing): Promise<string | null> {
  const target = await liveTarget(db, await foundByListing(db, l), l.vin?.length === 17 ? l.vin : null);
  if (target.deleted) {
    await reportDeletedTarget(db, { url: l.url, raised_by: "extract-sbx-wayback", vehicle_id: target.deleted });
    throw new Error(`identity refused: vehicle ${target.deleted} is deleted`);
  }
  return target.id;
}

async function saveListing(db: Db, l: SbxListing, captureUrl: string): Promise<{ vehicleId: string; created: boolean; event: string }> {
  const usd = (l.currency ?? "USD").toUpperCase() === "USD";
  const endDay = l.endedAt ? l.endedAt.slice(0, 10) : null;
  const fields: Record<string, unknown> = {
    year: l.year, make: l.make, model: l.model, vin: l.vin, mileage: l.mileageMiles, listing_title: l.title,
    description: l.description, listing_url: l.url, primary_image_url: l.images[0] ?? null,
    sale_status: l.status === "sold" ? "sold" : l.status === "unsold" ? "not_sold" : null,
    sale_price: l.status === "sold" && usd ? l.salePrice : null,
    sale_price_currency: l.status === "sold" && l.salePrice ? l.currency : null,
    sale_date: l.status === "sold" ? endDay : null,
    auction_end_date: l.status === "sold" || l.status === "unsold" ? endDay : null,
    high_bid: usd ? l.highBid : null, bid_count: l.bidCount,
  };
  let vehicleId = await resolveVehicle(db, l);
  let created = false;
  let heldBy: string | null = null;
  if (vehicleId) {
    // Fill-only: only columns the vehicle does not have yet.
    const cols = Object.keys(fields).join(",");
    const { data: cur, error } = await db.from("vehicles").select(cols).eq("id", vehicleId).maybeSingle();
    if (error) throw new Error(`vehicle read: ${error.message}`);
    const patch: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(fields)) if (v != null && (cur as Record<string, unknown> | null)?.[k] == null) patch[k] = v;
    if (Object.keys(patch).length) {
      const { error: uErr } = await db.from("vehicles").update(patch).eq("id", vehicleId);
      if (uErr?.code === "23505" && patch.vin) { heldBy = await deletedVinHolder(db, uErr, l.vin); delete patch.vin; mustWrite("vehicles fill (no vin)", await db.from("vehicles").update(patch).eq("id", vehicleId)); }
      else if (uErr) throw new Error(`vehicle fill: ${uErr.message}`);
    }
  } else {
    const row: Record<string, unknown> = { ...Object.fromEntries(Object.entries(fields).filter(([, v]) => v != null)),
      discovery_url: l.url, discovery_source: "sbxcars", platform_source: "sbx-cars", auction_source: "sbx-cars", source: "sbx-cars",
      profile_origin: "url_scraper", status: "active", origin_metadata: { extractor: VERSION, wayback_capture: captureUrl } };
    let ins = await db.from("vehicles").insert(row).select("id").maybeSingle();
    if (ins.error?.code === "23505" && row.vin) { heldBy = await deletedVinHolder(db, ins.error, l.vin); delete row.vin; ins = await db.from("vehicles").insert(row).select("id").maybeSingle(); }
    if (ins.error || !ins.data) throw new Error(`vehicle insert: ${ins.error?.message ?? "no row"}`);
    vehicleId = (ins.data as { id: string }).id;
    created = true;
  }
  if (heldBy && l.vin) await reportHeldVin(db, { url: l.url, raised_by: "extract-sbx-wayback", vin: l.vin, heldBy, vehicle_id: vehicleId });
  // Images (external, capped), only for a vehicle that has none from this source yet.
  if (l.images.length) {
    const { count } = await db.from("vehicle_images").select("id", { count: "exact", head: true }).eq("vehicle_id", vehicleId).like("image_url", "https://i.sbxcars.com/%");
    if (!count) {
      const rows = l.images.slice(0, 40).map((u, i) => ({ vehicle_id: vehicleId, image_url: u, source: "external_import", source_url: u, is_external: true, position: i }));
      const { error } = await db.from("vehicle_images").insert(rows);
      if (error) console.warn(`[sbx-wayback] images ${vehicleId}: ${error.message}`);
    }
  }
  const w = await writeVehicleEventByKey(db as never, {
    vehicle_id: vehicleId, source_platform: "sbx", event_type: "auction", source_url: l.url,
    source_listing_id: normalizeListingUrlKey(l.url),
    event_status: l.status === "sold" ? "sold" : l.status === "unsold" ? "unsold" : l.status === "live" ? "ended" : "ended",
    started_at: l.startedAt, ended_at: l.endedAt,
    sold_at: l.status === "sold" ? l.endedAt : null,
    final_price: l.status === "sold" ? l.salePrice : null,
    bid_count: l.bidCount,
    metadata: { extractor_version: VERSION, wayback_capture: captureUrl, currency: l.currency, reserve_status: l.reserveStatus,
      raw_status: l.rawStatus, high_bid: l.highBid, ...(l.refusedFutureEnd ? { refused_future_result_date: l.refusedFutureEnd } : {}) },
  } as never);
  return { vehicleId, created, event: (w as { action?: string }).action ?? "?" };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const denied = await requireWriteAuth(req); if (denied) return denied;
  const notAdmin = await requireAdminOrService(req); if (notAdmin) return notAdmin;
  const db: Db = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
  const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};
  try {
    if (body.action === "discover") {
      const from = /^\d{8}$/.test(body.from ?? "") ? body.from : "20260101";
      const to = /^\d{8}$/.test(body.to ?? "") ? body.to : "20260430";
      const rows = await cdx(from, to);
      const byId = new Map<number, { url: string; caps: string[] }>();
      for (const [ts, orig] of rows) {
        const m = orig?.match(/^https?:\/\/(?:www\.)?sbxcars\.com\/listing\/(\d{1,5})\/([^?#]+)/);
        if (!m || !/^\d{14}$/.test(ts)) continue;
        const id = Number(m[1]);
        const e = byId.get(id) ?? { url: `https://sbxcars.com/listing/${id}/${m[2].replace(/\/+$/, "")}`, caps: [] };
        e.caps.push(`${ts} ${orig}`);
        byId.set(id, e);
      }
      const upserts = [...byId.entries()].map(([id, e]) => ({ listing_id: id, listing_url: e.url,
        captures: [...new Set(e.caps)].sort().reverse().slice(0, 8), discovered_from: `${from}-${to}` }));
      for (let i = 0; i < upserts.length; i += 200)
        mustWrite("sbx_wayback_targets upsert", await db.from("sbx_wayback_targets").upsert(upserts.slice(i, i + 200), { onConflict: "listing_id", ignoreDuplicates: true }));
      return json({ success: true, captures: rows.length, listings: upserts.length });
    }

    if (body.action === "batch") {
      const limit = Math.min(Math.max(Number(body.limit) || 6, 1), 15);
      const { data: targets, error } = await db.from("sbx_wayback_targets").select("listing_id, listing_url, captures, attempts")
        .eq("status", "pending").order("listing_id", { ascending: false }).limit(limit);
      if (error) throw new Error(`targets read: ${error.message}`);
      const res = { picked: targets?.length ?? 0, done: 0, created: 0, updated: 0, sold: 0, unsold: 0, other: 0, no_listing: 0, failed: 0, errors: [] as string[] };
      for (const t of (targets ?? []) as { listing_id: number; listing_url: string; captures: string[]; attempts: number }[]) {
        let parsed: SbxListing | null = null, capUrl = "";
        let fetchErr: string | null = null;
        for (const cap of t.captures.slice(0, 3)) {
          const [ts, orig] = cap.split(" ");
          capUrl = `https://web.archive.org/web/${ts}id_/${orig}`;
          const r = await archiveFetch(capUrl, { platform: "sbx-cars", useFirecrawl: false, maxAgeSec: 30 * 86_400, callerName: "extract-sbx-wayback" });
          await sleep(2500);
          if (!r.html) { fetchErr = `HTTP ${r.statusCode ?? "?"} ${r.error ?? ""}`.trim(); continue; }
          parsed = parseSbxListing(r.html, orig);
          if (parsed) break;
        }
        try {
          if (!parsed) {
            const final = !fetchErr || t.attempts + 1 >= 3;
            mustWrite("target update", await db.from("sbx_wayback_targets").update({ status: final ? (fetchErr ? "failed" : "no_listing") : "pending",
              attempts: t.attempts + 1, result: { error: fetchErr }, updated_at: new Date().toISOString() }).eq("listing_id", t.listing_id));
            if (fetchErr) { res.failed++; if (res.errors.length < 5) res.errors.push(`${t.listing_id}: ${fetchErr}`); } else res.no_listing++;
            continue;
          }
          const out = await saveListing(db, parsed, capUrl);
          res.done++; if (out.created) res.created++; else res.updated++;
          if (parsed.status === "sold") res.sold++; else if (parsed.status === "unsold") res.unsold++; else res.other++;
          mustWrite("target update", await db.from("sbx_wayback_targets").update({ status: "done", attempts: t.attempts + 1, vehicle_id: out.vehicleId,
            result: { status: parsed.status, sale_price: parsed.salePrice, currency: parsed.currency, ended_at: parsed.endedAt, event: out.event, capture: capUrl },
            updated_at: new Date().toISOString() }).eq("listing_id", t.listing_id));
        } catch (e) {
          const msg = e instanceof Error ? e.message : String(e);
          res.failed++; if (res.errors.length < 5) res.errors.push(`${t.listing_id}: ${msg.slice(0, 160)}`);
          await db.from("sbx_wayback_targets").update({ status: t.attempts + 1 >= 3 ? "failed" : "pending", attempts: t.attempts + 1, result: { error: msg.slice(0, 300) }, updated_at: new Date().toISOString() }).eq("listing_id", t.listing_id);
        }
      }
      return json({ success: true, ...res });
    }
    return json({ error: "action must be discover or batch" }, 400);
  } catch (e) {
    return json({ success: false, error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
