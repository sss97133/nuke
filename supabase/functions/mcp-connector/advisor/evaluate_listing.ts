/**
 * evaluate_listing — one-call cited evaluation of a public listing URL.
 * Read-only: fetches the page into this response context; does not write testimony.
 */
import {
  emptyCitation,
  makeEnvelope,
  notRecordedClaim,
  recordedClaim,
  type AdvisorEnvelope,
  type Claim,
  type Citation,
} from "./evidence.ts";
import { fetchListingPage, type FetchedListing } from "./listing_fetch.ts";
import {
  canonicalListingUrl,
  cleanListingUrl,
  detectVariant,
  hardVariantMismatch,
  identityFromListingUrl,
  isLikelyPartsSale,
  isGenerationMismatch,
  isVariantMismatch,
  junkCompReason,
  lowOutlierCut,
  recentSaleSanityGuard,
} from "./variants.ts";
import { allInCost, cohortTrend, type FeeRow, pricePosition } from "./market_position.ts";
import { listingSourceRefusal } from "./public.ts";
import { batLotUrl, type InstantIngestResult, instantIngestBat, type InvokeFunction } from "./instant_ingest.ts";
import { checkStoredBid, type StoredBidCheck } from "./live_bid_refresh.ts";

/** Page-observed subject facts passed to value_asset (mirrors handlers.ts SubjectOverride). */
export interface ValueAssetOverride {
  subjectText?: string | null;
  subjectMileage?: number | null;
  excludeUrls?: string[];
  ownSaleIsSubject?: boolean;
  ignoreDbSubjectAttrs?: boolean;
}

/** Fee-schedule platform key for a listing source. */
function feePlatform(source: string): string | null {
  if (source === "bat") return "bat";
  if (source === "cars_and_bids") return "cars_and_bids";
  if (source === "mecum") return "mecum";
  return null;
}

/** "sold $64,000" / "bid to $67,118, reserve not met" / "current bid $39,993" / "ask $X". */
export function priceLabel(kind: string | null | undefined, price: number | null | undefined, on?: string | null): string | null {
  if (price == null || !Number.isFinite(price)) return null;
  const d = on ? ` on ${on.slice(0, 10)}` : "";
  if (kind === "sold") return `sold ${money(price)}${d}`;
  if (kind === "high_bid_reserve_not_met") return `bid to ${money(price)}${d}, reserve not met (no sale)`;
  if (kind === "current_bid") return `current bid ${money(price)}`;
  if (kind === "ask") return `ask ${money(price)}`;
  return null;
}

/** below / inside / above what similar cars sold for. */
export function bandRelation(price: number, low: number, high: number): "below" | "inside" | "above" {
  return price < low ? "below" : price > high ? "above" : "inside";
}

/** Minimal deps (kept local to avoid circular import with handlers.ts). */
export interface EvaluateDeps {
  // deno-lint-ignore no-explicit-any
  sb: () => any;
  callEdgeApi: (
    endpoint: string,
    path?: string,
    method?: "GET" | "POST",
    body?: Record<string, unknown>,
  ) => Promise<unknown>;
  /**
   * value_asset for a matched Nuke asset. Injected by handlers.ts (no circular import) so
   * evaluate_listing and value_asset return one valuation and one comp set for the same car.
   */
  valueAsset?: (
    assetId: string,
    override?: ValueAssetOverride,
  ) => Promise<{ structuredContent: AdvisorEnvelope; isError?: boolean }>;
  /** Public scope (advisor/public.ts): Bring a Trailer only, no photo analysis, no coverage write, public comps. */
  publicOnly?: boolean;
  /**
   * T6: service-role edge invoker. When present, a BaT lot that is not in Nuke is landed through
   * extract-bat-core inside a ~10 s budget before evaluating; absent (tests, harness) = old queue-only path.
   */
  invokeFunction?: InvokeFunction;
  /** Override the instant-ingest budget (tests). */
  instantIngestBudgetMs?: number;
}

export interface AdvisorToolResult {
  content: Array<{ type: "text"; text: string }>;
  structuredContent: AdvisorEnvelope;
  isError?: boolean;
}

const VISION_PHOTO_CAP = 8;
const VISION_CONCURRENCY = 2;
const VISION_BUDGET_MS = 75_000;

function hostOf(u: string): string {
  try {
    return new URL(u).hostname;
  } catch {
    return "";
  }
}

/** One markdown line describing what T6 did for a miss (null when the lot was already in Nuke). */
function ingestLine(ingest: (InstantIngestResult & { queued?: boolean }) | null): string | null {
  if (!ingest) return null;
  if (ingest.status === "ingested") {
    return `- Not in Nuke before this paste: landed now from the BaT page (${ingest.created ? "new record" : "existing record refreshed"}, ${ingest.ms} ms)`;
  }
  if (ingest.status === "timeout") {
    return `- Not in Nuke yet: instant ingest passed its ${Math.round(ingest.budget_ms / 1000)} s budget; ${ingest.queued ? "queued" : "queue attempted"} for ingest — page facts only`;
  }
  if (ingest.status === "failed") {
    return `- Not in Nuke yet: instant ingest failed (${ingest.error}); ${ingest.queued ? "queued" : "queue attempted"} for ingest — page facts only`;
  }
  return `- Not in Nuke yet: ${ingest.reason}`;
}

function ok(envelope: AdvisorEnvelope, markdown: string): AdvisorToolResult {
  const withMd = { ...envelope, markdown_summary: markdown };
  return {
    content: [
      { type: "text", text: markdown },
      { type: "text", text: JSON.stringify(withMd, null, 2) },
    ],
    structuredContent: withMd as unknown as AdvisorEnvelope,
  };
}

function refused(msg: string, source: string): AdvisorToolResult {
  const envelope = makeEnvelope("evaluate_listing", "vehicle", null, [], {
    error: msg,
    unsupported_source: source,
    supported_sources: ["Bring a Trailer (bringatrailer.com/listing/…)"],
  });
  return {
    content: [{ type: "text", text: msg }],
    structuredContent: envelope,
    isError: true,
  };
}

function err(msg: string): AdvisorToolResult {
  const envelope = makeEnvelope("evaluate_listing", "vehicle", null, [], { error: msg });
  return {
    content: [{ type: "text", text: JSON.stringify(envelope, null, 2) }],
    structuredContent: envelope,
    isError: true,
  };
}

function money(n: number | null | undefined): string {
  if (n == null || !Number.isFinite(n)) return "n/a";
  return `$${Math.round(n).toLocaleString("en-US")}`;
}

function median(nums: number[]): number | null {
  if (!nums.length) return null;
  const s = [...nums].sort((a, b) => a - b);
  const mid = Math.floor(s.length / 2);
  return s.length % 2 ? s[mid]! : (s[mid - 1]! + s[mid]!) / 2;
}

function pct(sorted: number[], p: number): number | null {
  if (!sorted.length) return null;
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1));
  return sorted[idx] ?? null;
}

function citeListing(listing: FetchedListing, eventTime?: string | null): Citation {
  return emptyCitation({
    source_name: listing.source,
    source_url: listing.url,
    observation_id: null,
    event_time: eventTime ?? null,
    ingested_at: listing.fetched_at,
    is_superseded: false,
  });
}

type ClaimTag = "verified" | "unverified" | "contradicted" | "hedge" | "missing";

interface TextClaim {
  text: string;
  tag: ClaimTag;
  reason: string;
  citations: Citation[];
}

interface PhotoAnalysis {
  image_url: string;
  status: "ok" | "degraded" | "error";
  make?: string | null;
  condition_score?: number | null;
  vehicle_zone?: string | null;
  damage_flags?: string[];
  modification_flags?: string[];
  photo_quality?: number | string | null;
  warning_lights?: string[];
  notes?: string[];
  source?: string | null;
  error?: string | null;
  ms?: number | null;
}

interface CompRow {
  asset_id: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  body: string | null;
  transmission: string | null;
  mileage: number | null;
  sale_price: number | null;
  sold_date: string | null;
  listing_url: string | null;
  platform: string | null;
  result_type: "sold" | "no_sale_high_bid" | "ask";
  tier: "original" | "modified_or_conversion" | "other";
  citation: Citation;
}

function detectModFlags(text: string): string[] {
  const flags: string[] = [];
  const t = text.toLowerCase();
  // Generation "993" alone is not a conversion — only body-swap / restyle language.
  if (/993\s*(body|styling|look|update|panel)/.test(t) || /updated with all steel 993/.test(t)) {
    flags.push("993_body_conversion");
  }
  if (/widebody|wide body|turbo look|slantnose/.test(t)) flags.push("body_conversion");
  if (/\bproject\b/.test(t) && !/\bturbo\b/.test(t)) flags.push("project");
  if (/restomod|restomodded/.test(t)) flags.push("restomod");
  return flags;
}

function classifyTier(text: string, mods: string[]): "original" | "modified_or_conversion" {
  if (mods.length) return "modified_or_conversion";
  // Do NOT treat generation codes (993, 964, 996…) as conversions.
  if (/993\s*(body|styling|look|update|panel)|updated with all steel 993/i.test(text)) {
    return "modified_or_conversion";
  }
  if (/widebody|restomod|\bproject\b/i.test(text) && !/\bturbo\b/i.test(text)) {
    return "modified_or_conversion";
  }
  return "original";
}

function subjectBlob(listing: FetchedListing): string {
  return `${listing.title || ""} ${listing.description || ""} ${listing.model || ""} ${listing.make || ""} ${listing.url || ""}`;
}

function bodyBucket(s: string | null): string | null {
  if (!s) return null;
  const t = s.toLowerCase();
  if (/cabrio|convertible|cab\b/.test(t)) return "cabriolet";
  if (/targa/.test(t)) return "targa";
  if (/coupe|coupé/.test(t)) return "coupe";
  return t;
}

