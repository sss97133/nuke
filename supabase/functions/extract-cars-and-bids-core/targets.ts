// Landing Cars & Bids lots from source_targets, spending Firecrawl credits sparingly (direct fetch is 403).
//   discover_targets    reads C&B's auctions sitemap (1 credit), adds auction ids not held as vehicle_events or targets,
//                       newest sitemap entries first so they get the lowest target ids
//   batch_all_ended    takes the next eligible unqueued lots from Postgres, across years
//   batch_from_targets  retains explicit caller filters; one Firecrawl scrape per lot (HTML + Markdown + gallery and discussion actions,
//                       1 credit measured 2026-12-13), then the single-lot path in index.ts archives and parses it
// Each target tried gets an import_queue row (extractor_version TARGETS_TAG, raw_data.target_id): that row is the cursor.
// Hard cap: max_total reservations by this tag including control retries (default 5000).

import { firecrawlScrape, firecrawlRemainingCredits } from "../_shared/firecrawl.ts";
import { sha256Hex } from "../_shared/batAuctionRecord.ts";
import { chassisFromListItemText } from "../_shared/batChassis.ts";
import { softWrite } from "../_shared/writeResult.ts";
import { classifyFailure, recordRevision, reviseRetained } from "../_shared/revisionWorker.ts";
import { ALL_PHOTOS, captureFailure, discussionControlReceipt, NEWEST, READY_SORT } from "./cabControls.ts";

export const TARGETS_TAG = "carsandbids-targets:1";
const CAB_SOURCE_ID = "960d1c7f-f711-4f95-9eb5-8e57833f7e0a"; // scrape_sources "Cars and Bids"; claim_revision_items matches on its name
const SITEMAP = "https://carsandbids.com/cab-sitemap/auctions.xml";
// Newest reveals the first ~80 thread entries. Bids and messages share that page.
// Run in the source browser before opening the gallery. If the control is absent
// or stalls, keep what loaded. The parser still checks each count for revision.
export const LOAD_MORE_COMMENTS = `(async () => {
    const thread = () => document.querySelector(".cnb-details-comments");
    let pages = 0;
    const until = Date.now() + 8500;
    const count = () => thread()?.querySelectorAll("li[data-id]").length ?? 0;
    const loading = () => thread()?.querySelector('li.loading-more [role="status"]')?.getClientRects().length;
    const pause = () => new Promise(done => setTimeout(done, Math.min(180, Math.max(0, until - Date.now()))));
    while (pages < 12 && Date.now() < until) {
      // Newest can show the first 20 entries and a spinner in place of
      // the button. Opening photos at that point freezes a partial thread.
      if (loading()) { await pause(); continue; }
      const button = thread()?.querySelector("li.load-more > button");
      if (!button || button.disabled || button.form || !button.getClientRects().length ||
          button.closest('a,form,[aria-disabled="true"],[aria-hidden="true"],[hidden],[inert]') ||
          button.checkVisibility?.({ checkOpacity: true, checkVisibilityCSS: true }) === false ||
          button.textContent.trim().toLowerCase() !== "load more comments") break;
      const before = count();
      button.click();
      pages++;
      const deadline = Math.min(until, Date.now() + 2400);
      do { await pause(); }
      while (count() <= before && Date.now() < until && (Date.now() < deadline || loading()));
      if (count() <= before) break;
    }
    return pages;
  })()`;
const DEEP_ACTIONS = [
  { type: "wait", milliseconds: 2000 },
  { type: "executeJavascript", script: READY_SORT }, { type: "wait", milliseconds: 500 },
  { type: "executeJavascript", script: NEWEST }, { type: "wait", milliseconds: 2500 },
  { type: "executeJavascript", script: LOAD_MORE_COMMENTS },
  { type: "executeJavascript", script: ALL_PHOTOS }, { type: "wait", milliseconds: 2500 },
];
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
/**
 * A retained, successful capture of an ENDED auction page is final: the result will not change, so re-fetching it only spends a
 * credit (daily-capture-master found 91 paid re-fetches of URLs that already had a successful snapshot in 7 days). The
 * extractor's own cache lookup reads it for free. A live-auction capture is stale by definition and does not count.
 */
export async function retainedEndedCapture(supabase: any, url: string, requireReadable = false): Promise<string | null> {
  const base = url.replace(/\/+$/, "");
  const { data, error } = await supabase.from("listing_page_snapshots").select("id")
    .in("listing_url", [base, `${base}/`]).eq("success", true).like("html", "%bid-bar  ended%")
    .order("fetched_at", { ascending: false }).limit(1);
  if (requireReadable && (error || !Array.isArray(data))) throw Error("C&B recovery cache unreadable");
  if (error) return null; // preserve the ordinary new-lot policy
  return data?.[0]?.id ?? null;
}

