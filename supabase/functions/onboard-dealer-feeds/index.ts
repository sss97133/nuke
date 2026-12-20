import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { archiveFetch } from "../_shared/archiveFetch.ts";
import { parseSchemaOrgVehicle, SCHEMA_ORG_DEALER_PARSER, SCHEMA_ORG_DEALER_STRATEGY } from "../_shared/dealerParser.ts";
import { dealerFeedSlug, dealerSourceSlug, inferListingPattern, inventoryIndexCandidates, sameOriginAnchors } from "../_shared/dealerFeedProbe.ts";

/**
 * onboard-dealer-feeds: turn an organization's own website into a steady
 * listing feed.
 *
 * For each candidate from dealer_feed_probe_candidates() (an organization with
 * a website, no feed on its host and no probe in 30 days): read the home page,
 * find the inventory page, infer the detail-page pattern from its links, and
 * read one or two detail pages through the publisher's own schema.org vehicle
 * markup. When a detail page establishes year, make and model, the dealer is
 * registered: an observation_sources row (species dealer, with the pages
 * examined as its evidence) and a listing_feeds row with
 * fetch_strategy "dealer_schema_org". poll-listing-feeds then visits it on its
 * interval and ingest lands each listing through the native dealer path.
 *
 * Every probe, registered or not, leaves one extraction_runs receipt
 * (source "dealer-feed-probe") with its outcome, so a site is not re-probed
 * for 30 days. Public direct fetches only: no paid renderer, no model.
 */

const PROBE_SOURCE = "dealer-feed-probe";
const PER_SITE_PAGES = 5;

// deno-lint-ignore no-explicit-any
type Db = any;
interface Candidate { organization_id: string; business_name: string; website: string; source_slug: string | null; inventory_hint: string | null }
interface Outcome { organization_id: string; host: string; outcome: string; feed_slug?: string; index_url?: string; regex?: string; listings_seen?: number; examined?: string[] }

const fetchPage = (url: string, platform: string) => archiveFetch(url, {
  platform, maxAgeSec: 86_400, useFirecrawl: false, firecrawlOnBlock: false, includeMarkdown: false,
  directFetchOptions: { publicOnly: true }, callerName: "onboard-dealer-feeds",
});