function transBucket(s: string | null): string | null {
  if (!s) return null;
  const t = s.toLowerCase();
  if (/g50/.test(t)) return "g50";
  if (/915/.test(t)) return "915";
  if (/tiptronic|pdk|automatic|auto\b/.test(t)) return "automatic";
  if (/manual|5[\s-]?speed|4[\s-]?speed/.test(t)) return "manual";
  return t;
}

function deconstructDescription(
  listing: FetchedListing,
  photos: PhotoAnalysis[],
  listingCit: Citation,
): { claims: TextClaim[]; hedges: string[]; missing: string[] } {
  const text = `${listing.title || ""}. ${listing.description || ""}`;
  const sentences = text
    .split(/(?<=[.!?])\s+|\n+/)
    .map((s) => s.trim())
    .filter((s) => s.length > 12 && s.length < 400)
    .slice(0, 40);

  const allDamage = photos.flatMap((p) => p.damage_flags || []);
  const allMods = photos.flatMap((p) => p.modification_flags || []);
  const warningLights = photos.flatMap((p) => p.warning_lights || []);
  const hasRust = allDamage.some((d) => /rust|corrosion|oxide/i.test(d)) ||
    photos.some((p) => (p.notes || []).some((n) => /rust/i.test(n)));
  const hasWarn = warningLights.length > 0 ||
    photos.some((p) => (p.notes || []).some((n) => /warning|oil.?pressure|charge|battery|alt/i.test(n)));

  const claims: TextClaim[] = [];
  const hedges: string[] = [];
  const missing: string[] = [];

  for (const s of sentences) {
    const lower = s.toLowerCase();
    if (/nicely|super|tight|strong|bullet.?proof|classic low/i.test(s)) {
      hedges.push(s);
    }

    let tag: ClaimTag = "unverified";
    let reason = "Seller claim; no independent Nuke observation confirms it in this evaluation.";

    if (/no rust|rust.?free|stored indoors,?\s*no rust/i.test(s)) {
      if (hasRust) {
        tag = "contradicted";
        reason = "Photos show rust/corrosion indicators while the text claims no rust.";
      } else if (photos.some((p) => p.status === "ok")) {
        tag = "unverified";
        reason = "Photos analyzed but rust not confirmed absent on all surfaces (esp. underbody).";
      } else {
        tag = "unverified";
        reason =
          "Seller claims no rust; vision was unavailable — treat as unverified and inspect engine bay / floors in person.";
      }
    } else if (/clean (carfax|title)/i.test(s)) {
      tag = "unverified";
      reason = "Title/Carfax not independently verified in this read-only evaluation.";
    } else if (/\b\d{1,3}(?:,\d{3})+\s*(?:miles|mi)\b|\b\d{2,3}k\s*(?:miles|mi)\b|odometer/i.test(s)) {
      tag = "unverified";
      reason = "Mileage is seller-stated; cluster/clock evidence not checked in this pass.";
    } else if (/993/.test(s)) {
      tag = "verified";
      reason = "Seller discloses 993 body/styling update — treated as a conversion, not original coachwork.";
    } else if (/g50/i.test(s)) {
      tag = /5[\s-]?speed|manual|g50/i.test(`${listing.transmission || ""} ${text}`)
        ? "verified"
        : "unverified";
      reason = tag === "verified"
        ? "Listing attributes and text consistently state G50 / 5-speed manual."
        : "G50 claimed in prose without a structured transmission attribute.";
    } else if (/project/i.test(s)) {
      tag = "hedge";
      reason = "Seller labels the car a project — expect unfinished work and buyer risk.";
      hedges.push(s);
    } else if (/runs strong|driving|bullet.?proof/i.test(s)) {
      if (hasWarn) {
        tag = "contradicted";
        reason = "Dashboard/photo cues suggest warning lights while text claims strong running.";
      } else {
        tag = "unverified";
        reason = "Running condition not independently instrumented.";
      }
    }

    claims.push({ text: s, tag, reason, citations: [listingCit] });
  }

  if (hasRust) {
    claims.push({
      text: "Photo analysis: rust / corrosion indicators present",
      tag: "verified",
      reason: "Derived from vision damage_flags / notes on listing photos.",
      citations: photos.filter((p) => p.status === "ok").slice(0, 3).map((p) =>
        emptyCitation({
          source_name: "nuke-vision",
          source_url: p.image_url,
          observation_id: null,
          event_time: null,
          ingested_at: listing.fetched_at,
          is_superseded: false,
        })
      ),
    });
  }
  if (hasWarn) {
    claims.push({
      text: `Photo analysis: warning lights / cluster cues (${[...new Set(warningLights)].join(", ") || "see notes"})`,
      tag: "verified",
      reason: "Derived from vision notes on dash/engine photos.",
      citations: photos.filter((p) => (p.warning_lights || []).length || (p.notes || []).length).slice(0, 3)
        .map((p) =>
          emptyCitation({
            source_name: "nuke-vision",
            source_url: p.image_url,
            observation_id: null,
            event_time: null,
            ingested_at: listing.fetched_at,
            is_superseded: false,
          })
        ),
    });
  }
  if (allMods.length) {
    claims.push({
      text: `Photo analysis: modification cues (${[...new Set(allMods)].join(", ")})`,
      tag: "verified",
      reason: "Vision modification_flags on listing photos.",
      citations: [listingCit],
    });
  }

  if (!listing.mileage) missing.push("Independent odometer reading");
  if (!listing.transmission) missing.push("Confirmed transmission type from data plate / photos");
  if (!/vin|chassis/i.test(text)) missing.push("VIN / chassis number");
  if (!/service|records|receipts/i.test(text)) missing.push("Service records");
  if (!/underbody|lift|inspection/i.test(text)) missing.push("Underbody inspection");

  return { claims, hedges: [...new Set(hedges)].slice(0, 12), missing };
}

async function analyzePhotos(
  deps: EvaluateDeps,
  urls: string[],
): Promise<PhotoAnalysis[]> {
  const selected = urls.slice(0, VISION_PHOTO_CAP);
  const out: PhotoAnalysis[] = [];
  const t0 = Date.now();
  let i = 0;
  let visionDown = false;
  async function one(image_url: string): Promise<PhotoAnalysis> {
    if (visionDown) {
      return {
        image_url,
        status: "degraded",
        source: "unavailable",
        notes: ["Vision sidecar unavailable — skipped after first failure"],
        error: "short_circuit",
      };
    }
    try {
      let data: Record<string, unknown>;
      try {
        data = await deps.callEdgeApi("vision", "/analyze", "POST", {
          image_url,
          include_comps: false,
        }) as Record<string, unknown>;
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        // 503 / unavailable still returns a JSON body in the error string — treat as degraded.
        if (/503|unavailable|vision/i.test(msg)) {
          visionDown = true;
          return {
            image_url,
            status: "degraded",
            source: "unavailable",
            error: msg.slice(0, 240),
            notes: ["Vision sidecar unavailable — photo evidence pending"],
          };
        }
        throw e;
      }
      if (data.source === "unavailable" || data.status === "vision_degraded") {
        visionDown = true;
        return {
          image_url,
          status: "degraded",
          source: String(data.source || "unavailable"),
          error: String(data.error || "vision_degraded"),
          notes: ["Vision sidecar unavailable — photo evidence pending"],
        };
      }
      const damage = Array.isArray(data.damage_flags) ? data.damage_flags.map(String) : [];
      const mods = Array.isArray(data.modification_flags)
        ? data.modification_flags.map(String)
        : [];
      const notes: string[] = [];
      const warning_lights: string[] = [];
      // Heuristic enrichment from flag strings
      for (const d of damage) {
        if (/rust|corrosion/i.test(d)) notes.push(`rust:${d}`);
        if (/crack|dent|scratch|paint/i.test(d)) notes.push(`defect:${d}`);
      }
      const zone = data.vehicle_zone != null ? String(data.vehicle_zone) : null;
      if (zone && /dash|cluster|interior_front|gauge/i.test(zone)) {
        for (const d of damage) {
          if (/warn|light|oil|charge|battery|alt|brake/i.test(d)) warning_lights.push(d);
        }
      }
      // Some analyzers put narrative in caption / labels
      const caption = data.caption || data.summary || data.primary_label;
      if (typeof caption === "string") {
        if (/oil.?pressure/i.test(caption)) warning_lights.push("oil_pressure");
        if (/charge|alternator|battery.?light/i.test(caption)) warning_lights.push("charge");
        if (/rust/i.test(caption)) notes.push("rust:caption");
      }
      return {
        image_url,
        status: "ok",
        make: data.make != null ? String(data.make) : null,
        condition_score: typeof data.condition_score === "number" ? data.condition_score : null,
        vehicle_zone: zone,
        damage_flags: damage,
        modification_flags: mods,
        photo_quality: (data.photo_quality as number | string | null) ?? null,
        warning_lights: [...new Set(warning_lights)],
        notes,
        source: data.source != null ? String(data.source) : "yono",
        ms: typeof data.ms === "number" ? data.ms : null,
      };
    } catch (e) {
      return {
        image_url,
        status: "error",
        error: e instanceof Error ? e.message : String(e),
      };
    }
  }

  while (i < selected.length && Date.now() - t0 < VISION_BUDGET_MS) {
    const batch = selected.slice(i, i + VISION_CONCURRENCY);
    i += batch.length;
    const part = await Promise.all(batch.map(one));
    out.push(...part);
  }
  for (; i < selected.length; i++) {
    out.push({
      image_url: selected[i]!,
      status: "degraded",
      notes: ["Skipped — vision time budget exhausted"],
      error: "budget",
    });
  }
  return out;
}

/** Wait before asking the comparable-sales query again after an error. */
const COMPS_SAME_QUERY_RETRY_MS = 400;

