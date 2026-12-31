/**
 * API v1 - Vision Endpoint
 *
 * Developer-facing vehicle image intelligence API.
 * This is the consumer deliverable: nuke.vision.analyze(photoUrl)
 *
 * Backed by YONO (free, fast local models) with optional Gemini/GPT fallback.
 * YONO provides: make classification, condition scoring, damage detection,
 * zone identification, modification detection, and photo quality assessment.
 *
 * Routes:
 *   POST /api-v1-vision/classify   — image URL → make/confidence/top5
 *   POST /api-v1-vision/analyze    — image URL → full analysis (make, condition, zone, damage, comps)
 *   POST /api-v1-vision/batch      — array of URLs → array of classify results
 *   POST /api-v1-vision/listing    — vehicle_id → one condition read of its photos, written through
 *                                    ingest-observation (admins and the service key only; see listing.ts)
 *
 * Authentication: Bearer JWT, service role key, or X-API-Key: nk_live_*. /listing writes, so it takes only
 * the service key or an active admin (requireWriteAuth, then requireAdminOrService).
 *
 * Example:
 *   curl -X POST .../api-v1-vision/analyze \
 *     -H "Authorization: Bearer ..." \
 *     -d '{"image_url": "https://..."}'
 *
 *   → {
 *       "make": "Porsche",
 *       "confidence": 0.91,
 *       "family": "german",
 *       "top5": [["Porsche", 0.91], ...],
 *       "vehicle_zone": "ext_front_driver",
 *       "condition_score": 4,
 *       "damage_flags": [],
 *       "modification_flags": [],
 *       "photo_quality": 4,
 *       "source": "yono",
 *       "cost_usd": 0,
 *       "comps": [...] | null
 *     }
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { authenticateRequest, noteUsage, reportUsage } from "../_shared/apiUsage.ts";
import { cloudAnalyze } from "../_shared/visionFallback.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { authenticateWriter, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import {
  cloudPhotoRead, handleListing, LISTING_SEGMENT, listingStore, type ListingWrite, yonoPhotoRead,
} from "./listing.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-api-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const SIDECAR_URL =
  Deno.env.get("YONO_SIDECAR_URL") || "http://127.0.0.1:8472";
const SIDECAR_TOKEN = Deno.env.get("MODAL_SIDECAR_TOKEN") || "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY =
  projectSecretKey() ??
  "";

// Sidecar timeout: Modal cold start can take 10-15s, plus image download + inference
const CLASSIFY_TIMEOUT_MS = 60_000;
const ANALYZE_TIMEOUT_MS = 90_000;
// One photo on the caller's connected provider (/listing); cloudAnalyze has no timeout of its own
const CLOUD_TIMEOUT_MS = 60_000;

function sidecarHeaders(): Record<string, string> {
  return {
    "Content-Type": "application/json",
    ...(SIDECAR_TOKEN ? { Authorization: `Bearer ${SIDECAR_TOKEN}` } : {}),
  };
}

Deno.serve(reportUsage(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  const t0 = Date.now();
  const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

  // ── Route ─────────────────────────────────────────────────────────────────
  const url = new URL(req.url);
  const path = url.pathname
    .replace(/^\/api-v1-vision\/?/, "")
    .replace(/^\//, "");

  // /listing writes a listing read and can spend the caller's own provider key, so it has its own gate:
  // the service key or an active admin, before anything else. The other routes keep authenticateRequest below.
  if (path === LISTING_SEGMENT) {
    const denied = (await requireWriteAuth(req, { headers: corsHeaders })) ??
      (await requireAdminOrService(req, { headers: corsHeaders }));
    if (denied) return denied;
    const writer = await authenticateWriter(req);
    const requestedBy = writer.ok && writer.caller.kind === "user" ? writer.caller.userId : null;
    try {
      return await handleListing(req, {
        store: listingStore(supabase),
        analyzers: [
          {
            name: "yono", timeoutMs: ANALYZE_TIMEOUT_MS, concurrency: 2, stopOnFailure: true,
            read: async (imageUrl, timeoutMs) => {
              const r = await callYonoAnalyze(imageUrl, timeoutMs);
              return r ? yonoPhotoRead(r) : null;
            },
          },
          {
            // BYOK: the admin's own connected provider; the service key has none, so it reads with YONO only.
            name: "cloud", timeoutMs: CLOUD_TIMEOUT_MS, concurrency: 4, stopOnFailure: false,
            read: async (imageUrl) => {
              const r = await cloudAnalyze(supabase, requestedBy, imageUrl);
              return r ? cloudPhotoRead(r) : null;
            },
          },
        ],
        write: writeListingRead,
        userId: requestedBy,
        env: (name) => Deno.env.get(name),
        headers: corsHeaders,
      });
    } catch (err) {
      return json({ error: err instanceof Error ? err.message : String(err) }, 500);
    }
  }

  // ── Auth ──────────────────────────────────────────────────────────────────
  const auth = await authenticateRequest(req, supabase, { endpoint: 'vision' });
  if (auth.error || !auth.userId) {
    return json({ error: auth.error || "Authentication required" }, auth.status || 401);
  }
  const userId = auth.userId;

  // GET /api-v1-vision — info
  if (req.method === "GET" && (!path || path === "")) {
    noteUsage(req, { action: "info" });
    // Check sidecar health for live status
    let health: Record<string, unknown> | null = null;
    try {
      const hResp = await fetch(`${SIDECAR_URL}/health`, {
        signal: AbortSignal.timeout(5000),
      });
      if (hResp.ok) health = await hResp.json();
    } catch {
      // sidecar down
    }

    return json({
      name: "Nuke Vision API",
      version: "1.1",
      endpoints: {
        classify:
          "POST /api-v1-vision/classify — { image_url } → { make, confidence, top5, source, ms, cost_usd }",
        analyze:
          "POST /api-v1-vision/analyze  — { image_url } → { make, condition_score, vehicle_zone, damage_flags, comps, ... }",
        batch:
          "POST /api-v1-vision/batch    — { images: [{image_url},...] } → { results: [...] }",
      },
      cost: "All endpoints: $0.00/image (YONO local inference, zero cloud API calls)",
      model: {
        classify: "Hierarchical EfficientNet-B0 (tier1: family, tier2: make)",
        analyze:
          "Florence-2-base + fine-tuned heads (condition, damage, zone, modifications)",
      },
      sidecar_status: health
        ? {
            status: health.status,
            tier1: health.tier1,
            tier2_families: health.tier2_families,
            flat_classes: health.flat_classes,
            vision_available: health.vision_available,
            vision_mode: health.vision_mode,
            zone_classifier: health.zone_classifier,
          }
        : { status: "unavailable" },
    });
  }

  // The route names the call here and not in `endpoint` above: that is also the bucket of the anonymous limiter, and a
  // path is the caller's own text.
  if (path === "classify" || path === "analyze" || path === "batch") noteUsage(req, { action: path });

  try {
    const body = await req.json().catch(() => ({}));

    if (path === "classify") {
      return await handleClassify(req, body, supabase, userId, t0);
    } else if (path === "analyze") {
      return await handleAnalyze(req, body, supabase, userId, t0);
    } else if (path === "batch") {
      return await handleBatch(req, body, t0);
    } else {
      return json(
        {
          error: `Unknown endpoint: /${path}. See GET /api-v1-vision for routes.`,
        },
        404
      );
    }
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return json({ error: msg }, 500);
  }
}));

// ── /classify ─────────────────────────────────────────────────────────────

async function handleClassify(req: Request, body: any, supabase: any, userId: string | null, t0: number): Promise<Response> {
  const { image_url, top_k = 5 } = body;
  if (!image_url) return json({ error: "Missing image_url" }, 400);
  noteUsage(req, { unit: "photo" }); // one photo: read when the answer is a 200

  const yonoResult = await callYonoClassify(image_url, top_k);
  if (yonoResult) {
    noteUsage(req, { model: "yono" });
    return json({
      make: yonoResult.make,
      family: yonoResult.family ?? null,
      family_confidence: yonoResult.family_confidence ?? null,
      confidence: yonoResult.confidence,
      top5: yonoResult.top5,
      is_vehicle: yonoResult.is_vehicle,
      source: "yono",
      yono_source: yonoResult.source ?? "unknown",
      ms: yonoResult.ms,
      cost_usd: 0,
      elapsed_ms: Date.now() - t0,
    });
  }

  // YONO down → BYOK cloud fallback (the caller's connected provider; they pay).
  const fb = await cloudAnalyze(supabase, userId, image_url);
  if (fb) {
    noteUsage(req, { model: `${fb.provider}/${fb.model}` });
    return json({
      make: fb.make,
      family: null,
      family_confidence: null,
      confidence: fb.confidence,
      top5: [],
      is_vehicle: fb.is_vehicle,
      source: "cloud_fallback",
      cloud_model: `${fb.provider}/${fb.model}`,
      cost_bearer: fb.keySource, // 'user' = BYOK (they paid) | 'system' = Nuke bootstrap pool
      ms: fb.ms,
      cost_usd: null,
      elapsed_ms: Date.now() - t0,
    });
  }

  return json({
    make: null,
    family: null,
    family_confidence: null,
    confidence: 0,
    top5: [],
    is_vehicle: null,
    source: "unavailable",
    cost_usd: 0,
    error: "Vision unavailable: YONO sidecar is down and you have no connected AI provider. Connect your Claude/ChatGPT/Gemini subscription to enable analysis.",
    elapsed_ms: Date.now() - t0,
  }, 503);
}

// ── /analyze ──────────────────────────────────────────────────────────────
// Full vehicle image intelligence: make + condition + zone + damage + comps
// This is the consumer API: nuke.vision.analyze(photoUrl)

async function handleAnalyze(
  req: Request,
  body: any,
  supabase: any,
  userId: string | null,
  t0: number
): Promise<Response> {
  const { image_url, include_comps = false } = body;
  if (!image_url) return json({ error: "Missing image_url" }, 400);
  noteUsage(req, { unit: "photo" }); // one photo: read when the answer is a 200

  // Run classify and analyze in parallel against YONO sidecar (both free)
  const [classifyResult, analyzeResult] = await Promise.all([
    callYonoClassify(image_url, 5),
    callYonoAnalyze(image_url),
  ]);

  // Fetch comps if make was identified and caller wants them
  let comps: unknown[] | null = null;
  if (include_comps && classifyResult?.make && classifyResult.is_vehicle) {
    comps = await fetchComps(classifyResult.make, supabase);
  }

  // Both YONO calls failed → BYOK cloud fallback (the caller's connected provider) before giving up.
  if (!classifyResult && !analyzeResult) {
    const fb = await cloudAnalyze(supabase, userId, image_url);
    if (fb) {
      noteUsage(req, { model: `${fb.provider}/${fb.model}` });
      let fbComps: unknown[] | null = null;
      if (include_comps && fb.make && fb.is_vehicle) fbComps = await fetchComps(fb.make, supabase);
      return json({
        make: fb.make,
        family: null,
        family_confidence: null,
        confidence: fb.confidence,
        top5: [],
        is_vehicle: fb.is_vehicle,
        vehicle_zone: fb.vehicle_zone,
        zone_confidence: null,
        zone_source: "cloud_fallback",
        condition_score: fb.condition_score,
        damage_flags: fb.damage_flags,
        modification_flags: fb.modification_flags,
        interior_quality: null,
        photo_quality: fb.photo_quality,
        photo_type: null,
        comps: fbComps,
        source: "cloud_fallback",
        cost_bearer: fb.keySource, // 'user' = BYOK | 'system' = Nuke bootstrap pool
        classify_model: `${fb.provider}/${fb.model}`,
        analyze_model: `${fb.provider}/${fb.model}`,
        classify_ms: fb.ms,
        analyze_ms: fb.ms,
        cost_usd: null,
        elapsed_ms: Date.now() - t0,
        image_url,
      });
    }
  }

  // Merge classify + analyze results into unified response
  const make = classifyResult?.make ?? null;
  const classifySource = classifyResult?.source ?? null;
  const analyzeSource = analyzeResult?.model ?? null;

  let source = "unavailable";
  let statusCode = 200;
  if (classifyResult && analyzeResult) source = "yono";
  else if (classifyResult) source = "yono_classify_only";
  else if (analyzeResult) source = "yono_analyze_only";
  else statusCode = 503; // Both services unavailable
  if (statusCode === 200) noteUsage(req, { model: "yono" });

  return json({
    // Classification
    make,
    family: classifyResult?.family ?? null,
    family_confidence: classifyResult?.family_confidence ?? null,
    confidence: classifyResult?.confidence ?? 0,
    top5: classifyResult?.top5 ?? [],
    is_vehicle: classifyResult?.is_vehicle ?? null,

    // Vision analysis (condition, zone, damage)
    vehicle_zone: analyzeResult?.vehicle_zone ?? null,
    zone_confidence: analyzeResult?.zone_confidence ?? null,
    zone_source: analyzeResult?.zone_source ?? null,
    condition_score: analyzeResult?.condition_score ?? null,
    damage_flags: analyzeResult?.damage_flags ?? [],
    modification_flags: analyzeResult?.modification_flags ?? [],
    interior_quality: analyzeResult?.interior_quality ?? null,
    photo_quality: analyzeResult?.photo_quality ?? null,
    photo_type: analyzeResult?.photo_type ?? null,

    // Comparable sales (optional)
    comps: comps,

    // Meta
    source,
    classify_model: classifySource,
    analyze_model: analyzeSource,
    classify_ms: classifyResult?.ms ?? null,
    analyze_ms: analyzeResult?.ms ?? null,
    cost_usd: 0,
    elapsed_ms: Date.now() - t0,
    image_url,
    ...(statusCode === 503 ? { error: "YONO vision service is temporarily unavailable. Retry later." } : {}),
  }, statusCode);
}

// ── /batch ────────────────────────────────────────────────────────────────

async function handleBatch(req: Request, body: any, t0: number): Promise<Response> {
  const images: Array<{ image_url: string; top_k?: number }> =
    body.images ?? [];
  if (!Array.isArray(images) || images.length === 0) {
    return json({ error: "Missing images array" }, 400);
  }
  if (images.length > 100) {
    return json({ error: "Max 100 images per batch" }, 400);
  }

  let asked = 0;
  let hostMisses = 0;
  const results = await Promise.all(
    images.map(async (img) => {
      if (!img.image_url) {
        return { image_url: img.image_url, error: "Missing image_url" };
      }
      asked++;
      const answer = await askYonoClassify(img.image_url, img.top_k ?? 5);
      if ("result" in answer) {
        const yonoResult = answer.result;
        return {
          image_url: img.image_url,
          make: yonoResult.make,
          family: yonoResult.family ?? null,
          family_confidence: yonoResult.family_confidence ?? null,
          confidence: yonoResult.confidence,
          top5: yonoResult.top5,
          is_vehicle: yonoResult.is_vehicle,
          ms: yonoResult.ms,
          cost_usd: 0,
        };
      }
      if (answer.miss === "host") hostMisses++;
      return {
        image_url: img.image_url,
        error: answer.miss === "host" ? "Not read: the photo model is unavailable" : "Classification failed",
      };
    })
  );

  // 200 says photos were read. With the model's host off none were, and a 200 there looks like finished work to the
  // caller (found 2026-12-15: whole batches had been answered that way for days).
  const unavailable = asked > 0 && hostMisses === asked;
  const errors = results.filter((r: any) => "error" in r).length;
  const read = results.length - errors;
  // The photos are what was asked for. A batch in which no entry had an address is a failed call about none.
  noteUsage(req, asked > 0
    ? { unit: "photo", units: asked, unitsDone: read, ...(read > 0 ? { model: "yono" } : {}) }
    : { outcome: "failed" });
  return json({
    ...(unavailable
      ? {
        error: "The photo model is unavailable: no photo in this batch was read and nothing was charged. " +
          "GET /api-v1-vision shows its status under sidecar_status.",
        code: "vision_unavailable",
      }
      : {}),
    results,
    count: results.length,
    errors,
    cost_usd: 0,
    elapsed_ms: Date.now() - t0,
  }, unavailable ? 503 : 200);
}

// ── YONO sidecar helpers ─────────────────────────────────────────────────

interface ClassifyResult {
  make: string;
  family: string | null;
  family_confidence: number | null;
  confidence: number;
  top5: Array<[string, number]>;
  is_vehicle: boolean;
  ms: number;
  source: string;
}

// Why a photo has no answer: "host" when the model could not be asked (no connection, a timeout, the host's own 404
// while it is switched off, a refused token, a gateway error), "photo" when it was asked and this photo gave nothing.
type ClassifyMiss = "host" | "photo";
const HOST_STATUSES = new Set([401, 403, 404, 408, 429, 502, 503, 504]);

async function askYonoClassify(
  imageUrl: string,
  topK: number = 5
): Promise<{ result: ClassifyResult } | { miss: ClassifyMiss }> {
  try {
    const resp = await fetch(`${SIDECAR_URL}/classify`, {
      method: "POST",
      headers: sidecarHeaders(),
      body: JSON.stringify({ image_url: imageUrl, top_k: topK }),
      signal: AbortSignal.timeout(CLASSIFY_TIMEOUT_MS),
    });
    if (!resp.ok) return { miss: HOST_STATUSES.has(resp.status) ? "host" : "photo" };
    const data = await resp.json();
    if (!data.make && !data.family) return { miss: "photo" };
    return { result: data };
  } catch {
    return { miss: "host" };
  }
}

async function callYonoClassify(
  imageUrl: string,
  topK: number = 5
): Promise<ClassifyResult | null> {
  const asked = await askYonoClassify(imageUrl, topK);
  return "result" in asked ? asked.result : null;
}

interface AnalyzeResult {
  vehicle_zone: string;
  zone_confidence: number | null;
  zone_source: string | null;
  surface_coord_u: number | null;
  surface_coord_v: number | null;
  condition_score: number;
  damage_flags: string[];
  modification_flags: string[];
  interior_quality: number | null;
  photo_quality: number;
  photo_type: string;
  model: string;
  ms: number;
}

async function callYonoAnalyze(
  imageUrl: string,
  timeoutMs: number = ANALYZE_TIMEOUT_MS
): Promise<AnalyzeResult | null> {
  try {
    const resp = await fetch(`${SIDECAR_URL}/analyze`, {
      method: "POST",
      headers: sidecarHeaders(),
      body: JSON.stringify({ image_url: imageUrl }),
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    if (data.error) return null;
    return data;
  } catch {
    return null;
  }
}

// ── Listing read writer ─────────────────────────────────────────────────
// The sanctioned writer, called with the service key the way derive-title-ownership and
// discover-description-data call it. It dedups, scores and caps the agent-inferred confidence.

async function writeListingRead(observation: Record<string, unknown>): Promise<ListingWrite> {
  try {
    const resp = await fetch(`${SUPABASE_URL}/functions/v1/ingest-observation`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${SERVICE_ROLE_KEY}` },
      body: JSON.stringify(observation),
      signal: AbortSignal.timeout(20_000),
    });
    const out = await resp.json().catch(() => null);
    if (resp.ok && out?.success === true && typeof out.observation_id === "string") {
      return { ok: true, observationId: out.observation_id };
    }
    return { ok: false, error: `ingest-observation ${resp.status}: ${out?.error ?? "no JSON body"}` };
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : String(err) };
  }
}

// ── Comps helper ─────────────────────────────────────────────────────────

async function fetchComps(
  make: string,
  _supabase: any
): Promise<unknown[] | null> {
  try {
    const resp = await fetch(`${SUPABASE_URL}/functions/v1/api-v1-comps`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
      },
      body: JSON.stringify({ make, limit: 5 }),
      signal: AbortSignal.timeout(10000),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    return data.comps ?? data.results ?? null;
  } catch {
    return null;
  }
}

// authenticateRequest imported from _shared/apiUsage.ts

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
