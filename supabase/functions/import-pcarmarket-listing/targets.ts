// Landing the PCarMarket backlog and new auctions from source_targets, free and throttled.
//   discover_targets    reads PCarMarket's own sitemaps and adds auction slugs not yet in source_targets
//   batch_from_targets  walks source_targets in id order; each lot is fetched directly (identified UA, 2 s apart),
//                       archived to listing_page_snapshots, then handed to this function's single-lot path as {url, html}
// A target tried gets an import_queue row (extractor_version TARGETS_TAG, raw_data.target_id): that row is the cursor.
// Stops at the limit, at the time budget, after 3 failures in a row, and at once on a 403/429.

import { archiveFetch, readArchivedPage } from "../_shared/archiveFetch.ts";
import { parseLotResult, parseSsrPage } from "./ssrPage.ts";
import { closeEpisode, saysNotACar, SETTLE_WRITER } from "./closeEpisode.ts";
import { classifyFailure, recordRevision, reviseRetained } from "../_shared/revisionWorker.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { pcmLandingReceipt } from "./landingReceipt.ts";

export const TARGETS_TAG = "pcarmarket-targets:1";
const PCM_SOURCE_ID = "d338952e-e559-4a2b-aa84-1aadf6a5bb71"; // scrape_sources "PCARMARKET"; claim_revision_items matches on its name
const SITE = "https://www.pcarmarket.com";
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export const slugOf = (url: string) => url.replace(/^.*\/(?:auction|results)\//, "").replace(/[/?#].*$/, "");
// Old targets say /auction/marketplace-<slug>; the results sitemap drops the prefix.
const bareSlug = (s: string) => s.replace(/^marketplace-/, "");
/** The lot's /results/ page: it states the last bid and the close even after the lot is moved to /marketplace/ at a price. */
export async function readResultsPage(url: string): Promise<string | null> {
  const page = await archiveFetch(`${SITE}/results/${bareSlug(slugOf(url))}`, { platform: "pcarmarket", useFirecrawl: false, skipCache: true, callerName: "import-pcarmarket-listing", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
  return (page.statusCode ?? 0) < 400 ? page.html ?? null : null;
}
export const eventUrlFor = (targetUrl: string) => `https://pcarmarket.com/auction/${slugOf(targetUrl)}`;

export async function discoverTargets(supabase: any) {
  const slugs = new Set<string>();
  for (const f of ["sitemap-auctions-vehicles.xml", "sitemap-results.xml"]) {
    const res = await archiveFetch(`${SITE}/${f}`, { platform: "pcarmarket", useFirecrawl: false, skipCache: true, callerName: "import-pcarmarket-listing", directFetchOptions: { publicOnly: true, timeout: 40_000 } });
    if (res.statusCode === 403 || res.statusCode === 429) return { success: false, stopped: "blocked_by_source", status: res.statusCode };
    if (!res.html) throw new Error(`${f} ${res.error ?? `HTTP ${res.statusCode}`}`);
    const xml = res.html;
    for (const m of xml.matchAll(/<loc>[^<]*\/(?:auction|results)\/([^<\/]+)<\/loc>/g)) slugs.add(m[1]);
    await sleep(2000);
  }
  const known = new Set<string>();
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabase.from("source_targets").select("listing_url").eq("source_slug", "pcarmarket").order("id").range(from, from + 999);
    if (error) throw error;
    for (const r of data ?? []) known.add(bareSlug(slugOf(r.listing_url)));
    if ((data?.length ?? 0) < 1000) break;
  }
  const fresh = [...slugs].filter((s) => !known.has(bareSlug(s)));
  const now = new Date().toISOString();
  let added = 0;
  for (let i = 0; i < fresh.length; i += 100) {
    const rows = fresh.slice(i, i + 100).map((s) => ({
      source_slug: "pcarmarket",
      listing_url: `${SITE}/auction/${s}`,
      sitemap_file: "sitemap-results.xml|sitemap-auctions-vehicles.xml",
      first_discovered_at: now,
      last_seen_at: now,
    }));
    const { error } = await supabase.from("source_targets").upsert(rows, { onConflict: "listing_url", ignoreDuplicates: true });
    if (error) throw error;
    added += rows.length;
  }
  return { success: true, sitemap_slugs: slugs.size, known_targets: known.size, added };
}

/**
 * Settle lane. A lot landed while open got an event 'active' and a queue row, and the target walk below treats both as
 * done, so nothing read it again after the close: on 2026-12-09, 104 PCARMARKET episodes were 'active' past their end
 * (92 of them with a queue row) and 159 more had no end clock after 14 days. This lane re-reads those lots' /results/
 * page (direct fetch, free, archived) and hands it to the single-lot path, which writes the outcome the page states.
 * A lot that is not a car has no page the single-lot path can read; its stated result closes its own episode (2026-12-30: 193 of
 * 227 candidates were watches, tools and signs, read every six hours and never closed).
 * Every run leaves one extraction_runs row with a count per reason, so a group that never closes shows itself.
 * Candidates are bounded (500) and rotated by a 10-minute slot so an unreadable lot (a watch, a sign) never holds the lane.
 */
export function settleSlice<T>(rows: T[], max: number, now = Date.now(), take = max): T[] {
  if (!rows.length || max <= 0) return [];
  const start = (Math.floor(now / 600_000) * max) % rows.length;
  return [...rows.slice(start), ...rows.slice(0, start)].slice(0, Math.min(take, rows.length));
}

/** The lots with no open episode_vin_contradicts_page item: a refused one waits for a relink, and each new read is refused again. */
export async function withoutRefused<T extends { source_url: string }>(supabase: any, rows: T[]): Promise<T[]> {
  if (!rows.length) return rows;
  const forms = (u: string) => [eventUrlFor(u), `${SITE}/auction/${slugOf(u)}`];
  const { data, error } = await supabase.from("import_queue").select("listing_url").in("listing_url", rows.flatMap((r) => forms(r.source_url)))
    .is("outcome", null).eq("revision_detail->>reason", "episode_vin_contradicts_page");
  if (error) { console.warn(`[pcarmarket] refused lots not read: ${error.message}`); return rows; }
  const refused = new Set((data ?? []).map((r: { listing_url: string }) => slugOf(r.listing_url)));
  return rows.filter((r) => !refused.has(slugOf(r.source_url)));
}

export async function settleEnded(supabase: any, supabaseUrl: string, max: number, delayMs: number, deadline: number) {
  const out = { candidates: 0, read: 0, settled: 0, still_open: 0, not_vehicle: 0, failed: 0, stopped: null as string | null, errors: [] as string[], reasons: {} as Record<string, number> };
  if (max <= 0) return out;
  const startedAt = new Date().toISOString();
  const unsettled: { url: string; reason: string }[] = [];
  const note = (reason: string, url?: string) => { out.reasons[reason] = (out.reasons[reason] ?? 0) + 1; if (url) unsettled.push({ url, reason }); };
  const closedBefore = new Date(Date.now() - 30 * 60_000).toISOString();
  const landedBefore = new Date(Date.now() - 3 * 86_400_000).toISOString();
  const { data: rows, error } = await supabase.from("vehicle_events").select("id, vehicle_id, source_url")
    .eq("source_platform", "pcarmarket").eq("event_status", "active")
    .or(`ended_at.lt.${closedBefore},and(ended_at.is.null,created_at.lt.${landedBefore})`)
    .order("ended_at", { ascending: true, nullsFirst: false }).order("id", { ascending: true }).limit(500);
  if (error) { out.errors.push(`settle candidates: ${error.message}`.slice(0, 200)); return out; }
  out.candidates = rows?.length ?? 0;
  const key = projectSecretKey()!;
  // Three times what one run reads, from the same start, so refused lots do not leave it short.
  const slice = await withoutRefused(supabase, settleSlice((rows ?? []) as { id: string; vehicle_id: string; source_url: string }[], max, Date.now(), max * 3));
  for (const ev of slice.slice(0, max)) {
    if (Date.now() > deadline) { out.stopped = "time_budget"; break; }
    const slug = slugOf(ev.source_url);
    try {
      const get = (u: string) => archiveFetch(u, { platform: "pcarmarket", useFirecrawl: false, skipCache: true, callerName: "import-pcarmarket-listing", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
      let page = await get(`${SITE}/results/${bareSlug(slug)}`);
      if (!page.html || page.statusCode === 404) { await sleep(delayMs); page = await get(`${SITE}/auction/${bareSlug(slug)}`); }
      const status = page.statusCode ?? 0;
      if (status === 403 || status === 429) { out.stopped = "blocked_by_source"; break; }
      out.read++;
      const missing = status === 404 || status === 410;
      if (missing || !page.html) { out.not_vehicle++; note(missing ? "page_not_found" : "no_html", ev.source_url); await sleep(delayMs); continue; }
      if (!page.html.includes("Car Details")) {
        out.not_vehicle++;
        const result = parseLotResult(page.html);
        if (result === "open") { out.still_open++; note("still_open", ev.source_url); }
        else if (!result) note("no_result_on_page", ev.source_url);
        else if (!(await saysNotACar(supabase, ev.vehicle_id))) note("kind_says_vehicle", ev.source_url);
        else {
          const done = await closeEpisode(supabase, ev.id, (u) => bareSlug(slugOf(u)) === bareSlug(result.slug),
            { status: result.status, amount: result.amount, endedAt: result.endedAt, basis: "results_page", source: page.url });
          if (done === "closed") { out.settled++; note("closed_not_a_car"); } else note(done, ev.source_url);
        }
        await sleep(delayMs);
        continue;
      }
      const res = await fetch(`${supabaseUrl}/functions/v1/import-pcarmarket-listing`, { // guardrail-allow: raw-fetch (our own function)
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
        body: JSON.stringify({ url: `${SITE}/auction/${slug}`, html: page.html }),
        signal: AbortSignal.timeout(60_000),
      });
      const done = await res.json().catch(() => ({}));
      if (done.refused) { out.failed++; note(`refused_${done.refused}`, ev.source_url); await sleep(delayMs); continue; }
      if (!res.ok || !done.success || done.event_write_error) throw new Error(`import ${res.status}: ${done.event_write_error ?? done.error ?? "failed"}`);
      const { data: after } = await supabase.from("vehicle_events").select("event_status").eq("id", ev.id).maybeSingle();
      if (after?.event_status && after.event_status !== "active") { out.settled++; note("closed_car"); }
      else {
        out.still_open++;
        const { data: copies } = await supabase.from("vehicle_events").select("id, event_status").eq("source_platform", "pcarmarket").eq("source_url", ev.source_url);
        note((copies ?? []).some((c: any) => c.id !== ev.id && c.event_status !== "active") ? "second_copy_open" : "still_open", ev.source_url);
      }
    } catch (err: any) {
      out.failed++; note("error", ev.source_url);
      if (out.errors.length < 5) out.errors.push(`${ev.source_url}: ${String(err?.message || err).slice(0, 200)}`);
    }
    await sleep(delayMs);
  }
  const { error: logError } = await supabase.from("extraction_runs").insert({ source: "pcarmarket-settle", status: out.stopped ?? "completed",
    started_at: startedAt, completed_at: new Date().toISOString(), vehicles_created: 0, vehicles_updated: 0,
    metadata: { writer: SETTLE_WRITER, candidates: out.candidates, read: out.read, settled: out.settled, reasons: out.reasons, unsettled } });
  if (logError) out.errors.push(`settle log: ${logError.message}`.slice(0, 200));
  return out;
}

export async function batchFromTargets(supabase: any, supabaseUrl: string, body: Record<string, any>) {
  const limit = Math.min(Math.max(Math.floor(Number(body.limit)) || 30, 1), 40);
  const delayMs = Math.max(Math.floor(Number(body.delay_ms)) || 2000, 2000);
  const budgetMs = 110_000;
  const started = Date.now();
  // Ended lots first, inside the same cron call and its free-fetch throttle: up to 6 a run (36 an hour), at most 45 s.
  const settle = await settleEnded(supabase, supabaseUrl, Math.min(Math.max(Math.floor(Number(body.settle_limit ?? 6)) || 0, 0), 12),
    delayMs, started + 45_000);
  if (settle.stopped === "blocked_by_source") return { success: true, settle, picked: 0, landed: 0, stopped: "blocked_by_source" };

  const { data: last } = await supabase
    .from("import_queue").select("raw_data").eq("extractor_version", TARGETS_TAG).contains("raw_data", { lane: "backlog" })
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  let cursor = Number(body.after_id) || Number(last?.raw_data?.target_id) || 0;

  const picked: { id: number; listing_url: string; lane: string }[] = [];
  const isDone = async (targets: { listing_url: string }[]) => {
    const [{ data: queued }, { data: landed }] = await Promise.all([
      supabase.from("import_queue").select("listing_url").in("listing_url", targets.map((t) => t.listing_url)),
      supabase.from("vehicle_events").select("source_url").eq("source_platform", "pcarmarket").in("source_url", targets.map((t) => eventUrlFor(t.listing_url))),
    ]);
    return new Set([...(queued ?? []).map((r: any) => r.listing_url), ...(landed ?? []).map((r: any) => r.source_url)]);
  };
  // Newly discovered auctions first (up to half the batch), so they land while fresh; the cursor walk takes the backlog.
  const { data: fresh } = await supabase
    .from("source_targets").select("id, listing_url").eq("source_slug", "pcarmarket")
    .gte("first_discovered_at", new Date(Date.now() - 3 * 86_400_000).toISOString())
    .order("id", { ascending: false }).limit(100);
  if (fresh?.length) {
    const done = await isDone(fresh);
    for (const t of fresh) {
      if (picked.length < Math.ceil(limit / 2) && !done.has(t.listing_url) && !done.has(eventUrlFor(t.listing_url))) picked.push({ ...t, lane: "fresh" });
    }
  }
  for (let page = 0; page < 20 && picked.length < limit; page++) {
    const { data: targets, error } = await supabase
      .from("source_targets").select("id, listing_url").eq("source_slug", "pcarmarket")
      .gt("id", cursor).order("id", { ascending: true }).limit(200);
    if (error) throw error;
    if (!targets?.length) break;
    cursor = targets[targets.length - 1].id;
    const done = await isDone(targets);
    for (const t of targets) {
      if (picked.length < limit && !picked.some((p) => p.id === t.id) && !done.has(t.listing_url) && !done.has(eventUrlFor(t.listing_url))) picked.push({ ...t, lane: "backlog" });
    }
  }

  const results = { picked: picked.length, landed: 0, held: 0, not_vehicle: 0, failed: 0, stopped: null as string | null, errors: [] as string[] };
  const key = projectSecretKey()!;
  let streak = 0;
  for (const t of picked) {
    if (Date.now() - started > budgetMs) { results.stopped = "time_budget"; break; }
    const { data: row, error: claimErr } = await supabase.from("import_queue").insert({
      listing_url: t.listing_url, status: "processing", extractor_version: TARGETS_TAG,
      raw_data: { target_id: t.id, lane: t.lane }, locked_at: new Date().toISOString(), source_id: PCM_SOURCE_ID,
    }).select("id").single();
    if (claimErr || !row) continue; // another run holds this target
    const finish = async (status: string, error?: string, vehicleId?: string, snapshotId?: string | null, eventId?: string) => {
      const { data: updated, error: writeError } = await supabase.from("import_queue").update({
        status, error_message: error?.slice(0, 500) ?? null, vehicle_id: vehicleId ?? null,
        processed_at: new Date().toISOString(), locked_at: null, locked_by: null,
        ...(snapshotId ? { snapshot_id: snapshotId } : {}),
        ...(eventId ? { outcome_detail: { event_id: eventId, episode_vehicle_id: vehicleId } } : {}),
      }).eq("id", row.id).select("id").maybeSingle();
      if (writeError || !updated) throw new Error(`queue finish: ${writeError?.message ?? "no row returned"}`);
    };
    let capturedSnapshotId: string | null = null;
    let returnedVehicleId: string | undefined;
    try {
      const url = `${SITE}/auction/${slugOf(t.listing_url)}`;
      // Ended lots live at /results/<slug> (old /auction/ and /auction/marketplace- URLs redirect there in two hops,
      // which the direct fetcher does not follow); live ones stay at /auction/<slug>.
      const get = (u: string) => archiveFetch(u, { platform: "pcarmarket", useFirecrawl: false, callerName: "import-pcarmarket-listing", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
      let page = await get(`${SITE}/results/${bareSlug(slugOf(t.listing_url))}`);
      if (!page.html || page.statusCode === 404) { await sleep(delayMs); page = await get(`${SITE}/auction/${bareSlug(slugOf(t.listing_url))}`); }
      capturedSnapshotId = page.snapshotId;
      const status = page.statusCode ?? 0;
      if (status === 404 || status === 410) { await finish("skipped", "PAGE_NOT_FOUND", undefined, capturedSnapshotId); await supabase.rpc("resolve_revision_item", { p_id: row.id, p_outcome: "dead_page", p_detail: { http: status } }); results.not_vehicle++; streak = 0; }
      else if (status === 403 || status === 429) { await finish("failed", `HTTP ${status}`, undefined, capturedSnapshotId); results.failed++; results.stopped = "blocked_by_source"; break; }
      else if (!page.html) throw new Error(page.error || `no html (status ${status})`);
      else if (!page.html.includes("Car Details")) { await finish("skipped", "not_a_vehicle_page", undefined, capturedSnapshotId); await supabase.rpc("resolve_revision_item", { p_id: row.id, p_outcome: "non_vehicle", p_detail: { page: "no Car Details block" } }); results.not_vehicle++; streak = 0; }
      else {
        const res = await fetch(`${supabaseUrl}/functions/v1/import-pcarmarket-listing`, {
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
          body: JSON.stringify({ url, html: page.html }),
          signal: AbortSignal.timeout(60_000),
        });
        const out = await res.json().catch(() => ({}));
        returnedVehicleId = typeof out.vehicle_id === "string" ? out.vehicle_id : undefined;
        const receipt = pcmLandingReceipt(res.ok, res.status, out, page.snapshotId);
        if (receipt.kind === "failed") throw new Error(receipt.message);
        if (receipt.kind === "held") {
          // The revision is keyed to this target's original address; keep the source capture and the hold.
          const err = await recordRevision(supabase, { url: t.listing_url, missing: receipt.missing,
            reason: receipt.reason, next: receipt.next, raisedBy: "import-pcarmarket-listing",
            snapshotId: page.snapshotId, vehicleId: receipt.vehicleId, detail: receipt.detail });
          if (err) throw new Error(`revision write: ${err}`);
          await finish("revision", receipt.message, receipt.vehicleId, page.snapshotId);
          results.held++;
        } else {
          await finish("complete", undefined, receipt.vehicleId, page.snapshotId, receipt.eventId);
          results.landed++;
        }
        streak = 0;
      }
    } catch (err: any) {
      const msg = String(err?.message || err);
      await finish("failed", msg, returnedVehicleId, capturedSnapshotId);
      if (!/^import 409/.test(msg)) { const k = classifyFailure(msg); await recordRevision(supabase, { url: t.listing_url, missing: ["landing"], reason: k.reason, next: k.next, raisedBy: "import-pcarmarket-listing", snapshotId: capturedSnapshotId, vehicleId: returnedVehicleId, detail: { error: msg.slice(0, 300) } }); } // a 409 identity refusal is recorded by the importer itself
      results.failed++; streak++;
      if (results.errors.length < 5) results.errors.push(`${t.listing_url}: ${msg.slice(0, 200)}`);
      if (/\b(403|429)\b/.test(msg)) { results.stopped = "blocked_by_source"; break; }
      if (streak >= 3) { results.stopped = "3_failures_in_a_row"; break; }
    }
    await sleep(delayMs);
  }
  return { success: true, cursor, settle, ...results };
}

/** reparse_retained worker: re-run the current parser on the retained capture (no fetch). */
export async function revisePcm(supabase: any, supabaseUrl: string, body: Record<string, any>) {
  const key = projectSecretKey()!;
  return await reviseRetained(supabase, {
    sourceName: "PCARMARKET", worker: "import-pcarmarket-listing:revise", limit: Math.floor(Number(body.limit)) || 10,
    reparse: async (it) => {
      const bare = bareSlug(slugOf(it.listing_url));
      let html: string | null = null;
      let snapshotId: string | null = null;
      for (const u of [`${SITE}/results/${bare}`, `${SITE}/auction/${bare}`]) {
        const page = await readArchivedPage(u, { platform: "pcarmarket", maxAgeSec: 10 * 365 * 86400, htmlOnly: true });
        if (page.html) { html = page.html; snapshotId = page.snapshotId; break; }
      }
      if (!html) return { ok: false, noCapture: true };
      if (!html.includes("Car Details")) return { ok: true, nonVehicle: true };
      const res = await fetch(`${supabaseUrl}/functions/v1/import-pcarmarket-listing`, {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
        body: JSON.stringify({ url: `${SITE}/auction/${slugOf(it.listing_url)}`, html }), signal: AbortSignal.timeout(60_000),
      });
      const out = await res.json().catch(() => ({}));
      const receipt = pcmLandingReceipt(res.ok, res.status, out, snapshotId);
      if (receipt.kind === "failed") return { ok: false, detail: { status: res.status, error: receipt.message.slice(0, 200) } };
      if (receipt.kind === "held") return { ok: false, nextAction: receipt.next, detail: {
        ...receipt.detail, error: receipt.message, snapshot_id: snapshotId,
      } };
      return { ok: true, whole: true, detail: { vehicle_id: receipt.vehicleId, event_id: receipt.eventId, snapshot_id: snapshotId } };
    },
  });
}

/**
 * Read the end date and result of lots we already hold, from their /results/ page, archived through archiveFetch (the capture is
 * retained and its snapshot id returned for the citation). Writes nothing to any vehicle: a correction cites this snapshot.
 */
export async function readEnded(body: Record<string, any>) {
  const urls: string[] = (Array.isArray(body.urls) ? body.urls : []).filter((u: unknown) => typeof u === "string" && /pcarmarket\.com\/auction\//.test(u)).slice(0, 12);
  const out: Record<string, unknown>[] = [];
  for (const u of urls) {
    const bare = bareSlug(slugOf(u));
    const page = await archiveFetch(`${SITE}/results/${bare}`, { platform: "pcarmarket", useFirecrawl: false, callerName: "import-pcarmarket-listing", directFetchOptions: { publicOnly: true, timeout: 25_000 } });
    if (page.statusCode === 403 || page.statusCode === 429) { out.push({ url: u, stopped: "blocked_by_source", status: page.statusCode }); break; }
    const parsed = page.html ? parseSsrPage(page.html) : null;
    out.push({
      url: u, status: page.statusCode, snapshot_id: page.snapshotId, cached: page.cached,
      ended_at: parsed?.auctionEndDate ?? null, outcome: parsed?.auctionOutcome ?? null, price: parsed?.salePrice ?? null,
    });
    await sleep(2000);
  }
  return { success: true, results: out };
}