async function loadCompsForListing(
  deps: EvaluateDeps,
  listing: FetchedListing,
): Promise<{ comps: CompRow[]; excluded: Record<string, number> }> {
  const sb = deps.sb();
  // Never invent a cohort — unknown identity returns empty comps.
  if (!listing.make || !listing.year) {
    return {
      comps: [],
      excluded: { unknown_identity: 1, turbo: 0, duplicate: 0, no_price: 0, variant: 0, parts: 0 },
    };
  }
  const make = listing.make;
  const modelCore = (listing.model || "")
    .replace(/\s+cabriolet|\s+convertible|\s+coupe|\s+targa/gi, "")
    .replace(/\s+turbo(\s*s)?/gi, "")
    .trim() || "911";
  const year = listing.year;
  const yearMin = year - 3;
  const yearMax = year + 2;
  const subjectVariant = detectVariant(subjectBlob(listing));
  const subjectIdText = `${listing.title || ""} ${listing.model || ""} ${listing.url || ""}`;

  let rpcRows: unknown = null;
  let rpcErr: { message?: string } | null = null;
  // An error here is nearly always the query's own 10 s limit on a cold read. Ask the same question once more, its pages
  // are then in memory; the wider questions below cost more and are for a model that matched nothing.
  for (const waitMs of [0, COMPS_SAME_QUERY_RETRY_MS]) {
    if (waitMs > 0) await new Promise((r) => setTimeout(r, waitMs));
    const res = await sb.rpc("get_comps_combined", {
      p_basis: "hammer",
      p_make: make,
      p_model: modelCore,
      p_year_min: yearMin,
      p_year_max: yearMax,
      p_min_price: null,
      p_max_price: null,
      p_exclude_vehicle_id: null,
      p_limit: 80,
    });
    rpcRows = res.data;
    rpcErr = res.error;
    if (!rpcErr) break;
  }
  // A full title model ("Mustang Shelby GT350 Track Package") can match nothing: retry on the model
  // family; the variant and junk filters below keep the cohort honest.
  const family = modelCore.split(/\s+/)[0] || "";
  if ((rpcErr || !Array.isArray(rpcRows) || !(rpcRows as unknown[]).length) && family && family !== modelCore) {
    const res = await sb.rpc("get_comps_combined", {
      p_basis: "hammer",
      p_make: make,
      p_model: family,
      p_year_min: yearMin,
      p_year_max: yearMax,
      p_min_price: null,
      p_max_price: null,
      p_exclude_vehicle_id: null,
      p_limit: 80,
    });
    rpcRows = res.data;
    rpcErr = res.error;
  }
  if (rpcErr || !Array.isArray(rpcRows) || !(rpcRows as unknown[]).length) {
    // Fallback: broader model null + edge comps API
    const res2 = await sb.rpc("get_comps_combined", {
      p_basis: "hammer",
      p_make: make,
      p_model: null,
      p_year_min: yearMin,
      p_year_max: yearMax,
      p_min_price: null,
      p_max_price: null,
      p_exclude_vehicle_id: null,
      p_limit: 80,
    });
    if (Array.isArray(res2.data) && res2.data.length) {
      rpcRows = (res2.data as Record<string, unknown>[]).filter((r) =>
        String(r.mdl || "").toLowerCase().includes(modelCore.toLowerCase())
      );
    } else {
      try {
        const raw = await deps.callEdgeApi("comps", "", "POST", {
          make,
          model: modelCore,
          year,
          year_range: 3,
          limit: 80,
        }) as Record<string, unknown>;
        rpcRows = (Array.isArray(raw.data) ? raw.data : []).map((c: Record<string, unknown>) => ({
          vehicle_id: c.vehicle_id,
          yr: c.year,
          mk: c.make,
          mdl: c.model,
          sale_price: c.sale_price,
          listing_url: c.listing_url,
          platform: c.platform,
          sold_date: c.sold_date,
          miles: c.mileage,
        }));
      } catch {
        rpcRows = [];
      }
    }
  }

  const rows = (Array.isArray(rpcRows) ? rpcRows : []) as Record<string, unknown>[];
  const ids = rows.map((r) => String(r.vehicle_id || "")).filter(Boolean);
  const { data: vehRows } = ids.length
    ? await sb
      .from("vehicles")
      .select(
        "id, year, make, model, trim, body_style, transmission, mileage, listing_url, listing_title, sale_status, asking_price, is_for_sale, canonical_platform",
      )
      .in("id", ids)
    : { data: [] };
  const byId = new Map<string, Record<string, unknown>>(
    (vehRows || []).map((v: Record<string, unknown>) => [String(v.id), v]),
  );
  // Public scope: vehRows holds public vehicles only; a comp on any other vehicle is not shown to a visitor.
  const visibleRows = deps.publicOnly
    ? rows.filter((r) => !r.vehicle_id || byId.has(String(r.vehicle_id)))
    : rows;

  const { data: facts } = ids.length
    ? await sb.rpc("vehicle_price_facts", { p_vehicle_ids: ids })
    : { data: [] };
  const factMap = new Map<string, Record<string, unknown>>(
    (facts || []).map((f: Record<string, unknown>) => [String(f.vehicle_id), f]),
  );

  const excluded: Record<string, number> = {
    turbo: 0,
    duplicate: 0,
    no_price: 0,
    variant: 0,
    generation: 0,
    parts: 0,
    hard_variant_mismatch: 0,
    junk_title: 0,
    url_year_mismatch: 0,
    low_price_outlier: 0,
  };
  const seenUrl = new Set<string>();
  const seenPriceDate = new Set<string>();
  const comps: CompRow[] = [];
  const subjectCanon = canonicalListingUrl(listing.url);

  for (const r of visibleRows) {
    const id = r.vehicle_id ? String(r.vehicle_id) : null;
    const v = id ? byId.get(id) : null;
    const fact = id ? factMap.get(id) : null;
    const model = String(v?.model ?? r.mdl ?? "");
    const title = String(v?.listing_title ?? "");
    const rawUrl = cleanListingUrl(
      String(r.listing_url || v?.listing_url || fact?.source_url || ""),
    );
    const candBlob = `${model} ${title} ${rawUrl || ""}`;
    const candVariant = detectVariant(candBlob);
    // Never exclude the subject's own variant (e.g. Turbo comps for a Turbo subject).
    if (isVariantMismatch(subjectVariant, candVariant)) {
      if (candVariant === "turbo" || candVariant === "turbo_s") excluded.turbo++;
      else excluded.variant++;
      continue;
    }
    // T3: RS / GT2 / Turbo S / Weissach / Clubsport / Speedster / Cup must match exactly.
    if (hardVariantMismatch(subjectIdText, candBlob).length) {
      excluded.hard_variant_mismatch++;
      continue;
    }
    const junk = junkCompReason({
      title,
      url: rawUrl,
      model,
      rowYear: (v?.year as number) ?? (r.yr as number) ?? null,
      subjectText: subjectIdText,
    });
    if (junk) {
      if (junk === "url_year_mismatch") excluded.url_year_mismatch++;
      else excluded.junk_title++;
      continue;
    }
    // Same variant, different generation (e.g. 964 Turbo 3.6 comps for a 993 Turbo).
    if (
      isGenerationMismatch(
        { make: listing.make, model: listing.model, year: listing.year, text: subjectBlob(listing) },
        { make: (v?.make as string) ?? (r.mk as string) ?? null, model, year: (v?.year as number) ?? (r.yr as number) ?? null, text: candBlob },
      )
    ) {
      excluded.generation++;
      continue;
    }
    const canon = canonicalListingUrl(rawUrl);
    if (canon && seenUrl.has(canon)) {
      excluded.duplicate++;
      continue;
    }
    // Never treat the subject listing URL as its own sold comp.
    if (
      canon && subjectCanon &&
      (canon === subjectCanon || canon.includes(subjectCanon.slice(-24)) ||
        subjectCanon.includes(canon.slice(-24)))
    ) {
      excluded.duplicate++;
      continue;
    }
    if (canon) seenUrl.add(canon);

    let result_type: CompRow["result_type"] = "sold";
    const kind = fact?.price_kind != null ? String(fact.price_kind) : null;
    const basis = fact?.sold_basis != null ? String(fact.sold_basis) : null;
    let price = fact?.sold_amount != null
      ? Number(fact.sold_amount)
      : r.sale_price != null
      ? Number(r.sale_price)
      : null;
    if (kind === "ask" || (!basis && (v?.is_for_sale === true || /jamesedition|classiccars|motorious|collectingcars/i.test(rawUrl || "")))) {
      result_type = "ask";
      price = fact?.ask_amount != null
        ? Number(fact.ask_amount)
        : v?.asking_price != null
        ? Number(v.asking_price)
        : price;
    } else if (kind === "bid" || /not_sold|unsold|bid_to/i.test(String(v?.sale_status || ""))) {
      result_type = "no_sale_high_bid";
      price = fact?.bid_amount != null ? Number(fact.bid_amount) : price;
    } else if (!basis && kind !== "sold") {
      // keep as sold only with basis; otherwise treat cautiously as ask if still for sale
      if (v?.is_for_sale) {
        result_type = "ask";
      } else if (!price) {
        excluded.no_price++;
        continue;
      }
    }
    if (price == null || !(price > 0)) {
      excluded.no_price++;
      continue;
    }

    const soldDate = fact?.sold_on
      ? String(fact.sold_on)
      : r.sold_date
      ? String(r.sold_date)
      : null;
    // Cross-platform duplicate: same hammer + same day.
    const priceDateKey = soldDate && price
      ? `${Math.round(price)}|${soldDate.slice(0, 10)}`
      : "";
    if (priceDateKey && seenPriceDate.has(priceDateKey)) {
      excluded.duplicate++;
      continue;
    }
    if (priceDateKey) seenPriceDate.add(priceDateKey);

    const parts = isLikelyPartsSale({
      title,
      url: rawUrl,
      model,
      sale_price: price,
      year: (v?.year as number) ?? (r.yr as number) ?? null,
    });
    if (parts.parts) {
      excluded.parts++;
      continue;
    }

    const blob = `${model} ${title} ${rawUrl || ""}`;
    const tier = classifyTier(blob, detectModFlags(blob));

    comps.push({
      asset_id: id,
      year: (v?.year as number) ?? (r.yr as number) ?? null,
      make: (v?.make as string) ?? (r.mk as string) ?? null,
      model,
      body: bodyBucket((v?.body_style as string) || model || title),
      transmission: transBucket((v?.transmission as string) || null) ||
        (v?.transmission as string) ||
        null,
      mileage: typeof v?.mileage === "number" ? v.mileage as number : null,
      sale_price: price,
      sold_date: soldDate,
      listing_url: rawUrl,
      platform: (r.platform as string) || (v?.canonical_platform as string) || null,
      result_type,
      tier,
      citation: emptyCitation({
        source_name: (r.platform as string) || (v?.canonical_platform as string) || "comp",
        source_url: rawUrl,
        observation_id: null,
        event_time: soldDate,
        ingested_at: null,
        is_superseded: false,
      }),
    });
  }

  // T3: a "sale" under 25% of the cohort median is a parts lot or a no-sale mislabeled as sold.
  const cut = lowOutlierCut(comps.filter((c) => c.result_type === "sold"), (c) => c.sale_price);
  const drop = new Set(cut.dropped);
  excluded.low_price_outlier = drop.size;
  return { comps: comps.filter((c) => !drop.has(c)), excluded };
}