async function probe(db: Db, c: Candidate, dryRun: boolean): Promise<Outcome> {
  let home: URL;
  try { home = new URL(/^https?:\/\//i.test(c.website) ? c.website : `https://${c.website}`); home.protocol = "https:"; home.pathname = "/"; home.search = ""; home.hash = ""; }
  catch { return { organization_id: c.organization_id, host: c.website, outcome: "website_invalid" }; }
  const out: Outcome = { organization_id: c.organization_id, host: home.hostname, outcome: "no_inventory_pattern", examined: [] };
  let pages = 0;
  const read = async (url: string, platform: string) => {
    if (pages++ >= PER_SITE_PAGES) return null;
    const r = await fetchPage(url, platform);
    if (r.error || !r.html || (!r.cached && r.statusCode !== 200)) return null;
    out.examined!.push(r.snapshotId ? `listing_page_snapshots:${r.snapshotId}` : url);
    return r;
  };
  const first = await read(home.href, "dealer-probe");
  if (!first?.html) return { ...out, outcome: "home_unreadable" };
  const anchors = sameOriginAnchors(first.html, home.href);
  const indexes = inventoryIndexCandidates(home.href, anchors);
  if (c.inventory_hint) { try { const h = new URL(c.inventory_hint); if (h.hostname === home.hostname) indexes.splice(1, 0, h.href); } catch { /* bad hint */ } }
  for (const indexUrl of [...new Set(indexes)]) {
    const page = indexUrl === home.href ? first : await read(indexUrl, "dealer-probe");
    if (!page?.html) continue;
    const pattern = inferListingPattern(home.href, sameOriginAnchors(page.html, indexUrl));
    if (!pattern) continue;
    out.index_url = indexUrl; out.regex = pattern.regex; out.listings_seen = pattern.keys.length;
    const feedSlug = dealerFeedSlug(home.hostname);
    for (const detailUrl of pattern.urls.slice(0, 2)) {
      const detail = await read(detailUrl, feedSlug);
      if (!detail?.html) continue;
      const key = new RegExp(pattern.regex, "i").exec(detailUrl)?.[1];
      if (!key) continue;
      try {
        const v = parseSchemaOrgVehicle(detail.html, { platform: feedSlug, stock_id: key, url: detailUrl });
        out.outcome = "schema_org_vehicle";
        if (dryRun) return { ...out, feed_slug: feedSlug };
        return await register(db, c, home, out, pattern.regex, feedSlug, `${v.year} ${v.make} ${v.model}`);
      } catch (e) { out.outcome = `detail_${e instanceof Error ? e.message : "unreadable"}`; }
    }
  }
  return out;
}

async function register(db: Db, c: Candidate, home: URL, out: Outcome, regex: string, feedSlug: string, sample: string): Promise<Outcome> {
  const examinedAt = new Date().toISOString();
  const evidence = {
    doc: "supabase/functions/onboard-dealer-feeds (dealer_schema_org probe)",
    seen: `Own-site dealer inventory at ${out.index_url}; ${out.listings_seen} listing links share ${regex}; a detail page carries schema.org vehicle markup (${sample}).`,
    examined: out.examined, extractor: SCHEMA_ORG_DEALER_PARSER, examined_at: examinedAt.slice(0, 10),
    listing_rule: "Own detail pages matching the feed pattern; publisher claims; currency and event time unknown unless explicit.",
  };
  // The organization's own source row when one is linked, else one keyed by its host.
  let slug = c.source_slug;
  if (!slug) {
    slug = dealerSourceSlug(home.hostname);
    const existing = await db.from("observation_sources").select("id,business_id,base_url").eq("slug", slug).maybeSingle();
    if (existing.error) return { ...out, outcome: "source_read_failed" };
    if (existing.data && existing.data.business_id && existing.data.business_id !== c.organization_id) return { ...out, outcome: "source_slug_taken" };
    if (!existing.data) {
      const ins = await db.from("observation_sources").insert({
        slug, display_name: c.business_name, category: "dealer", base_url: home.origin, business_id: c.organization_id,
        supported_observations: ["listing"], base_trust_score: 0.6, tier: 3, species: "dealer", species_set: ["dealer"], species_evidence: evidence,
        notes: `Registered by onboard-dealer-feeds ${examinedAt.slice(0, 10)}.`,
      });
      if (ins.error) return { ...out, outcome: `source_insert_failed: ${ins.error.message.slice(0, 120)}` };
    }
  }
  const src = await db.from("observation_sources").select("id,species,supported_observations").eq("slug", slug).maybeSingle();
  if (src.error || !src.data) return { ...out, outcome: "source_unavailable" };
  // An existing source keeps its species; one with none takes the probe's evidence. Listing support is added, never removed.
  const patch: Record<string, unknown> = {};
  if (!src.data.species) Object.assign(patch, { species: "dealer", species_set: ["dealer"], species_evidence: evidence });
  if (!(src.data.supported_observations ?? []).includes("listing")) patch.supported_observations = [...(src.data.supported_observations ?? []), "listing"];
  if (src.data.species && src.data.species !== "dealer") return { ...out, outcome: `source_species_${src.data.species}` };
  if (Object.keys(patch).length) {
    const upd = await db.from("observation_sources").update(patch).eq("id", src.data.id);
    if (upd.error) return { ...out, outcome: "source_update_failed" };
  }
  const feed = await db.from("listing_feeds").insert({
    source_slug: feedSlug, display_name: c.business_name, feed_url: out.index_url, feed_type: "html",
    enabled: true, poll_interval_minutes: 1440,
    search_criteria: { fetch_strategy: SCHEMA_ORG_DEALER_STRATEGY, host: home.hostname, listing_url_regex: regex,
      observation_source_slug: slug, event_name: c.business_name, organization_id: c.organization_id, onboarded_at: examinedAt },
  });
  if (feed.error) return { ...out, outcome: feed.error.code === "23505" ? "feed_exists" : `feed_insert_failed: ${feed.error.message.slice(0, 120)}` };
  return { ...out, outcome: "registered", feed_slug: feedSlug };
}

Deno.serve(async (req) => {
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  const body = await req.json().catch(() => ({}));
  const limit = Math.max(1, Math.min(25, Number(body.limit) || 8));
  const dryRun = body.dry_run === true;
  const db = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!, { auth: { persistSession: false } });
  const cands = await db.rpc("dealer_feed_probe_candidates", { p_limit: limit });
  if (cands.error) return Response.json({ error: `candidates: ${cands.error.message}` }, { status: 500 });
  const deadline = Date.now() + 120_000;
  const results: Outcome[] = [];
  for (const c of (cands.data ?? []) as Candidate[]) {
    if (Date.now() > deadline) break;
    const started = new Date().toISOString();
    let r: Outcome;
    try { r = await probe(db, c, dryRun); }
    catch (e) { r = { organization_id: c.organization_id, host: c.website, outcome: `probe_error: ${e instanceof Error ? e.message.slice(0, 120) : "unknown"}` }; }
    results.push(r);
    if (!dryRun) {
      await db.from("extraction_runs").insert({ source: PROBE_SOURCE, status: r.outcome === "registered" ? "completed" : "failed",
        started_at: started, completed_at: new Date().toISOString(), metadata: r });
    }
  }
  const tally = results.reduce((t: Record<string, number>, r) => ({ ...t, [r.outcome]: (t[r.outcome] ?? 0) + 1 }), {});
  return Response.json({ dry_run: dryRun, probed: results.length, tally, results });
});