export const auctionId = (url: string) => url.match(/\/auctions\/([^/?#]+)/)?.[1] ?? null;

export async function discoverTargets(supabase: any, firecrawlApiKey: string) {
  const res = await firecrawlScrape(
    { url: SITEMAP, formats: ["rawHtml"] },
    { apiKey: firecrawlApiKey, freshV2: true, timeoutMs: 60_000, maxAttempts: 1 },
  );
  const xml: string = res.raw?.data?.rawHtml ?? "";
  // The sitemap covers the last 12 months, unordered; take it newest lastmod first so recent auctions get the low target ids.
  const entries = [...xml.matchAll(/<url>([\s\S]*?)<\/url>/g)].flatMap((m) => {
    const url = m[1].match(/<loc>([^<]+\/auctions\/[^<]+)<\/loc>/)?.[1];
    return url ? [{ url, lastmod: m[1].match(/<lastmod>([^<]+)<\/lastmod>/)?.[1] ?? "" }] : [];
  });
  entries.sort((a, b) => b.lastmod.localeCompare(a.lastmod));
  const urls = entries.map((e) => e.url);
  if (!urls.length) return { success: false, error: res.error ?? "empty sitemap", status: res.httpStatus };

  const held = new Set<string>();
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabase.from("vehicle_events").select("source_url").eq("source_platform", "cars_and_bids").range(from, from + 999);
    if (error) throw error;
    for (const r of data ?? []) { const id = auctionId(r.source_url); if (id) held.add(id.toLowerCase()); } // older writers lowercased ids
    if ((data?.length ?? 0) < 1000) break;
  }
  const known = new Set<string>();
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabase.from("source_targets").select("listing_url").eq("source_slug", "cars-and-bids").order("id").range(from, from + 999);
    if (error) throw error;
    for (const r of data ?? []) { const id = auctionId(r.listing_url); if (id) known.add(id.toLowerCase()); }
    if ((data?.length ?? 0) < 1000) break;
  }
  const fresh = urls.filter((u) => { const id = auctionId(u)!.toLowerCase(); return !held.has(id) && !known.has(id); });
  const now = new Date().toISOString();
  let added = 0;
  for (let i = 0; i < fresh.length; i += 100) {
    const rows = fresh.slice(i, i + 100).map((u) => ({ source_slug: "cars-and-bids", listing_url: u, sitemap_file: "cab-sitemap/auctions.xml", first_discovered_at: now, last_seen_at: now }));
    const { error } = await supabase.from("source_targets").upsert(rows, { onConflict: "listing_url", ignoreDuplicates: true });
    if (error) throw error;
    added += rows.length;
  }
  return { success: true, sitemap_urls: urls.length, held_ids: held.size, known_targets: known.size, added };
}

type Target = { id: number; listing_url: string };

// The scheduled run resolves membership beside the indexed queue, in Postgres.
// Scoped/manual requests still need the old filters. Never let a failed or
// oversized GET turn a page of held lots into a page of new paid candidates.
export async function unqueuedPage(supabase: any, targets: Target[]): Promise<Target[]> {
  const pending: Target[] = [];
  for (let i = 0; i < targets.length; i += 16) {
    const page = targets.slice(i, i + 16);
    const urls = page.flatMap(t => {
      const base = t.listing_url.replace(/\/+$/, "");
      return [base, base + "/"];
    });
    const { data, error } = await supabase.from("import_queue").select("listing_url").in("listing_url", urls);
    if (error || !Array.isArray(data)) throw new Error("Cannot verify Cars & Bids queue membership");
    const held = new Set(data.map((r: any) => r.listing_url.replace(/\/+$/, "")));
    pending.push(...page.filter(t => !held.has(t.listing_url.replace(/\/+$/, ""))));
  }
  return pending;
}

export function sameLotEvent(held: { id: string; source_listing_id: string | null; source_url: string | null }[], lot: string) {
  const matches = held.filter(e => {
    const urlLot = auctionId(e.source_url ?? "");
    if (urlLot !== lot && e.source_listing_id !== lot) return false;
    if ((urlLot && urlLot !== lot) || (e.source_listing_id && e.source_listing_id !== lot)) {
      throw new Error("Cars & Bids lot ID and URL disagree");
    }
    return true;
  });
  if (matches.length > 1) throw new Error("Multiple Cars & Bids events claim this lot");
  return matches[0]?.id ?? null;
}

const UUID = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
type RepeatPin = { snapshot_id: string; vehicle_id: string; html_sha256: string };
export function repeatRequest(url: string, pin: RepeatPin) {
  if (!UUID.test(pin?.snapshot_id) || !UUID.test(pin?.vehicle_id) || !/^[a-f0-9]{64}$/.test(pin?.html_sha256)) {
    throw Error("extract 409: invalid C&B repeat receipt");
  }
  return { url, retained_only: true, retained_snapshot_id: pin.snapshot_id,
    require_ended: true, skip_image_match: true, repeat_pin: pin };
}

// Only the scheduled request which submitted these exact bytes can ask for
// the second pass. Neither a generic conflict nor a URL-only cache hit qualifies.
export async function repeatRetry(url: string, html: string, status: number, out: any) {
  if (status !== 409 || out?.refused !== "repeat_retained_required") return null;
  if (!html || out.listing_url !== url.replace(/\/$/, "") || out.html_sha256 !== await sha256Hex(html)) {
    throw Error("extract 409: mismatched C&B repeat receipt");
  }
  return repeatRequest(url, { snapshot_id: out.snapshot_id, vehicle_id: out.vehicle_id, html_sha256: out.html_sha256 });
}

// An identity mismatch has its own relink receipt in the extractor. All
// other second-pass refusals must stay visible without scheduling another
// attempt or attaching a disputed parent to the queue.
export function repeatRevision(url: string, pin: RepeatPin, held?: { refused: string; error: string }) {
  if (held?.refused === "different_car") return null;
  return {
    url, missing: ["repeat_sale"], reason: "unlinked_capture", next: held ? "wait" : "reparse_retained",
    snapshotId: pin.snapshot_id, vehicleId: held ? null : pin.vehicle_id,
    detail: { repeat_pin: pin, ...held }, raisedBy: "extract-cars-and-bids-core",
  };
}

function repeatLanded(pin: RepeatPin, out: any) {
  const c = out?.completeness;
  return out?.success === true && out.snapshot_id === pin.snapshot_id && out.vehicle_id === pin.vehicle_id &&
    out.observation_id && out.repeat_event_id && out.created === false &&
    (out.result?.outcome === "sold" || (out.result?.outcome === "reserve_not_met" && out.result.amount > 0 &&
      !out.result.buyer && !out.result.post_auction_sale)) &&
    c?.bids_landed > 0 && c.bids_landed === c.bids_claimed && c.photos_landed > 0 &&
    c.photos_landed === c.photos_claimed && c.comments_landed >= 0 && c.comments_landed === c.comments_claimed;
}

// The only allowed replacements are the original 176 provider-control
// failures, once each. Reuse the same queue row. Keep the reservation in
// max_total even if an isolate dies after capture and before completion.
const CONTROL_MISSES = 176;
type ControlLease = Target & { queue_id: string; worker: string };

async function claimControlRetry(db: any): Promise<ControlLease | null> {
  const worker = crypto.randomUUID();
  const { data, error } = await db.rpc("claim_cars_bids_control_retry", { p_worker: worker });
  if (error || !Array.isArray(data) || data.length > 1) throw Error("Invalid C&B claim");
  if (data.length === 0) return null;
  const row = data[0];
  if (!UUID.test(row?.queue_id) || !Number.isSafeInteger(row?.id) || row.id <= 0 ||
      !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]+(?:\/[^/?#]+)?$/.test(row.listing_url)) {
    throw Error("Invalid C&B reservation");
  }
  return { ...row, worker };
}

/** An optional, secondary claim after the original queue has closed. Never
 * reuse it to match a car, settle the lot, request another page or reopen a
 * successful receipt. SQL reads the label again on these same retained bytes.
 */
export async function citeCabChassis(
  db: any, queueId: string, url: string, html: string, out: any, deadline: number,
): Promise<"landed" | "held" | "unconfirmed" | null> {
  const year = out?.extracted?.year;
  if (!Number.isInteger(year) || year < 1886 || year >= 1981 || out.extracted.vin != null ||
      !html || out.created !== true || out.success !== true || out.repeat_event_id || out.listing_url !== url ||
      !["sold", "reserve_not_met"].includes(out.result?.outcome) ||
      ![queueId, out.vehicle_id, out.observation_id, out.snapshot_id].every(id => typeof id === "string" && UUID.test(id))) return null;

  const label = html.match(/<dt>VIN<\/dt><dd>([A-Z0-9]{5,10})<\/dd>/)?.[1];
  if (!label || chassisFromListItemText("VIN: " + label)?.value !== label) return null;
  try {
    const digest = await sha256Hex(html);
    const remaining = Math.min(4000, deadline - Date.now());
    if (remaining < 1000) return "unconfirmed";
    const { data, error } = await db.rpc("land_cab_retained_chassis", {
      p_queue: queueId, p_vehicle: out.vehicle_id, p_observation: out.observation_id,
      p_snapshot: out.snapshot_id, p_sha: digest,
    }).abortSignal(AbortSignal.timeout(remaining));
    return error || typeof data !== "boolean" ? "unconfirmed" : data ? "landed" : "held";
  } catch {
    // The writer is idempotent. A lost reply is not proof of failure.
    return "unconfirmed";
  }
}

function controlLanding(t: Target, out: any) {
  const r = out?.result;
  if (out?.success !== true || out?.listing_url !== t.listing_url ||
      ![out.vehicle_id, out.snapshot_id, out.observation_id].every(id => UUID.test(id)) ||
      !["sold", "reserve_not_met"].includes(r?.outcome) || !Number.isFinite(r?.amount) || r.amount <= 0 ||
      !r.ended_at || !(Date.parse(r.ended_at) <= Date.now()) ||
      !out.completeness || typeof out.completeness !== "object" || Array.isArray(out.completeness)) {
    throw Error("Unproven C&B recovery receipt");
  }
  return {
    kind: "landed", vehicle_id: out.vehicle_id, snapshot_id: out.snapshot_id,
    observation_id: out.observation_id, outcome: r.outcome, amount: r.amount, ended_at: r.ended_at,
    completeness: out.completeness,
  };
}

async function finishControlRetry(db: any, lease: ControlLease, receipt: Record<string, unknown>) {
  const { data, error } = await db.rpc("finish_cars_bids_control_retry", {
    p_id: lease.queue_id, p_worker: lease.worker, p_receipt: { ...receipt, listing_url: lease.listing_url },
  });
  const expected = receipt.kind === "landed" ? ["landed_whole", "partial"] :
    receipt.kind === "dead_page" ? ["dead_page"] : ["held", "superseded"];
  if (error || !expected.includes(data)) throw Error("C&B control retry receipt failed");
  return data;
}

export async function batchFromTargets(supabase: any, supabaseUrl: string, key: string, firecrawlApiKey: string, body: Record<string, any>) {
  const scheduled = body.action === "batch_all_ended";
  const limit = Math.min(Math.max(Math.floor(Number(body.limit)) || 7, 1), scheduled ? 7 : 12);
  const delayMs = Math.max(Math.floor(Number(body.delay_ms)) || 2000, 2000);
  const maxTotal = Math.min(scheduled ? 20000 : Infinity, Math.max(Math.floor(Number(body.max_total)) || 5000, 1));
  const budgetMs = 110_000;
  // The scheduled pg_net request expires at 120 s. A provider call alone
  // can take 45 s, followed by canonical intake, receipt and cool-down.
  // Stop before claiming another lot. Preserve the active lot's full checks.
  const lastStartMs = scheduled ? 60_000 : budgetMs;
  const started = Date.now();

  const { count, error: countError } = await supabase.from("import_queue").select("id", { count: "exact", head: true }).eq("extractor_version", TARGETS_TAG);
  if (countError || !Number.isSafeInteger(count) || count < 0) return { success: false, stopped: "queue_count_unreadable" };
  if (count >= maxTotal) return { success: true, stopped: "max_total_reached", tried: count, max_total: maxTotal };
  const { count: used, error: retryError } = await supabase.from("import_queue").select("id", { count: "exact", head: true })
    .not("revision_detail->cab_control_retry_v1", "is", null).eq("extractor_version", TARGETS_TAG);
  if (retryError || !Number.isSafeInteger(used) || used < 0 || used > Math.min(count, CONTROL_MISSES)) {
    return { success: false, stopped: "retry_count_unreadable" };
  }
  const tried = count + used;
  if (tried >= maxTotal) return { success: true, stopped: "max_total_reached", tried, max_total: maxTotal };
  let batchSize = Math.min(limit, maxTotal - tried);
  // Credit floor: the account is shared across lanes (FIRECRAWL-BUDGET.md). Stop when the balance is at or under min_balance.
  const minBalance = Math.max(scheduled ? 100 : 0, Math.floor(Number(body.min_balance)) || 0);
  if (minBalance > 0) {
    const remaining = await firecrawlRemainingCredits(firecrawlApiKey);
    if (!Number.isFinite(remaining)) return { success: false, stopped: "credit_balance_unreadable" };
    batchSize = Math.min(batchSize, Math.floor(remaining - minBalance));
    if (batchSize < 1) return { success: true, stopped: "credit_floor_reached", remaining, min_balance: minBalance };
  }
  let cursor = 0;
  const picked: Target[] = [];
  if (scheduled) {
    const { data, error } = await supabase.rpc("cars_bids_unqueued_targets");
    if (error || !Array.isArray(data)) return { success: false, stopped: "target_lookup_failed" };
    picked.push(...data.slice(0, batchSize * 3));
  } else {
    // Year window from the slug (/auctions/<id>/<year>-...): 1964-1991 first, per the owner's tiers.
    // Ended lots only (2026-12-09). A scrape of a live auction is a wasted credit and a result that will change. A target is
    // ended when its page's close date (source_targets.sale_at, read free from the page meta by screening) is before today,
    // or, with no screened date, when the sitemap first listed it more than ended_after_days ago (C&B auctions run 7 days
    // and soft-close by minutes, so 8+ days after first listing is always final).
    const endedOnly = body.ended_only === true;
    const endedAfterDays = Math.max(8, Math.floor(Number(body.ended_after_days)) || 8);
    const todayStart = new Date(new Date().toISOString().slice(0, 10) + "T00:00:00.000Z").toISOString();
    const listedBefore = new Date(Date.now() - endedAfterDays * 86_400_000).toISOString();
    // sale_since: with ended_only, only lots that closed on or after this instant (a backfill window). A screened close date
    // (sale_at) decides; a target with no screened date counts only if it was first listed inside [sale_since - 7 d, today - 8 d].
    const saleSinceMs = Date.parse(String(body.sale_since ?? ""));
    const saleSince = Number.isFinite(saleSinceMs) ? new Date(saleSinceMs).toISOString() : null;
    const listedAfter = saleSinceMs && Number.isFinite(saleSinceMs) ? new Date(saleSinceMs - 7 * 86_400_000).toISOString() : null;
    const minTargetId = Math.max(0, Math.floor(Number(body.min_target_id)) || 0);
    const yearMin = Math.floor(Number(body.year_min)) || 0;
    const yearMax = Math.floor(Number(body.year_max)) || 0;
    const yearRe = yearMin && yearMax ? `/auctions/[^/]+/(${Array.from({ length: yearMax - yearMin + 1 }, (_, i) => yearMin + i).join("|")})-` : null;

    const { data: last, error: cursorError } = await supabase.from("import_queue").select("raw_data").eq("extractor_version", TARGETS_TAG).order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (cursorError) return { success: false, stopped: "cursor_unreadable" };
    cursor = Math.max(minTargetId, Number(body.after_id) || Number(last?.raw_data?.target_id) || 0);

    // Candidates beyond `limit`: a lot another run already claimed (unique import_queue.listing_url) is skipped for free.
    for (let page = 0; page < 10 && picked.length < batchSize * 3; page++) {
      let tq = supabase.from("source_targets").select("id, listing_url").eq("source_slug", "cars-and-bids").gt("id", cursor);
      if (yearRe) tq = tq.filter("listing_url", "match", yearRe);
      if (endedOnly) {
        tq = saleSince && listedAfter
          ? tq.or(`and(sale_at.gte.${saleSince},sale_at.lt.${todayStart}),and(sale_at.is.null,first_discovered_at.gte.${listedAfter},first_discovered_at.lt.${listedBefore})`)
          : tq.or(`sale_at.lt.${todayStart},and(sale_at.is.null,first_discovered_at.lt.${listedBefore})`);
      }
      const { data: targets, error } = await tq.order("id", { ascending: true }).limit(200);
      if (error) throw error;
      if (!targets?.length) break;
      cursor = targets[targets.length - 1].id;
      for (const t of await unqueuedPage(supabase, targets)) if (picked.length < batchSize * 3) picked.push(t);
    }
  }

  const discussion_controls: Record<string, number> = {};
  const results = { candidates: picked.length, duplicate_claims: 0, landed: 0, failed: 0, credits: 0, cache_hits: 0,
    control_retries: 0, control_whole: 0, control_partial: 0, discussion_controls,
    chassis_claims: { landed: 0, held: 0, unconfirmed: 0 }, stopped: null as string | null, errors: [] as string[] };
  let streak = 0;
  let claimed = 0;
  // Substitute slots 1 and 3 of a full scheduled batch. Always leave room
  // for ordinary targets. No extra slot, request window or manual retries.
  const slots = new Set([0, 2]);
  let resume = scheduled && batchSize >= 2 && picked.length >= batchSize && used < CONTROL_MISSES;
  let index = 0;
  while (index < picked.length && claimed < batchSize) {
    if (Date.now() - started >= lastStartMs) { results.stopped = "time_budget"; break; }
    let lease: ControlLease | null = null;
    if (resume && !results.failed && picked.length - index >= batchSize - claimed && slots.delete(claimed)) {
      try { lease = await claimControlRetry(supabase); }
      catch { return { ...results, success: false, stopped: "retry_claim_failed" }; }
      if (!lease) {
        resume = false;
        if (Date.now() - started >= lastStartMs) { results.stopped = "time_budget"; break; }
      }
      else {
        results.control_retries++;
        resume = used + results.control_retries < CONTROL_MISSES;
      }
    }
    const t = lease ?? picked[index++];
    const { data: row, error: claimErr } = lease ? { data: { id: lease.queue_id }, error: null } :
      await supabase.from("import_queue").insert({
        listing_url: t.listing_url, status: "processing", extractor_version: TARGETS_TAG,
        raw_data: { target_id: t.id }, locked_at: new Date().toISOString(), source_id: CAB_SOURCE_ID,
      }).select("id").single();
    if (claimErr?.code === "23505" && claimErr.message?.includes("import_queue_listing_url_key")) {
      results.duplicate_claims++;
      continue;
    }
    if (claimErr || !row?.id) return { ...results, success: false, stopped: "claim_failed", code: claimErr?.code ?? null };
    claimed++;
    let repeat: RepeatPin | undefined;
    let failure: ReturnType<typeof captureFailure> = null;
    let held: { refused: string; error: string } | undefined;
    let closing = false;
    const finish = async (status: string, error?: string, vehicleId?: string, evidence?: Record<string, unknown>) => {
      if (lease) {
        closing = true;
        const outcome = await finishControlRetry(supabase, lease, evidence ??
          { kind: "failed", error: error?.slice(0, 500), reason: (failure ?? classifyFailure(error ?? "")).reason });
        if (outcome === "landed_whole") results.control_whole++;
        if (outcome === "partial") results.control_partial++;
        return;
      }
      softWrite("import_queue update", await supabase.from("import_queue").update({ status, error_message: error?.slice(0, 500) ?? null, vehicle_id: vehicleId ?? null, processed_at: new Date().toISOString() }).eq("id", row.id), results.errors);
    };
    const gone = async (error: string, proof: Record<string, unknown>) => {
      await finish("skipped", error, undefined, { kind: "dead_page", ...proof });
      if (!lease) await supabase.rpc("resolve_revision_item", { p_id: row.id, p_outcome: "dead_page", p_detail: proof });
    };
    try {
      const retained = await retainedEndedCapture(supabase, t.listing_url, !!lease);
      let html = "";
      let markdown = "";
      if (retained) {
        results.cache_hits++; // free: the extractor reads its cached snapshot, no Firecrawl
      } else {
        const fc = await firecrawlScrape(
          {
            url: t.listing_url, formats: ["html", "markdown"], onlyMainContent: false, waitFor: 2500,
            // Same 1 credit as a bare scrape (measured 2026-10-15): comments filtered to Newest show the whole thread, and
            // "All Photos" opens the full gallery. Without these a sold page shows 19 of 51 comments and 9 of 75 photos.
            actions: DEEP_ACTIONS,
          },
          { apiKey: firecrawlApiKey, freshV2: true, timeoutMs: 45_000, maxAttempts: 1 },
        );
        results.credits += Number(fc.raw?.data?.metadata?.creditsUsed ?? (fc.attempts ? 1 : 0));
        const control = discussionControlReceipt(fc.raw);
        discussion_controls[control] = (discussion_controls[control] ?? 0) + 1;
        failure = captureFailure(fc);
        if (failure?.status) { await gone(failure.error, { http: failure.status }); streak = 0; await sleep(delayMs); continue; }
        if (failure) throw new Error(failure.error);
        html = fc.data?.html ?? "";
        markdown = fc.data?.markdown ?? "";
      }
      const extract = async (payload: Record<string, unknown>, timeout = 90_000) => {
        const res = await fetch(`${supabaseUrl}/functions/v1/extract-cars-and-bids-core`, {
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
          body: JSON.stringify(payload), signal: AbortSignal.timeout(timeout),
        });
        return { res, out: await res.json().catch(() => ({})) };
      };
      let { res, out } = await extract({
        url: t.listing_url, skip_image_match: scheduled, require_ended: scheduled,
        ...(retained ? { retained_only: true, retained_snapshot_id: retained } : { html, markdown, recapture: true }),
      });
      const retry = scheduled && !retained ? await repeatRetry(t.listing_url, html, res.status, out) : null;
      if (retry) {
        repeat = retry.repeat_pin;
        const remaining = budgetMs - (Date.now() - started) - 3000;
        if (remaining < 10_000) throw Error("C&B repeat retained replay deferred");
        ({ res, out } = await extract(retry, Math.min(remaining, 90_000)));
        if (res.status === 409) held = {
          refused: String(out?.refused ?? "retained_refused").slice(0, 100),
          error: String(out?.error ?? "C&B retained replay refused").slice(0, 200),
        };
        if (res.ok && !repeatLanded(repeat, out)) throw Error("Incomplete C&B repeat receipts");
      }
      if (res.status === 410) { await gone("page_gone", { page: "gone", ...(lease && { snapshot_id: out.snapshot_id }) }); streak = 0; await sleep(delayMs); continue; }
      if (!res.ok || out.success === false) throw new Error(`extract ${res.status}: ${out.error ?? "failed"}`);
      if (!out.vehicle_id || out.comments_write_error || out.image_insert_error || out.listing_write_error ||
          (scheduled && !out.snapshot_id)) {
        throw new Error("Incomplete Cars & Bids write: " +
          (out.comments_write_error || out.image_insert_error || out.listing_write_error || "missing vehicle or snapshot receipt"));
      }
      await finish("complete", undefined, out.vehicle_id, lease ? controlLanding(t, out) : undefined);
      if (!lease && out.completeness) {
        softWrite("import_queue completeness", await supabase.from("import_queue").update({ raw_data: { target_id: t.id, ...out.completeness } }).eq("id", row.id), results.errors);
        const c = out.completeness;
        const gaps = [
          ...(c.comments_claimed != null && c.comments_landed < c.comments_claimed ? ["comments"] : []),
          ...(c.bids_claimed != null && c.bids_landed < c.bids_claimed ? ["bids"] : []),
          ...(c.photos_claimed != null && c.photos_landed < c.photos_claimed ? ["photos"] : []),
        ];
        if (gaps.length) await recordRevision(supabase, { url: t.listing_url, missing: gaps, reason: "thin_landing", next: "refetch", raisedBy: "extract-cars-and-bids-core", vehicleId: out.vehicle_id, detail: c });
      }
      if (scheduled && !retained && !repeat) {
        const cited = await citeCabChassis(supabase, row.id, t.listing_url, html, out, started + budgetMs - 3000);
        if (cited) results.chassis_claims[cited]++;
      }
      results.landed++; streak = 0;
    } catch (err: any) {
      const msg = String(err?.message || err);
      // Do not turn a failed or ambiguous close into another attempt.
      if (closing) return { ...results, success: false, stopped: "retry_receipt_failed" };
      try { await finish("failed", msg); }
      catch (e) {
        if (!lease) throw e;
        return { ...results, success: false, stopped: "retry_receipt_failed" };
      }
      if (repeat) {
        const revision = repeatRevision(t.listing_url, repeat, held);
        const problem = revision && await recordRevision(supabase, revision);
        if (problem) results.errors.push("Repeat revision registration failed: " + problem);
      } else if (!lease && !/^extract 409/.test(msg)) { // The extractor owns identity refusals.
        const k = failure ?? classifyFailure(msg);
        const problem = await recordRevision(supabase, { url: t.listing_url, missing: ["landing"], reason: k.reason, next: k.next, raisedBy: "extract-cars-and-bids-core", detail: { error: msg.slice(0, 300) } });
        if (problem) results.errors.push("Revision registration failed: " + problem);
      }
      results.failed++; streak++;
      if (results.errors.length < 5) results.errors.push(`${t.listing_url}: ${msg.slice(0, 200)}`);
      if (failure?.next === "wait" || /\b(402|403|429)\b/.test(msg)) { results.stopped = "blocked_or_out_of_credits"; break; }
      if (failure?.next === "refetch") { results.stopped = "incomplete_capture"; break; }
      if (streak >= 3) { results.stopped = "3_failures_in_a_row"; break; }
    }
    await sleep(delayMs);
  }
  if (!claimed && picked.length && results.duplicate_claims === picked.length) results.stopped = "all_candidates_already_claimed";
  return { success: results.failed === 0 && results.stopped !== "all_candidates_already_claimed", cursor, ...results };
}

/** reparse_retained worker: re-run the current parser on the retained capture. retained_only makes the extractor refuse to fetch. */
export async function reviseCab(supabase: any, supabaseUrl: string, key: string, body: Record<string, any>) {
  return await reviseRetained(supabase, {
    sourceName: "Cars and Bids", worker: "extract-cars-and-bids-core:revise", limit: Math.floor(Number(body.limit)) || 10,
    reparse: async (it) => {
      // claim_revision_items returns the missing fields alongside the typed
      // snapshot and vehicle keys. A lost pin must never turn into a URL replay.
      const repeat = (it as { revision_missing?: string[] }).revision_missing?.includes("repeat_sale");
      let pinned: ReturnType<typeof repeatRequest> | undefined;
      if (repeat) {
        const { data, error } = await supabase.from("import_queue").select("revision_detail")
          .eq("id", it.id).eq("listing_url", it.listing_url).single();
        const pin = data?.revision_detail?.repeat_pin;
        if (error || !pin || pin.vehicle_id !== it.vehicle_id || pin.snapshot_id !== it.snapshot_id) {
          return { ok: false, detail: { error: "Missing C&B repeat pin" } };
        }
        pinned = repeatRequest(it.listing_url, pin);
      }
      const res = await fetch(`${supabaseUrl}/functions/v1/extract-cars-and-bids-core`, {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
        body: JSON.stringify(pinned ?? { url: it.listing_url, retained_only: true }), signal: AbortSignal.timeout(90_000),
      });
      const out = await res.json().catch(() => ({}));
      if (pinned && !repeatLanded(pinned.repeat_pin, out)) return { ok: false, detail: { status: res.status, error: "Incomplete C&B repeat" } };
      if (res.status === 409 && out.error === "no_retained_capture") return { ok: false, noCapture: true };
      if (!res.ok || out.success === false) return { ok: false, detail: { status: res.status, error: String(out.error ?? "").slice(0, 200) } };
      const c = out.completeness ?? {};
      const whole = (c.comments_claimed == null || c.comments_landed >= c.comments_claimed) && (c.bids_claimed == null || c.bids_landed >= c.bids_claimed) && (c.photos_claimed == null || c.photos_landed >= c.photos_claimed);
      return { ok: true, whole, detail: c };
    },
  });
}

/**
 * Re-capture lots whose only snapshot was taken mid-auction. Same 1-credit deep scrape as the batch; the new capture is
 * archived as a fresh listing_page_snapshots row (recapture:true makes the extractor prefer it over the cached one), then
 * parsed. A 404 is a not_found revision item, never a result. Reports per URL: snapshot id and the outcome read from it.
 */
export async function recaptureCab(supabase: any, supabaseUrl: string, key: string, firecrawlApiKey: string, body: Record<string, any>) {
  const urls: string[] = (Array.isArray(body.urls) ? body.urls : []).filter((u: unknown) => typeof u === "string" && /^https:\/\/carsandbids\.com\/auctions\//.test(u)).slice(0, 8);
  const minBalance = Math.floor(Number(body.min_balance)) || 0;
  if (minBalance > 0) {
    const remaining = await firecrawlRemainingCredits(firecrawlApiKey);
    if (!Number.isFinite(remaining)) return { success: false, stopped: "credit_balance_unreadable" };
    if (remaining <= minBalance) return { success: true, stopped: "credit_floor_reached", remaining, min_balance: minBalance, results: [] };
  }
  const results: Record<string, unknown>[] = [];
  // Reads one ended page through the extractor. A page it refuses leaves a revision item: without one the lot stays "live"
  // with a capture on file, and cab_close_read_due hands it back every five minutes.
  const read = async (url: string, page: Record<string, unknown>) => {
    let status = 0, out: any = {};
    try {
      const res = await fetch(`${supabaseUrl}/functions/v1/extract-cars-and-bids-core`, {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key },
        body: JSON.stringify({ url, ...page }), signal: AbortSignal.timeout(90_000),
      });
      status = res.status;
      out = await res.json().catch(() => ({}));
    } catch (e) { out = { error: String((e as Error)?.message ?? e) }; }
    const answer = { extract_status: status, snapshot_id: out.snapshot_id ?? null, result: out.result ?? null, vehicle_id: out.vehicle_id ?? null, refused: out.refused ?? null };
    if (status === 410 || (status >= 200 && status < 300 && out.success !== false)) return answer;
    const error = `extract ${status}: ${out.error ?? "failed"}`.slice(0, 300);
    // 409 = whose car this is, is in dispute: nothing to refetch, and the disputed vehicle is not attached.
    const k = status === 409 ? { reason: "unlinked_capture", next: "wait" } : classifyFailure(error);
    const problem = await recordRevision(supabase, {
      url, missing: ["result"], reason: k.reason, next: k.next, raisedBy: "extract-cars-and-bids-core:recapture",
      snapshotId: out.snapshot_id ?? (page.retained_snapshot_id as string | undefined) ?? null, detail: { error, refused: out.refused ?? null },
    });
    return { ...answer, error, ...(problem ? { revision_error: problem } : {}) };
  };
  for (const url of urls) {
    const retained = await retainedEndedCapture(supabase, url);
    if (retained) { // an ended capture is final: read the page on file, no credit
      results.push({ url, fetched: false, cache_hit: true, ...await read(url, { retained_only: true, retained_snapshot_id: retained }), snapshot_id: retained });
      continue;
    }
    const fc = await firecrawlScrape(
      { url, formats: ["html", "markdown"], onlyMainContent: false, waitFor: 2500, actions: DEEP_ACTIONS },
      { apiKey: firecrawlApiKey, freshV2: true, timeoutMs: 45_000, maxAttempts: 1 },
    );
    const failure = captureFailure(fc);
    if (failure) {
      const { error, reason, next, status } = failure;
      const problem = await recordRevision(supabase, { url, missing: ["result"], reason, next, raisedBy: "extract-cars-and-bids-core:recapture", detail: status ? { http: status } : { error: error.slice(0, 200) } });
      results.push({ url, fetched: !!status, ...(status ? { status } : { error: error.slice(0, 160) }), ...(problem ? { revision_error: problem } : {}) });
      if (next === "wait" || next === "refetch") break;
    } else {
      const html = fc.data?.html ?? "";
      const got = await read(url, { html, markdown: fc.data?.markdown ?? "", recapture: true });
      if (got.extract_status === 410) { results.push({ url, fetched: true, status: 404, gone: true, snapshot_id: got.snapshot_id }); await sleep(2000); continue; }
      results.push({ url, fetched: true, status: 200, ...got });
    }
    await sleep(2000);
  }
  return { success: results.every((r) => !r.error && !r.revision_error && Number(r.extract_status ?? 200) < 400), results };
}