function filterSubjectComps(
  comps: CompRow[],
  listing: FetchedListing,
): {
  original_sold: CompRow[];
  conversion_sold: CompRow[];
  asks: CompRow[];
  no_sales: CompRow[];
} {
  const wantBody = bodyBucket(listing.model) || bodyBucket(listing.title);
  const wantTrans = transBucket(listing.transmission);
  const miles = listing.mileage;

  const matchBody = (c: CompRow) => {
    if (!wantBody || !c.body) return true;
    return c.body === wantBody;
  };
  const matchMiles = (c: CompRow) => {
    if (miles == null || c.mileage == null) return true;
    return Math.abs(c.mileage - miles) / Math.max(miles, 1) <= 0.55;
  };
  const matchTrans = (c: CompRow) => {
    if (!wantTrans || !c.transmission) return true;
    if (wantTrans === "g50") return c.transmission === "g50" || c.transmission === "manual";
    return c.transmission === wantTrans || c.transmission === "manual";
  };

  const sold = comps.filter((c) => c.result_type === "sold");
  // Prefer tight filters; if too thin, relax body then miles so n is usable.
  let original_sold = sold.filter((c) =>
    c.tier === "original" && matchBody(c) && matchTrans(c) && matchMiles(c)
  );
  if (original_sold.length < 5) {
    original_sold = sold.filter((c) => c.tier === "original" && matchBody(c));
  }
  if (original_sold.length < 5) {
    original_sold = sold.filter((c) => c.tier === "original");
  }
  if (original_sold.length < 3) {
    original_sold = sold;
  }
  const conversion_sold = sold.filter((c) => c.tier === "modified_or_conversion");
  return {
    original_sold,
    conversion_sold,
    asks: comps.filter((c) => c.result_type === "ask"),
    no_sales: comps.filter((c) => c.result_type === "no_sale_high_bid"),
  };
}

async function localSupply(
  deps: EvaluateDeps,
  listing: FetchedListing,
): Promise<Array<Record<string, unknown>>> {
  const sb = deps.sb();
  const make = listing.make;
  if (!make) return [];
  let q = sb
    .from("vehicles")
    .select(
      "id, year, make, model, asking_price, listing_url, city, state, location, listing_updated_at, listing_posted_at, canonical_platform, is_for_sale",
    )
    .eq("is_for_sale", true)
    .is("deleted_at", null)
    .ilike("make", `%${make}%`)
    .not("asking_price", "is", null)
    .order("listing_updated_at", { ascending: false, nullsFirst: false })
    .limit(25);
  if (listing.model) {
    const core = listing.model.replace(/\s+cabriolet|\s+convertible/gi, "").trim();
    q = q.ilike("model", `%${core}%`);
  }
  if (listing.state) q = q.or(`state.ilike.%${listing.state}%,location.ilike.%${listing.state}%`);
  else if (listing.city) {
    q = q.or(`city.ilike.%${listing.city}%,location.ilike.%${listing.city}%`);
  }
  const { data } = await q;
  const now = Date.now();
  return (data || []).map((v: Record<string, unknown>) => {
    const posted = v.listing_posted_at || v.listing_updated_at;
    const days = posted && typeof posted === "string"
      ? Math.max(0, Math.round((now - Date.parse(posted)) / 86_400_000))
      : null;
    return {
      asset_id: v.id,
      label: [v.year, v.make, v.model].filter(Boolean).join(" "),
      asking_price: v.asking_price,
      days_listed: days,
      location: v.city || v.state || v.location || null,
      listing_url: v.listing_url,
      source: v.canonical_platform,
    };
  });
}

const CONFIDENCE_CAP = 0.6;

function buildVerdict(input: {
  listing: FetchedListing;
  fairLow: number | null;
  fairHigh: number | null;
  confidence: number;
  flags: string[];
  redFlags: string[];
  matchedSale: { amount: number; on: string | null } | null;
}): string {
  const { listing, fairLow, fairHigh, confidence, flags, redFlags, matchedSale } = input;
  const label = [listing.year, listing.make, listing.model].filter(Boolean).join(" ") ||
    "Listing";
  const kind = listing.price_kind ?? (listing.listing_kind === "auction_live" ? "current_bid" : listing.asking_price != null ? "ask" : null);
  const price = listing.price ?? (kind === "current_bid" ? listing.current_bid : listing.asking_price) ?? null;
  const said = priceLabel(kind, price, kind === "sold" || kind === "high_bid_reserve_not_met" ? listing.end_at : null);
  if (fairLow == null || fairHigh == null) {
    return `${label}${said ? `: ${said}` : ""}: value not recorded — identity or comps insufficient.`;
  }
  const parts: string[] = [`${label}: similar cars sold ${money(fairLow)}–${money(fairHigh)} (confidence ${confidence.toFixed(2)})`];
  if (kind === "sold" && price != null) {
    parts.push(`${said} — ${bandRelation(price, fairLow, fairHigh)} what similar cars sold for`);
  } else if (kind === "high_bid_reserve_not_met" && price != null) {
    parts.push(`${said} — high bid ${bandRelation(price, fairLow, fairHigh)} what similar cars sold for`);
  } else if (kind === "current_bid") {
    // A live bid is not an ask: never say "ask below fair band" days before the close.
    const ends = listing.auction_end_at ? `, ends ${listing.auction_end_at.slice(0, 10)}` : "";
    if (price != null && price > 0) {
      parts.push(`auction live, ${said} — ${bandRelation(price, fairLow, fairHigh)} what similar cars sold for so far${ends}`);
    } else if (price === 0) {
      // A just-listed lot shows "Bidding Open" and a $0 price: no bid yet, nothing to compare.
      parts.push(`auction live, no bids yet${ends}`);
    } else {
      parts.push(`auction live${ends}`);
    }
  } else if (kind === "ask" && price != null) {
    if (price > fairHigh * 1.15) parts.push(`${said} — above what similar cars sold for`);
    else if (price < fairLow * 0.9) parts.push(`${said} — below what similar cars sold for`);
    else parts.push(`${said} — inside what similar cars sold for`);
  }
  if (matchedSale) {
    parts.push(`same car previously sold ${money(matchedSale.amount)}${matchedSale.on ? ` on ${matchedSale.on.slice(0, 10)}` : ""}`);
  }
  if (flags.includes("recent_same_asset_sale_dominates")) {
    parts.push("anchored on recent same-asset sale");
  }
  if (redFlags.length) parts.push(`${redFlags.length} red flag(s)`);
  return parts.join(" · ");
}

/** Listing block of the envelope. Existing keys keep their names; T1/T2 fields are added. */
function listingOut(listing: FetchedListing): Record<string, unknown> {
  return {
    url: listing.url,
    title: listing.title,
    // `ask` is an asking price only; a sale or bid is never reported here (see price_kind / price).
    ask: listing.asking_price,
    listing_kind: listing.listing_kind ?? null,
    current_bid: listing.current_bid ?? null,
    auction_end_at: listing.auction_end_at ?? null,
    year: listing.year,
    make: listing.make,
    model: listing.model,
    mileage: listing.mileage,
    transmission: listing.transmission,
    photo_count: listing.photo_urls.length,
    price_kind: listing.price_kind ?? null,
    price: listing.price ?? null,
    price_label: priceLabel(listing.price_kind, listing.price ?? null, listing.end_at ?? null),
    price_basis: listing.price_basis ?? null,
    price_basis_note: listing.price_basis_note ?? null,
    currency: listing.currency,
    sold_price: listing.sold_price ?? null,
    high_bid: listing.high_bid ?? null,
    end_at: listing.end_at ?? null,
    mileage_tmu: listing.mileage_tmu ?? false,
    mileage_km: listing.mileage_km ?? null,
    mileage_text: listing.mileage_text ?? null,
    mileage_source: listing.mileage_source ?? null,
  };
}

function buildMarkdown(input: {
  listing: FetchedListing;
  photos: PhotoAnalysis[];
  claims: TextClaim[];
  missing: string[];
  comps: CompRow[];
  priorSales: Array<Record<string, unknown>>;
  redFlags: string[];
  value: Record<string, unknown>;
  verdict: string;
  latency_ms: number;
  ingest?: string | null;
}): string {
  const { listing, photos, claims, missing, comps, priorSales, redFlags, value, verdict, latency_ms } =
    input;
  const lines: string[] = [];
  lines.push(`# ${verdict}`);
  lines.push("");
  lines.push(`**${listing.title || "Untitled"}**`);
  lines.push(`- URL: ${listing.url}`);
  if (input.ingest) lines.push(input.ingest);
  if (listing.listing_kind === "auction_live") {
    lines.push(
      `- Auction live · current bid ${money(listing.current_bid ?? null)}${
        listing.auction_end_at ? ` · ends ${listing.auction_end_at}` : ""
      } (a bid, not an asking price)`,
    );
  } else if (listing.price_kind === "sold" || listing.price_kind === "high_bid_reserve_not_met") {
    lines.push(
      `- Result: ${priceLabel(listing.price_kind, listing.price ?? null, listing.end_at ?? null)}` +
        `${listing.price_basis === "hammer" ? " (hammer; buyer fee not included)" : ""}`,
    );
  } else if (listing.asking_price != null) {
    lines.push(`- Ask: ${money(listing.asking_price)}${listing.location ? ` · ${listing.location}` : ""}`);
  }
  const ident = [listing.year, listing.make, listing.model].filter(Boolean).join(" ");
  if (ident) {
    lines.push(
      `- Identity: ${ident}${
        listing.mileage != null ? ` · ${listing.mileage.toLocaleString()} mi${listing.mileage_tmu ? " (TMU)" : ""}` : ""
      }${listing.transmission ? ` · ${listing.transmission}` : ""}`,
    );
  }
  lines.push(`- Fetched: ${listing.fetched_at} (HTTP ${listing.http_status}) · ${latency_ms}ms`);
  lines.push("");
  lines.push(`## Value`);
  lines.push(
    `- Range: ${money(value.fair_low as number)} – ${money(value.fair_high as number)} · confidence ${value.confidence}`,
  );
  if (value.basis) lines.push(`- Basis: ${value.basis}`);
  const allIn = value.all_in as Record<string, unknown> | undefined;
  if (allIn?.status === "recorded") lines.push(`- All-in: ${money(allIn.total as number)} — ${allIn.label}`);
  const pos = value.position as Record<string, unknown> | undefined;
  if (pos?.status === "recorded") lines.push(`- Position: ${pos.percentile}th percentile — ${pos.note}`);
  const tr = value.trend as Record<string, unknown> | undefined;
  if (tr?.status === "recorded") {
    const r = tr.window_recent as Record<string, unknown>;
    const p = tr.window_prior as Record<string, unknown>;
    lines.push(`- Trend: ${tr.direction} ${tr.change_pct}% (median ${money(r.median as number)}, n=${r.n} vs ${money(p.median as number)}, n=${p.n})`);
  }
  if (priorSales.length) {
    lines.push("");
    lines.push(`## Prior sales / relists (same car)`);
    for (const p of priorSales.slice(0, 8)) {
      lines.push(
        `- ${p.event_date || "date n/a"} · ${p.event_type || "event"} · ${
          money(p.sale_price as number)
        } · ${p.source_url || p.source_name || ""}`,
      );
    }
  }
  if (comps.length) {
    lines.push("");
    lines.push(`## Top comps`);
    for (const c of comps.slice(0, 8)) {
      lines.push(
        `- ${[c.year, c.make, c.model].filter(Boolean).join(" ")} · ${money(c.sale_price)} · ${
          c.sold_date || "date n/a"
        } · ${c.listing_url || ""}`,
      );
    }
  }
  if (redFlags.length) {
    lines.push("");
    lines.push(`## Red flags`);
    for (const f of redFlags) lines.push(`- ${f}`);
  }
  const rust = photos.filter((p) =>
    (p.damage_flags || []).some((d) => /rust/i.test(d)) || (p.notes || []).some((n) => /rust/i.test(n))
  );
  if (photos.length || claims.length || missing.length || rust.length) {
    lines.push("");
    lines.push(`## Evidence notes`);
    if (photos.length) {
      lines.push(
        `- Photos: ${photos.filter((p) => p.status === "ok").length} analyzed / ${listing.photo_urls.length} found`,
      );
    }
    if (rust.length) lines.push(`- Rust cues on ${rust.length} photo(s)`);
    for (const tag of ["contradicted", "verified"] as ClaimTag[]) {
      for (const c of claims.filter((x) => x.tag === tag).slice(0, 4)) {
        lines.push(`- (${tag}) ${c.text.slice(0, 140)}`);
      }
    }
    for (const m of missing.slice(0, 6)) lines.push(`- missing: ${m}`);
  }
  return lines.join("\n");
}

export async function handleEvaluateListing(
  deps: EvaluateDeps,
  args: Record<string, unknown>,
): Promise<AdvisorToolResult> {
  const t0 = Date.now();
  const url = String(args.url || args.listing_url || "").trim();
  if (!url || !/^https?:\/\//i.test(url)) {
    return err("url is required (https listing URL)");
  }
  // Bring a Trailer only for now: Cars & Bids and Mecum answers are wrong today (JS-shell page, 45-90 s reads), so
  // they are refused for everyone; a public caller may fetch only a bringatrailer.com listing page.
  const refusal = listingSourceRefusal(url, deps.publicOnly === true);
  if (refusal) return refused(refusal.message, refusal.source);

  let listing: FetchedListing;
  try {
    listing = await fetchListingPage(url);
  } catch (e) {
    return err(`Failed to fetch listing: ${e instanceof Error ? e.message : String(e)}`);
  }
  if (listing.blocked_reason) {
    return err(
      `Could not read listing: ${listing.blocked_reason}. The page needs a login, so no listing facts were read; ` +
        "paste the listing text or try a public listing URL.",
    );
  }
  if (listing.http_status >= 400 && !listing.title && !listing.description) {
    return err(`Listing fetch returned HTTP ${listing.http_status}`);
  }
  // T6: a BaT lot page that answers 404/410 does not exist publicly (unpublished, removed, or a dead `?p=`
  // shortlink — the Nov 5 coverage-miss row). Nothing to evaluate and nothing to queue.
  if ((listing.http_status === 404 || listing.http_status === 410) && /(^|\.)bringatrailer\.com$/i.test(hostOf(listing.url || url))) {
    return err(
      `Bring a Trailer answered HTTP ${listing.http_status} for this URL: the lot is not public (unpublished or removed), ` +
        "so there is nothing to evaluate and it was not queued for ingest.",
    );
  }

  const listingCit = citeListing(listing);
  const resultCit = citeListing(listing, listing.end_at ?? null);
  const claimsOut: Claim[] = [];
  claimsOut.push(
    recordedClaim("asking_price", listing.asking_price, {
      confidence: listing.asking_price != null ? 0.9 : null,
      confidence_basis: "source_trust",
      citations: [listingCit],
      note: listing.price_kind && listing.price_kind !== "ask"
        ? `No asking price: the page price is a ${listing.price_kind.replace(/_/g, " ")}, not an ask`
        : "Seller ask from listing page (not a sale)",
    }),
  );
  // T1: a closed auction's price is a sale (or a no-sale high bid), labeled by basis — never an ask.
  if (listing.price_kind === "sold") {
    claimsOut.push(
      recordedClaim("sold_price", listing.sold_price ?? listing.price ?? null, {
        confidence: 0.95,
        confidence_basis: "source_trust",
        citations: [resultCit],
        note: `${listing.price_basis === "hammer" ? "Winning bid (hammer); the buyer fee is on top" : "Published sale price"}` +
          `${listing.currency ? ` · ${listing.currency}` : ""}${listing.price_basis_note && listing.price_basis !== "hammer" ? ` · ${listing.price_basis_note}` : ""}`,
      }),
    );
  } else if (listing.price_kind === "high_bid_reserve_not_met") {
    claimsOut.push(
      recordedClaim("high_bid", listing.high_bid ?? listing.price ?? null, {
        confidence: 0.95,
        confidence_basis: "source_trust",
        citations: [resultCit],
        note: "High bid; reserve not met, so the car did not sell — not a sale price",
      }),
    );
  }
  if (listing.listing_kind === "auction_live") {
    claimsOut.push(
      recordedClaim("current_bid", listing.current_bid ?? null, {
        confidence: listing.current_bid != null ? 0.9 : null,
        confidence_basis: "source_trust",
        citations: [listingCit],
        note: `Live auction high bid${
          listing.auction_end_at ? ` (ends ${listing.auction_end_at})` : ""
        } — not an asking price or a sale`,
      }),
    );
  }
  claimsOut.push(
    recordedClaim("year", listing.year, {
      confidence: 0.8,
      confidence_basis: "source_trust",
      citations: [listingCit],
    }),
  );
  claimsOut.push(
    recordedClaim("make", listing.make, {
      confidence: 0.85,
      confidence_basis: "source_trust",
      citations: [listingCit],
    }),
  );
  claimsOut.push(
    recordedClaim("model", listing.model, {
      confidence: 0.8,
      confidence_basis: "source_trust",
      citations: [listingCit],
    }),
  );
  // T2: the odometer as the page shows it, with TMU (true mileage unknown) when the seller says so.
  claimsOut.push(
    recordedClaim("mileage", listing.mileage, {
      confidence: listing.mileage != null ? (listing.mileage_tmu ? 0.3 : 0.8) : null,
      confidence_basis: "source_trust",
      citations: [listingCit],
      note: listing.mileage_text
        ? `Page: "${listing.mileage_text}"${listing.mileage_tmu ? " — TMU: true mileage unknown, the odometer reading is not the car's real mileage" : ""}`
        : undefined,
    }),
  );

  // Match retained Nuke vehicle if present (read-only) and prefer its identity for comps.
  const sb = deps.sb();
  const slug = url.replace(/\/$/, "");
  const urlId = identityFromListingUrl(url);
  const pathTail = slug.replace(/^https?:\/\//i, "").slice(-48);
  const matchSelect =
    "id, year, make, model, trim, vin, mileage, transmission, body_style, sale_price, listing_url, bat_auction_url, canonical_platform, updated_at";
  const exacts = await Promise.all([
    sb.from("vehicles").select(matchSelect).eq("listing_url", slug).limit(1),
    sb.from("vehicles").select(matchSelect).eq("listing_url", slug + "/").limit(1),
    sb.from("vehicles").select(matchSelect).eq("bat_auction_url", slug).limit(1),
    sb.from("vehicles").select(matchSelect).eq("bat_auction_url", slug + "/").limit(1),
  ]);
  let matchedId: string | null = null;
  let matchedRow: Record<string, unknown> | null = null;
  let matchMethod: string | null = null;
  for (const res of exacts) {
    if (res.data?.[0]?.id) {
      matchMethod = "exact_url";
      matchedId = String(res.data[0].id);
      matchedRow = res.data[0] as Record<string, unknown>;
      break;
    }
  }
  if (!matchedId && urlId.auction_id) {
    const pat = `%/${urlId.auction_id}%`;
    const [a, b] = await Promise.all([
      sb.from("vehicles").select(matchSelect).ilike("listing_url", pat).limit(3),
      sb.from("vehicles").select(matchSelect).ilike("bat_auction_url", pat).limit(3),
    ]);
    const hit = a.data?.[0] || b.data?.[0];
    if (hit?.id) {
      matchMethod = "auction_id";
      matchedId = String(hit.id);
      matchedRow = hit as Record<string, unknown>;
    }
  }
  if (!matchedId && pathTail.length > 12) {
    const { data: fuzzy } = await sb
      .from("vehicles")
      .select(matchSelect)
      .or(`listing_url.ilike.%${pathTail}%,bat_auction_url.ilike.%${pathTail}%`)
      .limit(3);
    if (fuzzy?.[0]?.id) {
      matchMethod = "path_tail";
      matchedId = String(fuzzy[0].id);
      matchedRow = fuzzy[0] as Record<string, unknown>;
    }
  }
  // T6: a BaT lot that is not in Nuke yet is landed now through the canonical writer (extract-bat-core,
  // service role) inside a ~10 s budget, then evaluated like any matched lot. Only a timeout or a failed
  // write falls through to the queue below. The `?p=<post id>` shortlink resolves to its lot through the
  // page fetch's final URL, so the canonical lot URL is what gets landed or queued.
  let ingest: (InstantIngestResult & { lot_url?: string; queued?: boolean }) | null = null;
  const lotUrl = batLotUrl(listing.url, url);
  if (!matchedId && lotUrl && listing.http_status < 400 && deps.invokeFunction && !deps.publicOnly) {
    ingest = { ...(await instantIngestBat(deps.invokeFunction, lotUrl, { budgetMs: deps.instantIngestBudgetMs })), lot_url: lotUrl };
    if (ingest.status === "ingested") {
      const { data: landed } = await sb.from("vehicles").select(matchSelect).eq("id", ingest.vehicle_id).limit(1);
      if (landed?.[0]?.id) {
        matchMethod = "instant_ingest";
        matchedId = String(landed[0].id);
        matchedRow = landed[0] as Record<string, unknown>;
      } else {
        ingest = { status: "failed", ms: ingest.ms, error: "landed vehicle not readable after ingest", lot_url: lotUrl };
      }
    }
  }
  // Coverage: every listing handed to the advisor should already be in Nuke. Log hit/miss; misses are queued
  // for ingest (an instant ingest logs as a hit with match_method 'instant_ingest', so misses stay countable).
  // Best effort, never blocks the evaluation.
  // A public call writes nothing: no coverage row and no import_queue miss from an anonymous paste.
  if (!deps.publicOnly) {
    try {
      const cov = await sb.rpc("log_listing_coverage", {
        p_tool: "evaluate_listing",
        p_url: !matchedId && lotUrl ? lotUrl : url,
        p_vehicle_id: matchedId,
        p_match_method: matchMethod,
      });
      if (ingest && ingest.status !== "ingested") ingest.queued = Boolean(cov?.data?.queued);
    } catch (_e) { /* coverage logging must not fail the evaluation */ }
  }
  let matchedSale: { amount: number; on: string | null; source_url: string | null } | null = null;
  const subjectCanon = canonicalListingUrl(url);
  const sameListing = (u: unknown) => !!u && canonicalListingUrl(String(u)) === subjectCanon;
  // T2: page-observed fields beat stored ones for this answer; disagreements are flagged, never overwritten.
  const fieldConflicts: Array<Record<string, unknown>> = [];
  const normModel = (m: unknown) => String(m ?? "").toLowerCase().replace(/\s+\d-speed.*$/, "").replace(/[^a-z0-9]+/g, " ").trim();
  if (matchedRow) {
    const dbMiles = matchedRow.mileage != null ? Number(matchedRow.mileage) : null;
    if (listing.mileage != null && dbMiles != null &&
      Math.abs(dbMiles - listing.mileage) > Math.max(1000, 0.1 * listing.mileage)) {
      fieldConflicts.push({
        field: "mileage",
        page_value: listing.mileage,
        page_text: listing.mileage_text ?? null,
        page_tmu: listing.mileage_tmu ?? false,
        stored_value: dbMiles,
        stored_source: `vehicles.mileage (${matchedId})`,
        used: "page_value",
        note: "Page reading used for this answer; the stored value is not overwritten",
      });
    }
    if (listing.model_from_title && matchedRow.model && normModel(matchedRow.model) !== normModel(listing.model_from_title)) {
      fieldConflicts.push({
        field: "model",
        page_value: listing.model_from_title,
        stored_value: matchedRow.model,
        stored_source: `vehicles.model (${matchedId})`,
        used: "page_value",
        note: "Full model from the listing title used for this answer; the stored value is not overwritten",
      });
    }
  }
  if (matchedRow) {
    listing.year = listing.year ?? (matchedRow.year as number | null);
    listing.make = listing.make ?? (matchedRow.make as string | null);
    // Prefer richer specialty model from URL/slug over a thin retained model when both exist.
    if (listing.model_from_title) {
      /* the page title's full model wins (T2) */
    } else if (!listing.model) {
      listing.model = (matchedRow.model as string) ||
        (matchedRow.trim as string) ||
        null;
    } else if (
      matchedRow.model &&
      /turbo/i.test(String(matchedRow.model)) &&
      !/turbo/i.test(listing.model)
    ) {
      listing.model = String(matchedRow.model);
    } else if (
      matchedRow.trim &&
      /turbo/i.test(String(matchedRow.trim)) &&
      !/turbo/i.test(listing.model)
    ) {
      listing.model = `${listing.model} ${matchedRow.trim}`.trim();
    }
    if (!listing.title || /^untitled$/i.test(listing.title)) {
      listing.title = [listing.year, listing.make, listing.model].filter(Boolean).join(" ") ||
        listing.title;
    }
    if (listing.mileage == null && matchedRow.mileage != null) {
      listing.mileage = matchedRow.mileage as number;
      listing.mileage_source = null;
      claimsOut.push(
        recordedClaim("mileage_stored", matchedRow.mileage, {
          confidence: 0.5,
          confidence_basis: "source_trust",
          citations: [emptyCitation({ source_name: "nuke vehicles.mileage", source_url: null })],
          note: "Page shows no odometer; stored Nuke value used",
        }),
      );
    }
    listing.transmission = listing.transmission ?? (matchedRow.transmission as string | null);
    // A live auction's stored price is the running bid, not a sale: never anchor on it.
    if (matchedRow.sale_price != null && listing.listing_kind !== "auction_live") {
      const amount = Number(matchedRow.sale_price);
      matchedSale = {
        amount,
        on: null,
        source_url: (matchedRow.listing_url || matchedRow.bat_auction_url || url) as string,
      };
      // T1: a stored sale price is never relabeled as an ask. When the page showed no price, the
      // stored sale for this same listing is reported as a sale, cited to Nuke.
      if (listing.price_kind == null && sameListing(matchedSale.source_url)) {
        listing.price_kind = "sold";
        listing.price = amount;
        listing.sold_price = amount;
        listing.price_basis = "unknown";
        listing.price_basis_note = "price read from the stored Nuke record (vehicles.sale_price), not the page";
      }
    }
  }
  if (matchedId) {
    const { data: facts } = await sb.rpc("vehicle_price_facts", {
      p_vehicle_ids: [matchedId],
    });
    const fact = Array.isArray(facts) ? facts[0] : null;
    if (fact?.sold_amount != null) {
      matchedSale = {
        amount: Number(fact.sold_amount),
        on: fact.sold_on ? String(fact.sold_on) : null,
        source_url: (fact.source_url as string) || matchedSale?.source_url || url,
      };
    }
  }
  // T1: the listing being judged is not its own prior sale. A stored sale that is this listing (same
  // URL, or a closed/live auction whose stored amount is the page's own price) is the subject.
  let subjectSale: { amount: number; on: string | null; source_url: string | null } | null = null;
  if (matchedSale) {
    const isAuction = listing.listing_kind === "auction_live" || listing.listing_kind === "auction_ended";
    const samePrice = listing.price != null && Math.abs(matchedSale.amount - listing.price) < 1;
    if (sameListing(matchedSale.source_url) || (isAuction && samePrice)) {
      subjectSale = matchedSale;
      matchedSale = null;
    }
  }

  const identityKnown = Boolean(listing.year && listing.make && listing.model);
  // Refresh year/make/model claims after matched-asset / URL fill-in.
  for (const field of ["year", "make", "model"] as const) {
    const idx = claimsOut.findIndex((c) => c.field === field);
    if (idx >= 0) {
      claimsOut[idx] = recordedClaim(field, listing[field], {
        confidence: listing[field] != null ? 0.85 : null,
        confidence_basis: listing[field] != null ? "source_trust" : "none",
        citations: [listingCit],
        note: matchedId && listing[field] != null
          ? "Filled from matched Nuke asset and/or listing URL when page HTML was thin"
          : undefined,
      });
    }
  }

  // Photo analysis runs paid vision compute: never for a public call.
  const photos = deps.publicOnly ? [] : await analyzePhotos(deps, listing.photo_urls);
  const { claims: textClaims, hedges, missing } = deconstructDescription(
    listing,
    photos,
    listingCit,
  );

  if (!identityKnown) {
    const latency_ms = Date.now() - t0;
    claimsOut.push(
      notRecordedClaim("fair_value_low", {
        checked_sources: ["listing_html", "matched_asset", "listing_url"],
        note: "Listing identity (year/make/model) not recorded — refusing to invent a valuation cohort.",
      }),
    );
    claimsOut.push(
      notRecordedClaim("fair_value_high", {
        checked_sources: ["listing_html", "matched_asset", "listing_url"],
      }),
    );
    const redFlags = ["Identity (year/make/model) not recorded from listing HTML or matched asset"];
    const value = {
      low: null,
      high: null,
      confidence: 0.15,
      basis: "identity_not_recorded",
    };
    const verdict = buildVerdict({
      listing,
      fairLow: null,
      fairHigh: null,
      confidence: 0.15,
      flags: [],
      redFlags,
      matchedSale: null,
    });
    const markdown = buildMarkdown({
      listing,
      photos,
      claims: textClaims,
      missing: [...missing, "year/make/model identity"],
      comps: [],
      priorSales: [],
      redFlags,
      value: { fair_low: null, fair_high: null, confidence: 0.15, basis: value.basis },
      verdict,
      latency_ms,
      ingest: ingestLine(ingest),
    });
    return ok(
      makeEnvelope("evaluate_listing", "vehicle", matchedId, claimsOut, {
        verdict,
        value,
        prior_sales: [],
        comps: [],
        red_flags: redFlags,
        matched_asset_id: matchedId,
        listing: listingOut(listing),
        field_conflicts: fieldConflicts,
        ingest,
        latency_ms,
        markdown_summary: markdown,
      }),
      markdown,
    );
  }

  // None of these five reads needs another's answer, so they run together: one after the other they were most of the
  // wait on a first /check. Query builders start only when awaited, which Promise.all does.
  const lotBare = lotUrl ? lotUrl.replace(/\/$/, "") : null;
  const feeSource = feePlatform(listing.source);
  const [{ comps, excluded }, valued, storedLot, priorEvents, feeRead] = await Promise.all([
    loadCompsForListing(deps, listing),
    (async () => {
      if (!matchedId || !deps.valueAsset) return null;
      try {
        return await deps.valueAsset(matchedId, {
          subjectText: `${listing.title || ""} ${listing.model || ""} ${listing.url}`,
          subjectMileage: listing.mileage ?? null,
          excludeUrls: [listing.url, url],
          ownSaleIsSubject: subjectSale != null,
          ignoreDbSubjectAttrs: fieldConflicts.some((c) => c.field === "mileage"),
        });
      } catch {
        return null; // the listing-only comp path below answers instead
      }
    })(),
    matchedId && lotBare && listing.listing_kind === "auction_live" && (listing.current_bid ?? 0) > 0
      ? sb
        .from("auction_events")
        .select("id, high_bid, updated_at, outcome")
        .eq("vehicle_id", matchedId)
        .in("source_url", [lotBare, `${lotBare}/`])
        .is("duplicate_of", null)
        .order("updated_at", { ascending: false })
        .limit(1)
      : null,
    matchedId
      ? sb
        .from("vehicle_events")
        .select(
          "id, event_type, event_status, sold_at, ended_at, started_at, final_price, current_price, starting_price, source_platform, source_url",
        )
        .eq("vehicle_id", matchedId)
        .order("sold_at", { ascending: false, nullsFirst: false })
        .limit(20)
      : null,
    (async () => {
      if (!feeSource) return null;
      try {
        return await sb
          .from("platform_fee_schedule")
          .select("id, platform, role, fee_kind, rate, min_amount, cap_amount, flat_amount, currency, published_price_basis, valid_from, valid_to, source_url, lot_class, sale_type")
          .eq("platform", feeSource)
          .eq("role", "buyer");
      } catch {
        return null; // all-in is additive
      }
    })(),
  ]);
  const buckets = filterSubjectComps(comps, listing);
  const originalPrices = buckets.original_sold.map((c) => c.sale_price!).filter((n) => n > 0);
  const conversionPrices = buckets.conversion_sold.map((c) => c.sale_price!).filter((n) => n > 0);
  const subjectTier = classifyTier(
    subjectBlob(listing),
    detectModFlags(subjectBlob(listing)),
  );

  const primary = subjectTier === "modified_or_conversion"
    ? (conversionPrices.length ? conversionPrices : originalPrices)
    : originalPrices.length
    ? originalPrices
    : conversionPrices;
  const primarySorted = [...primary].sort((a, b) => a - b);
  let n = primarySorted.length;
  const med = median(primarySorted);
  const p25 = pct(primarySorted, 0.25);
  const p75 = pct(primarySorted, 0.75);

  // Conversion subjects: use conversion comps when present; haircut original medians only for true conversions.
  let fair_low: number | null = p25 ?? (med != null ? Math.round(med * 0.9) : null);
  let fair_high: number | null = p75 ?? (med != null ? Math.round(med * 1.05) : null);
  let basis = subjectTier === "modified_or_conversion"
    ? "modified_or_conversion sold comps (with original contrast)"
    : "variant-matched sold comps";
  let confidence = Math.min(0.9, 0.35 + 0.05 * n);

  if (subjectTier === "modified_or_conversion") {
    if (conversionPrices.length >= 2) {
      const cs = [...conversionPrices].filter((p) => p >= 8000).sort((a, b) => a - b);
      fair_low = pct(cs, 0.25) ?? median(cs);
      fair_high = pct(cs, 0.75) ?? median(cs);
    } else if (originalPrices.length >= 5 && med != null) {
      fair_low = Math.round(med * 0.42);
      fair_high = Math.round(med * 0.55);
      basis = "original sold comps haircut for disclosed conversion/project";
    }
  }

  // Same-asset recent sale dominates cohort medians.
  const flags: string[] = [];
  if (matchedSale && matchedSale.amount > 0) {
    const saleOn = matchedSale.on || new Date().toISOString().slice(0, 10);
    const days = matchedSale.on
      ? Math.round((Date.now() - Date.parse(matchedSale.on)) / 86_400_000)
      : 0;
    if (days >= 0 && days <= 90) {
      fair_low = Math.round(matchedSale.amount * 0.92);
      fair_high = Math.round(matchedSale.amount * 1.08);
      confidence = Math.max(confidence, 0.88);
      n = Math.max(n, 1);
      basis = `recent same-asset sale ($${matchedSale.amount.toLocaleString("en-US")} on ${
        saleOn.slice(0, 10)
      })`;
      flags.push("recent_same_asset_sale_dominates");
      claimsOut.push(
        recordedClaim("last_sale_price", matchedSale.amount, {
          confidence: 0.95,
          confidence_basis: "claim_score",
          citations: [
            emptyCitation({
              source_name: listing.source,
              source_url: matchedSale.source_url,
              observation_id: null,
              event_time: matchedSale.on,
              ingested_at: null,
              is_superseded: false,
            }),
          ],
          note: "Observed sale of the matched asset — anchors valuation",
        }),
      );
    }
  }

  const predicted_mid = fair_low != null && fair_high != null
    ? Math.round((fair_low + fair_high) / 2)
    : med;
  const guard = recentSaleSanityGuard({
    estimate: predicted_mid,
    saleAmount: matchedSale?.amount ?? null,
    saleOn: matchedSale?.on ?? null,
  });
  if (guard.triggered && matchedSale) {
    flags.push("valuation_over_3x_off_recent_sale");
    fair_low = Math.round(matchedSale.amount * 0.92);
    fair_high = Math.round(matchedSale.amount * 1.08);
    confidence = Math.min(confidence, 0.25);
    basis = guard.message || basis;
  }

  // Matched asset: value_asset is the single valuation path. Use its band and comp set so the two
  // tools never disagree about the same car (public test: Miata 0 vs 15 comps, 993 Turbo $376k-$831k
  // vs $210k-$332k).
  let sharedComps: CompRow[] | null = null;
  let sharedExcluded: Record<string, number> | null = null;
  let sharedTrend: Record<string, unknown> | null = null;
  if (valued) {
    try {
      const sc = valued.isError ? null : (valued.structuredContent as unknown as Record<string, unknown>);
      if (sc && !sc.error) {
        const vLow = typeof sc.value_low === "number" ? sc.value_low : null;
        const vHigh = typeof sc.value_high === "number" ? sc.value_high : null;
        const used = Array.isArray(sc.comps_used) ? sc.comps_used as Record<string, unknown>[] : [];
        const summary = (sc.comps_summary || {}) as Record<string, unknown>;
        fair_low = vLow;
        fair_high = vHigh;
        n = typeof summary.count === "number" ? summary.count : used.length;
        confidence = typeof sc.confidence === "number" ? sc.confidence : confidence;
        basis = `value_asset (${String(sc.estimate_source || "unknown")}) for matched asset ${matchedId}`;
        flags.push("shared_value_asset_valuation");
        if (Array.isArray(sc.flags)) {
          for (const f of sc.flags as string[]) if (!flags.includes(f)) flags.push(f);
        }
        sharedExcluded = (summary.excluded || null) as Record<string, number> | null;
        sharedTrend = (sc.trend as Record<string, unknown> | undefined) ?? null;
        sharedComps = used.map((c) => ({
          asset_id: c.asset_id != null ? String(c.asset_id) : null,
          year: (c.year as number) ?? null,
          make: (c.make as string) ?? null,
          model: (c.model as string) ?? null,
          body: null,
          transmission: null,
          mileage: typeof c.mileage === "number" ? c.mileage : null,
          sale_price: typeof c.sale_price === "number" ? c.sale_price : null,
          sold_date: (c.sold_date as string) ?? null,
          listing_url: (c.listing_url as string) ?? null,
          platform: (c.platform as string) ?? null,
          result_type: "sold" as const,
          tier: "original" as const,
          citation: emptyCitation({
            source_name: (c.platform as string) || "comp",
            source_url: (c.listing_url as string) ?? null,
            observation_id: null,
            event_time: (c.sold_date as string) ?? null,
            ingested_at: null,
            is_superseded: false,
          }),
        }));
      }
    } catch (_e) { /* fall back to the listing-only comp path below */ }
  }

  const offer_low = fair_low != null ? Math.round(fair_low * 0.8) : null;
  const offer_high = fair_high != null ? Math.round(fair_high * 0.85) : null;
  const predicted_sale = fair_low != null && fair_high != null
    ? Math.round((fair_low + fair_high) / 2)
    : med;
  const time_to_sell_days = listing.asking_price != null && fair_high != null &&
      listing.asking_price > fair_high * 1.15
    ? 90
    : listing.asking_price != null && fair_high != null && listing.asking_price > fair_high
    ? 60
    : 35;

  // Cap confidence until published BaT/C&B backtest justifies more.
  if (!sharedComps) confidence = Math.min(confidence, CONFIDENCE_CAP);

  const redFlags: string[] = [];
  for (const f of flags) {
    if (f === "valuation_over_3x_off_recent_sale" && guard.message) redFlags.push(guard.message);
    else if (f === "recent_same_asset_sale_dominates") {
      /* informational, not a red flag */
    } else redFlags.push(f);
  }
  for (const c of fieldConflicts) {
    redFlags.push(
      c.field === "mileage"
        ? `Stored mileage ${Number(c.stored_value).toLocaleString("en-US")} disagrees with the page (${c.page_text ?? Number(c.page_value).toLocaleString("en-US")}); page value used`
        : `Stored model "${c.stored_value}" disagrees with the page title ("${c.page_value}"); page value used`,
    );
  }
  if (listing.mileage_tmu) redFlags.push("TMU: seller states true mileage is unknown");
  if (listing.price_basis_note?.startsWith("conflict")) redFlags.push(`Price basis ${listing.price_basis_note}`);
  if (listing.photo_urls.length === 0) redFlags.push("No photos parsed from listing page");
  if (!listing.description) redFlags.push("Listing description empty (often JS-rendered shell)");
  for (const c of textClaims.filter((x) => x.tag === "contradicted").slice(0, 5)) {
    redFlags.push(`Contradicted claim: ${c.text.slice(0, 120)}`);
  }
  for (const m of missing.slice(0, 5)) redFlags.push(`Missing: ${m}`);
  if (detectModFlags(subjectBlob(listing)).length) {
    redFlags.push(`Disclosed mods: ${detectModFlags(subjectBlob(listing)).join(", ")}`);
  }

  // T7: a live BaT lot's stored bid vs the page. When the page is ahead, the lot is re-read through the
  // existing writer (extract-bat-core) in the background; the answer itself always uses the page.
  let storedBid: StoredBidCheck | null = null;
  if (storedLot && lotUrl) {
    const { data: aeRows, error: aeErr } = storedLot;
    if (!aeErr) {
      const row = (aeRows?.[0] ?? null) as
        | { id: string; high_bid: number | null; updated_at: string | null; outcome: string | null }
        | null;
      // A public-scope call never dispatches a re-read (no writes from an anonymous paste).
      storedBid = checkStoredBid(row, Number(listing.current_bid), lotUrl, deps.publicOnly ? undefined : deps.invokeFunction, {
        justIngested: ingest?.status === "ingested",
      });
      if (storedBid.behind) {
        const stored = storedBid.stored_high_bid != null ? money(storedBid.stored_high_bid) : "(none)";
        const age = storedBid.stored_age_hours != null ? `, ${storedBid.stored_age_hours} h old,` : "";
        const action = storedBid.refresh === "dispatched"
          ? "refresh dispatched"
          : storedBid.refresh === "throttled"
          ? "refresh already dispatched"
          : "not refreshed here";
        redFlags.push(
          `Nuke's stored bid ${stored}${age} is behind the page's ${money(storedBid.page_bid)} — ${action}; this answer uses the page`,
        );
      }
    }
  }

  // Prior sales / relists of the matched asset.
  let priorSales: Array<Record<string, unknown>> = [];
  if (matchedId) {
    const events = priorEvents?.data;
    priorSales = (events || []).filter((e: Record<string, unknown>) => !sameListing(e.source_url)).map((e: Record<string, unknown>) => ({
      event_type: e.event_type ?? null,
      event_date: e.sold_at || e.ended_at || e.started_at || null,
      sale_price: e.final_price ?? null,
      high_bid: e.current_price ?? null,
      asking_price: e.starting_price ?? null,
      source_name: e.source_platform ?? null,
      source_url: e.source_url ?? null,
      venue: e.source_platform ?? null,
    }));
    if (matchedSale && !sameListing(matchedSale.source_url) && !priorSales.some((p) => Number(p.sale_price) === matchedSale.amount)) {
      priorSales.unshift({
        event_type: "sale",
        event_date: matchedSale.on,
        sale_price: matchedSale.amount,
        high_bid: null,
        asking_price: null,
        source_name: listing.source,
        source_url: matchedSale.source_url,
        venue: listing.source,
      });
    }
  }

  const usedComps = sharedComps ?? [...buckets.original_sold, ...buckets.conversion_sold];
  const topComps = usedComps
    .filter((c) => c.sale_price != null)
    .slice(0, 10)
    .map((c) => ({
      year: c.year,
      make: c.make,
      model: c.model,
      sale_price: c.sale_price,
      sold_date: c.sold_date,
      listing_url: c.listing_url,
      platform: c.platform,
      result_type: c.result_type,
      price_basis: "hammer",
      variant: detectVariant(`${c.model || ""} ${c.listing_url || ""}`),
    }));

  // T4: money, position and trend — each cited.
  const feeRows = (feeRead?.data || []) as FeeRow[];
  const platform = feeSource;
  const subjectPriceKind = listing.price_kind ?? null;
  const subjectPrice = listing.price ?? (listing.listing_kind === "auction_live" ? listing.current_bid ?? null : listing.asking_price) ?? null;
  const allIn = platform
    ? allInCost({
      price: subjectPrice,
      price_kind: subjectPriceKind,
      price_basis: listing.price_basis ?? null,
      currency: listing.currency,
      platform,
      at: (subjectPriceKind === "sold" || subjectPriceKind === "high_bid_reserve_not_met") && listing.end_at
        ? listing.end_at
        : new Date().toISOString(),
      feeRows,
      listingUrl: listing.url,
    })
    : { status: "not_recorded", reason: `no fee schedule for source ${listing.source}`, total: null };
  const position = pricePosition(
    listing.price_basis === "hammer" || listing.price_kind === "current_bid" ? subjectPrice : null,
    subjectPriceKind,
    topComps,
  );
  if (position.status !== "recorded" && listing.price_basis && listing.price_basis !== "hammer" && subjectPrice != null) {
    position.reason = `subject price basis is ${listing.price_basis}; comps are hammer — not compared`;
  }
  const trend = sharedTrend ?? cohortTrend(usedComps.map((c) => ({ sale_price: c.sale_price, sold_date: c.sold_date, listing_url: c.listing_url })));

  const value = {
    low: fair_low,
    high: fair_high,
    confidence: Number(confidence.toFixed(2)),
    basis,
    n,
    subject_variant: detectVariant(subjectBlob(listing)),
    flags,
    price_basis: "hammer",
  };

  claimsOut.push(
    recordedClaim("fair_value_low", fair_low, {
      confidence,
      confidence_basis: "estimate_model",
      citations: topComps.slice(0, 3).map((c) =>
        emptyCitation({
          source_name: c.platform,
          source_url: c.listing_url,
          observation_id: null,
          event_time: c.sold_date,
          ingested_at: null,
          is_superseded: false,
        })
      ),
      note: basis,
    }),
  );
  claimsOut.push(
    recordedClaim("fair_value_high", fair_high, {
      confidence,
      confidence_basis: "estimate_model",
      citations: topComps.slice(0, 3).map((c) =>
        emptyCitation({
          source_name: c.platform,
          source_url: c.listing_url,
          observation_id: null,
          event_time: c.sold_date,
          ingested_at: null,
          is_superseded: false,
        })
      ),
    }),
  );

  if (!n && !matchedSale) {
    claimsOut.push(
      notRecordedClaim("comps", {
        checked_sources: ["get_comps_combined", "vehicle_price_facts"],
        note: "No filtered sold comps available for this configuration.",
      }),
    );
  }

  const verdict = buildVerdict({
    listing,
    fairLow: fair_low,
    fairHigh: fair_high,
    confidence,
    flags,
    redFlags,
    matchedSale,
  });
  const latency_ms = Date.now() - t0;
  const markdown = buildMarkdown({
    listing,
    photos,
    claims: textClaims,
    missing,
    comps: usedComps.slice(0, 10),
    priorSales,
    redFlags,
    value: {
      fair_low,
      fair_high,
      confidence: value.confidence,
      basis,
      all_in: allIn,
      position,
      trend,
    },
    verdict,
    latency_ms,
    ingest: ingestLine(ingest),
  });

  // Hero shape only — omit empty boilerplate fields.
  const envelope = makeEnvelope("evaluate_listing", "vehicle", matchedId, claimsOut, {
    verdict,
    value,
    prior_sales: priorSales,
    comps: topComps,
    red_flags: redFlags,
    matched_asset_id: matchedId,
    excluded_comps: sharedExcluded ?? excluded,
    listing: listingOut(listing),
    subject_sale: subjectSale
      ? { ...subjectSale, note: "This listing's own result; not used as evidence for its own value" }
      : null,
    field_conflicts: fieldConflicts,
    all_in: allIn,
    position,
    trend,
    ingest,
    stored_bid: storedBid,
    latency_ms,
    markdown_summary: markdown,
  });

  void offer_low;
  void offer_high;
  void predicted_sale;
  void time_to_sell_days;
  void hedges;
  return ok(envelope, markdown);
}
