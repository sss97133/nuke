/**
 * BATCH COMMENT DISCOVERY
 *
 * High-throughput comment analysis pipeline.
 * Processes vehicles with unanalyzed comments through Claude Sonnet 5.5
 * to extract sentiment, condition signals, expert insights, market signals.
 *
 * Modes:
 *   discover             — Claude Sonnet 5.5 vehicle-level comment analysis (default)
 *   extract_claims       — Per-comment claim extraction via LLM
 *   question_classify_llm — Gemini Flash fallback for question taxonomy classification
 *
 * POST /functions/v1/batch-comment-discovery
 * Body: {
 *   "batch_size"?: number (default 20, max 50),
 *   "min_comments"?: number (default 5),
 *   "offset"?: number (for pagination),
 *   "max_comment_chars"?: number (default 60000; comments are read oldest first until this is reached),
 *   "since_hours"?: number (default 48, max 168): only lots that ended inside this window,
 *   "vehicle_ids"?: string[] (run exactly these, skipping the candidate search),
 *   "model"?: one of DISCOVERY_MODELS (default the first),
 *   "dry_run"?: boolean (run the model, return its output and token usage, store nothing),
 *   "step"?: "prepare" | "store" (the subscription path, for when the API credit is spent; see below)
 * }
 * The subscription path splits one summary in two so the model call can run elsewhere (the owner's Claude
 * subscription, driven by scripts/comment-summary-subscription.sh). "prepare" returns the owed lots' prompts and
 * calls no model. "store" takes {vehicle_ids: [one id], model, text}: the model's answer for that lot. It rebuilds
 * the same comment set, applies the same quote check and writes the same row, marked written_via "subscription", or
 * "batch" when the caller passes via: "batch" (scripts/comment-summary-batch.mjs, the half-price Message Batches API).
 * A call never chains another call: a schedule decides how often a bounded batch runs.
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { authenticateWriter, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { COMMENT_MODEL, OPENAI_COMMENT_MODEL, classifyCommentModelFailure, derivePublicComment } from "./deriveComment.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { geminiFetch } from '../_shared/geminiGuard.ts';

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

// Measured 2026-11-12 on closed BaT lots: the first model is the cheapest that returns the full shape.
const DISCOVERY_MODELS = ["claude-sonnet-5-5", "claude-opus-5-5"];
const DISCOVERY_PROMPT_VERSION = "comment_discovery_v2";

const DISCOVERY_PROMPT = `You are analyzing auction comments from a collector vehicle listing. Extract insights for BOTH vehicle-level assessment AND market-level trends.

VEHICLE: {year} {make} {model}
SALE PRICE: {sale_price}
COMMENTS ({comment_count} total, showing up to 150):
---
{comments}
---

Analyze thoroughly. Return JSON:

{
  "sentiment": {
    "overall": "positive|negative|mixed|neutral",
    "score": -1.0 to 1.0,
    "mood_keywords": ["..."],
    "emotional_themes": ["..."]
  },
  "condition_signals": {
    "overall_impression": "excellent|good|fair|poor|unknown",
    "positives": ["rust-free frame", "matching numbers", ...],
    "negatives": ["repaint noted", "aftermarket parts", ...],
    "modifications": ["..."],
    "restoration_quality": "concours|professional|amateur|unknown",
    "originality": "all-original|mostly-original|modified|restomod|unknown"
  },
  "expert_insights": [{"insight": "...", "expertise_level": "high|medium|low"}],
  "seller_disclosures": ["..."],
  "community_concerns": ["..."],
  "comparable_sales": [{"description": "...", "price": null}],
  "market_signals": {
    "demand_level": "high|moderate|low",
    "rarity_assessment": "rare|uncommon|common",
    "price_trend": "rising|stable|declining|unknown",
    "value_factors": ["..."]
  },
  "authenticity_discussion": {
    "concerns_raised": false,
    "details": "..."
  },
  "price_sentiment": {
    "community_view": "bargain|fair|high|too_high|unknown",
    "reasoning": "..."
  },
  "discussion_themes": ["..."],
  "key_quotes": [{"quote": "...", "significance": "..."}],
  "meta_analysis": {
    "data_quality_score": 0.0 to 1.0,
    "missing_data": ["..."],
    "confidence_ratings": {
      "sentiment": "high|medium|low",
      "condition": "high|medium|low",
      "authenticity": "high|medium|low",
      "price_assessment": "high|medium|low"
    }
  }
}

Return ONLY valid JSON.`;

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const startTime = Date.now();

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceKey = projectSecretKey() ?? "";
    const anthropicKey = Deno.env.get("ANTHROPIC_API_KEY") ?? "";
    const openaiKey = Deno.env.get("OPENAI_API_KEY") ?? "";
    const supabase = createClient(supabaseUrl, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });

    const body = await req.json().catch(() => ({}));
    const mode = body.mode || "discover"; // "discover", "extract_claims", or "question_classify_llm"

    if (mode === "derive_comment" || mode === "comment_provider_health") {
      const writer = await authenticateWriter(req);
      if (!writer.ok || writer.caller.kind !== "service_role") {
        return jsonResponse({ error: "service_role required" }, 403);
      }
      if (mode === "comment_provider_health") {
        if (!openaiKey && !anthropicKey) return jsonResponse({ healthy: false, error: "configured_comment_model_unavailable", model_calls: 0 }, 503);
        const model = openaiKey ? OPENAI_COMMENT_MODEL : COMMENT_MODEL;
        const response = await fetch(openaiKey ? `https://api.openai.com/v1/models/${model}` : `https://api.anthropic.com/v1/models/${model}`, {
          headers: openaiKey ? { Authorization: `Bearer ${openaiKey}` } : { "x-api-key": anthropicKey, "anthropic-version": "2023-06-01" },
          signal: AbortSignal.timeout(10000),
        });
        const data = await response.json().catch(() => null);
        return jsonResponse({ healthy: response.ok, model, model_calls: 0,
          ...(response.ok ? {} : classifyCommentModelFailure(response.status, data)) }, response.ok ? 200 : 503);
      }
      const result = await derivePublicComment(supabase, body, { apiKey: anthropicKey, openaiKey });
      return jsonResponse(result.body, result.status);
    }

    // Anthropic key required for discover and extract_claims modes, not question_classify_llm
    if (mode !== "question_classify_llm" && !anthropicKey) {
      throw new Error("ANTHROPIC_API_KEY not configured");
    }

    if (mode === "extract_claims") {
      const result = await extractClaims(supabase, supabaseUrl, serviceKey, anthropicKey, body);
      return jsonResponse({ success: true, mode, elapsed_ms: Date.now() - startTime, ...result });
    }

    if (mode === "question_classify_llm") {
      const result = await questionClassifyLlm(supabase, supabaseUrl, serviceKey, body);
      return jsonResponse({ success: true, mode, elapsed_ms: Date.now() - startTime, ...result });
    }

    const batchSize = Math.max(1, Math.min(parseInt(String(body.batch_size ?? 20), 10) || 20, 50));
    const minComments = Math.max(0, parseInt(String(body.min_comments ?? 5), 10) || 5);
    // 12,000 cut a 98-comment lot off at comment 53 (2026-11-12), dropping the close of the auction. 60,000 holds
    // the 200-comment read for all but the longest threads; the count that fit is stored with the summary.
    const maxCommentChars = body.max_comment_chars ?? 60000;
    const sinceHours = Math.max(1, Math.min(Number(body.since_hours ?? 48) || 48, 168));
    const model = DISCOVERY_MODELS.includes(body.model) ? body.model : DISCOVERY_MODELS[0];
    const dryRun = body.dry_run === true;
    const prepareOnly = body.step === "prepare";
    if (body.step === "prepare" || body.step === "store") {
      // A stored summary is shown as a model's reading, so only a job holding the service key may hand one in.
      const writer = await authenticateWriter(req);
      if (!writer.ok || writer.caller.kind !== "service_role") return jsonResponse({ error: "service_role required" }, 403);
    }
    const suppliedText = body.step === "store" ? String(body.text ?? "") : null;
    if (suppliedText !== null) {
      if (!Array.isArray(body.vehicle_ids) || body.vehicle_ids.length !== 1 || !suppliedText.trim()) {
        return jsonResponse({ error: "store needs vehicle_ids with exactly one id and the model's text" }, 400);
      }
      if (!DISCOVERY_MODELS.includes(body.model)) return jsonResponse({ error: "store needs a model from DISCOVERY_MODELS" }, 400);
    }
    // How a handed-in answer was produced, stored with the row: the owner's subscription, or the Message Batches API.
    const suppliedVia = body.via === "batch" ? "batch" : "subscription";
    const usage = { input_tokens: 0, output_tokens: 0, calls: 0 };

    // Candidates: lots that ended inside the window (settled at least 30 minutes ago) and whose vehicle has no
    // summary written since that lot ended. Bounded by ended_at so the read stays on idx_vehicle_events_ended.
    let vehiclesToProcess: any[] = [];
    let remaining = 0;
    if (Array.isArray(body.vehicle_ids) && body.vehicle_ids.length) {
      vehiclesToProcess = body.vehicle_ids.slice(0, batchSize).map((id: string) => ({ vehicle_id: id }));
    } else {
      const now = Date.now();
      const { data: lots, error: lotErr } = await supabase.from("vehicle_events")
        .select("vehicle_id, comment_count, ended_at")
        .gte("ended_at", new Date(now - sinceHours * 3600_000).toISOString())
        .lt("ended_at", new Date(now - 30 * 60_000).toISOString())
        .not("vehicle_id", "is", null).gte("comment_count", minComments)
        .order("ended_at", { ascending: false }).limit(1000);
      if (lotErr) throw new Error(`Candidate query failed: ${lotErr.message}`);
      const latest = new Map<string, any>();
      for (const lot of lots ?? []) if (!latest.has(lot.vehicle_id)) latest.set(lot.vehicle_id, lot);
      const ids = [...latest.keys()];
      const done = new Map<string, string>();
      for (let i = 0; i < ids.length; i += 200) {
        const { data: rows, error: dErr } = await supabase.from("comment_discoveries")
          .select("vehicle_id, discovered_at").in("vehicle_id", ids.slice(i, i + 200));
        if (dErr) throw new Error(`Summary lookup failed: ${dErr.message}`);
        for (const r of rows ?? []) done.set(r.vehicle_id, r.discovered_at);
      }
      const owed = [...latest.values()].filter((lot) => !done.has(lot.vehicle_id) || done.get(lot.vehicle_id)! < lot.ended_at);
      vehiclesToProcess = owed.slice(0, batchSize);
      remaining = owed.length - vehiclesToProcess.length;
    }
    if (vehiclesToProcess.length) {
      const { data: vrows, error: vErr } = await supabase.from("vehicles")
        .select("id, year, make, model, sale_price, winning_bid, high_bid, bat_sold_price")
        .in("id", vehiclesToProcess.map((v) => v.vehicle_id));
      if (vErr) throw new Error(`Vehicle lookup failed: ${vErr.message}`);
      const byId = new Map((vrows ?? []).map((v: any) => [v.id, v]));
      vehiclesToProcess = vehiclesToProcess.filter((v) => byId.has(v.vehicle_id)).map((v) => {
        const r: any = byId.get(v.vehicle_id);
        return { ...v, year: r.year, make: r.make, model: r.model,
          sale_price: r.sale_price ?? r.winning_bid ?? r.high_bid ?? r.bat_sold_price ?? null };
      });
    }

    if (vehiclesToProcess.length === 0) {
      return jsonResponse({
        success: true,
        message: "No more vehicles to discover",
        discovered: 0,
        remaining: 0,
        elapsed_ms: Date.now() - startTime,
      });
    }

    console.log(`[batch-discover] Processing ${vehiclesToProcess.length} vehicles (min ${minComments} comments)`);

    // Process vehicles in parallel batches of 5
    const PARALLEL = 5;
    const results = { discovered: 0, errors: 0, error_details: [] as string[], samples: [] as any[] };
    let creditExhausted = false;

    for (let i = 0; i < vehiclesToProcess.length; i += PARALLEL) {
      // Check time budget — leave 10s for cleanup
      if (Date.now() - startTime > 50000) {
        console.log(`[batch-discover] Time budget exceeded at vehicle ${i}, stopping`);
        break;
      }

      const chunk = vehiclesToProcess.slice(i, i + PARALLEL);
      if (creditExhausted) break;
      const promises = chunk.map(v => processVehicle(supabase, v, anthropicKey, maxCommentChars, { model, dryRun, usage, prepareOnly, suppliedText, suppliedVia }));
      const settled = await Promise.allSettled(promises);

      for (let j = 0; j < settled.length; j++) {
        const result = settled[j];
        if (result.status === "fulfilled" && result.value.success) {
          results.discovered++;
          if (dryRun || prepareOnly || results.samples.length < 3) {
            results.samples.push(result.value.sample);
          }
        } else {
          results.errors++;
          const errMsg = result.status === "rejected" ? result.reason?.message : result.value?.error;
          results.error_details.push(`${chunk[j].vehicle_id}: ${errMsg}`);
          // Out of API credit: stop the batch; the unsummarized lots stay owed for the next run.
          if (/credit balance|billing/i.test(String(errMsg))) creditExhausted = true;
        }
      }
    }

    return jsonResponse({
      success: true,
      ...results,
      remaining,
      model, dry_run: dryRun, usage, credit_exhausted: creditExhausted,
      elapsed_ms: Date.now() - startTime,
    });

  } catch (e: any) {
    console.error("[batch-discover] Error:", e);
    return jsonResponse({ error: e.message, elapsed_ms: Date.now() - startTime }, 500);
  }
});

async function processVehicle(
  supabase: any,
  vehicle: any,
  anthropicKey: string,
  maxChars: number,
  run: { model: string; dryRun: boolean; usage: { input_tokens: number; output_tokens: number; calls: number };
    prepareOnly?: boolean; suppliedText?: string | null; suppliedVia?: string },
): Promise<{ success: boolean; sample?: any; error?: string }> {
  try {
    // Get comments for this vehicle — try auction_comments first (BaT), then vehicle_observations (Hagerty)
    let comments: any[] | null = null;
    const { data: auctionComments, error: cErr } = await supabase
      .from("auction_comments")
      .select("id, comment_text, author_username, is_seller, posted_at, bid_amount, comment_type, bat_comment_id, source_url")
      .eq("vehicle_id", vehicle.vehicle_id)
      .order("posted_at", { ascending: true })
      .limit(200);

    if (!cErr && auctionComments && auctionComments.length >= 3) {
      comments = auctionComments;
    } else {
      // Fallback: Hagerty comments stored as vehicle_observations (kind='comment')
      const { data: obsComments } = await supabase
        .from("vehicle_observations")
        .select("id, content_text, structured_data, observed_at")
        .eq("vehicle_id", vehicle.vehicle_id)
        .eq("kind", "comment")
        .order("observed_at", { ascending: true })
        .limit(200);

      if (obsComments && obsComments.length >= 3) {
        comments = obsComments.map((o: any) => ({
          comment_text: o.content_text || "",
          author_username: o.structured_data?.author || o.structured_data?.author_username || "anon",
          is_seller: o.structured_data?.is_seller || false,
          posted_at: o.observed_at,
          bid_amount: o.structured_data?.bid_amount || null,
        }));
      }
    }

    if (!comments || comments.length < 3) {
      return { success: false, error: "Not enough comments" };
    }

    // Format comments, truncate to fit context window
    let formatted = "";
    let count = 0;
    for (const c of comments) {
      const prefix = c.is_seller ? "[SELLER] " : "";
      const user = c.author_username || "anon";
      const bid = c.bid_amount ? ` [BID: $${Number(c.bid_amount).toLocaleString()}]` : "";
      const line = `${prefix}@${user}${bid}: ${c.comment_text}\n\n`;
      if (formatted.length + line.length > maxChars) break;
      formatted += line;
      count++;
    }

    const prompt = DISCOVERY_PROMPT
      .replace("{year}", String(vehicle.year || "Unknown"))
      .replace("{make}", vehicle.make || "Unknown")
      .replace("{model}", vehicle.model || "Unknown")
      .replace("{sale_price}", vehicle.sale_price ? `$${Number(vehicle.sale_price).toLocaleString()}` : "Unknown")
      .replace("{comment_count}", String(comments.length))
      .replace("{comments}", formatted);

    if (run.prepareOnly) {
      return { success: true, sample: { vehicle_id: vehicle.vehicle_id, comments: comments.length, comments_analyzed: count, prompt } };
    }

    // The answer: supplied by the caller (subscription path), else from the API.
    let result: any = { stop_reason: "supplied", usage: null };
    let content = run.suppliedText ?? "";
    if (run.suppliedText == null) {
    const response = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-api-key": anthropicKey,
        "anthropic-version": "2023-06-01",
      },
      body: JSON.stringify({
        model: run.model,
        max_tokens: 12000,
        // Output tokens include the model's thinking. Measured on Sonnet 5.5, 2026-11-20, lots already summarized:
        // low effort stopped cleanly at 1,936 to 2,452 output tokens (5 of 5 lots) but dropped seller statements a
        // 57-comment thread holds (new tires, working AC); medium kept them at 2,417 and 3,815 tokens (57 and 200
        // comments, 20 and 26 s); high used 5,347 on the 200-comment lot. Medium, with room above it.
        output_config: { effort: "medium" },
        messages: [{ role: "user", content: prompt }],
      }),
    });

    if (!response.ok) {
      const errText = await response.text().catch(() => "");
      return { success: false, error: `Anthropic ${response.status}: ${errText.slice(0, 200)}` };
    }

    result = await response.json();
    run.usage.input_tokens += result.usage?.input_tokens ?? 0;
    run.usage.output_tokens += result.usage?.output_tokens ?? 0;
    run.usage.calls++;
    content = (result.content ?? []).find((b: any) => b.type === "text")?.text || "";
    }

    // Parse JSON from response
    const jsonMatch = content.match(/\{[\s\S]*\}/);
    if (!jsonMatch) {
      return { success: false, error: "No JSON in response" };
    }

    let discovered;
    try {
      discovered = JSON.parse(jsonMatch[0]);
    } catch {
      return { success: false, error: `Failed to parse discovery JSON (stop_reason ${result.stop_reason}, ${result.usage?.output_tokens} output tokens)` };
    }

    // A quote is shown as a commenter's words, so keep only quotes found word for word in one comment that a person
    // wrote (not a bid line or a house notice), and carry that comment's id, author, time and address with it.
    if (Array.isArray(discovered.key_quotes)) {
      const flat = (t: string) => t.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
      const sent = comments.slice(0, count).map((c: any) => ({ c, text: flat(String(c.comment_text ?? "")) }));
      const before = discovered.key_quotes.length;
      discovered.key_quotes = discovered.key_quotes.flatMap((q: any) => {
        const text = flat(String(q?.quote ?? ""));
        if (!text) return [];
        // A person wrote it: not a bid line, and not the house's own result line ("Reserve not met on ...",
        // "Sold on ..."), which is stored with the author "Anonymous".
        const hit = sent.find((x: any) =>
          x.text.includes(text) && x.c.comment_type !== "bid" && x.c.author_username &&
          !/^anonymous$/i.test(String(x.c.author_username).trim())
        );
        if (!hit) return [];
        const base = typeof hit.c.source_url === "string" ? hit.c.source_url.replace(/[#?].*$/, "").replace(/\/$/, "") : null;
        return [{
          ...q,
          comment_id: hit.c.id ?? null,
          author: hit.c.author_username,
          is_seller: hit.c.is_seller === true,
          posted_at: hit.c.posted_at ?? null,
          // The comment as stored, so the page can show the source in place (same 1,200-character bound the reader uses).
          comment_text: String(hit.c.comment_text ?? "").slice(0, 1200),
          url: base ? (hit.c.bat_comment_id ? `${base}/#comment-${hit.c.bat_comment_id}` : base) : null,
        }];
      });
      discovered.key_quotes_dropped_not_verbatim = before - discovered.key_quotes.length;
    }

    discovered.comments_analyzed = count;
    if (run.suppliedText != null) discovered.written_via = run.suppliedVia ?? "subscription";

    // Extract top-level fields for quick access
    const sentiment = discovered.sentiment?.overall || null;
    const sentimentScore = discovered.sentiment?.score || null;
    const meta = discovered.meta_analysis || {};

    if (run.dryRun) {
      return { success: true, sample: { vehicle_id: vehicle.vehicle_id, comments: comments.length, comments_analyzed: count,
        tokens: result.usage, stop_reason: result.stop_reason, extraction: discovered } };
    }

    // Upsert into comment_discoveries
    const { error: insertError } = await supabase
      .from("comment_discoveries")
      .upsert({
        vehicle_id: vehicle.vehicle_id,
        discovered_at: new Date().toISOString(),
        model_used: run.model,
        prompt_version: DISCOVERY_PROMPT_VERSION,
        raw_extraction: discovered,
        comment_count: comments.length,
        total_fields: countFields(discovered),
        sale_price: vehicle.sale_price,
        overall_sentiment: sentiment,
        sentiment_score: sentimentScore,
        data_quality_score: meta.data_quality_score || null,
        missing_data_flags: meta.missing_data || [],
        recommended_sources: meta.recommended_sources || [],
      }, { onConflict: "vehicle_id" });

    if (insertError) {
      return { success: false, error: `Insert failed: ${insertError.message}` };
    }

    return {
      success: true,
      sample: {
        vehicle: `${vehicle.year} ${vehicle.make} ${vehicle.model}`,
        price: vehicle.sale_price,
        comments: comments.length,
        comments_analyzed: count,
        sentiment,
        sentiment_score: sentimentScore,
        condition: discovered.condition_signals?.overall_impression || null,
        demand: discovered.market_signals?.demand_level || null,
        themes: discovered.discussion_themes?.slice(0, 3) || [],
      },
    };
  } catch (e: any) {
    return { success: false, error: e.message };
  }
}

// ═══════════════════════════════════════════════════
// MODE: EXTRACT_CLAIMS — Per-comment claim extraction via LLM
// ═══════════════════════════════════════════════════

async function extractClaims(
  supabase: any, supabaseUrl: string, serviceKey: string, anthropicKey: string, body: any
) {
  const { buildClaimExtractionPrompt, parseClaimResponse } = await import("../_shared/commentRefinery.ts");
  const { landCommentClaims } = await import("./claimLanding.ts");

  const batchSize = Math.min(body.batch_size || 10, 30); // vehicles per invocation
  const commentsPerCall = body.comments_per_call || 10;   // comments per LLM call
  const shouldContinue = body.continue ?? false;
  const vehicleId = body.vehicle_id || null;
  const startTime = Date.now();

  // Find vehicles with pending claims (triaged but not LLM-processed)
  let candidateQuery = supabase
    .from("comment_claims_progress")
    .select("vehicle_id")
    .eq("llm_processed", false)
    .gte("claim_density_score", 0.3)
    .order("claim_density_score", { ascending: false })
    .limit(batchSize * 20); // fetch extra to group by vehicle

  if (vehicleId) candidateQuery = candidateQuery.eq("vehicle_id", vehicleId);

  const { data: pendingRows, error: pendErr } = await candidateQuery;
  if (pendErr) return { error: pendErr.message, processed: 0 };

  // Group by vehicle
  const vehicleIds = [...new Set<string>((pendingRows || []).map((r: any) => String(r.vehicle_id)))].slice(0, batchSize);
  if (vehicleIds.length === 0) return { processed: 0, claims_total: 0, vehicles: 0, note: "No pending claims above threshold" };

  // Get vehicle context
  const { data: vehicles } = await supabase
    .from("vehicles")
    .select("id, year, make, model, vin, sale_price, is_public")
    .in("id", vehicleIds);

  const vehicleMap = new Map<string, any>((vehicles || []).map((v: any) => [v.id, v]));

  let totalClaims = 0;
  let totalProcessed = 0;
  let totalCostCents = 0;
  let vehiclesProcessed = 0;
  const errors: string[] = [];

  for (const vId of vehicleIds) {
    if (Date.now() - startTime > 45000) break; // time budget

    const vehicle = vehicleMap.get(vId);
    if (!vehicle || vehicle.is_public !== true) continue;

    // Get pending comments for this vehicle (above threshold, not yet processed)
    const { data: pendingComments } = await supabase
      .from("comment_claims_progress")
      .select("comment_id, claim_density_score")
      .eq("vehicle_id", vId)
      .eq("llm_processed", false)
      .gte("claim_density_score", 0.3)
      .order("claim_density_score", { ascending: false })
      .limit(50); // max 50 comments per vehicle per run

    if (!pendingComments || pendingComments.length === 0) continue;

    const commentIds = pendingComments.map((p: any) => p.comment_id);

    // Admit only sources this typed landing contract can cite, before spending.
    // Other source families need their own canonical source relation first.
    let fullComments: any[] | null = null;
    const { data: acComments } = await supabase
      .from("auction_comments")
      .select("id, vehicle_id, comment_text, author_username, is_seller, posted_at, bid_amount, source_url")
      .in("id", commentIds);

    if (acComments && acComments.length > 0) {
      fullComments = acComments.filter((comment: any) => {
        if (comment.vehicle_id !== vId || comment.bid_amount != null || !comment.posted_at) return false;
        try {
          const url = new URL(comment.source_url);
          return url.protocol === "https:" && ["bringatrailer.com", "www.bringatrailer.com"].includes(url.hostname)
            && !url.username && !url.password;
        } catch { return false; }
      });
    }

    if (!fullComments || fullComments.length === 0) continue;

    // Get existing field_evidence for this vehicle (so LLM knows what's already known)
    const { data: existingEvidence } = await supabase
      .from("field_evidence")
      .select("field_name")
      .eq("vehicle_id", vId)
      .limit(50);
    const existingFieldNames = [...new Set<string>((existingEvidence || []).map((e: any) => String(e.field_name)))];

    // Process in batches of commentsPerCall
    for (let i = 0; i < fullComments.length; i += commentsPerCall) {
      if (Date.now() - startTime > 45000) break;

      const batch = fullComments.slice(i, i + commentsPerCall);
      const vehicleCtx = {
        vehicle_id: vId,
        year: vehicle.year, make: vehicle.make, model: vehicle.model,
        vin: vehicle.vin, sale_price: vehicle.sale_price,
      };

      const prompt = buildClaimExtractionPrompt(vehicleCtx, batch, existingFieldNames);

      // Call LLM — try Kimi (fast), then Grok, then Gemini, then Sonnet 5.5
      let content = "";
      let costCents = 0;
      let modelUsed = "";

      // 0. Kimi k2-turbo (fast ~2s, OpenAI-compatible)
      const kimiKey = Deno.env.get("KIMI_API_KEY") || "";
      if (!content && kimiKey) {
        try {
          const resp = await fetch("https://api.moonshot.ai/v1/chat/completions", {
            method: "POST",
            headers: { "Content-Type": "application/json", "Authorization": `Bearer ${kimiKey}` },
            body: JSON.stringify({
              model: "kimi-k2-turbo-preview",
              temperature: 0.1,
              max_tokens: 4096,
              messages: [{ role: "user", content: prompt }],
            }),
          });
          if (resp.ok) {
            const data = await resp.json();
            content = data.choices?.[0]?.message?.content || "";
            // Strip markdown code blocks
            content = content.replace(/```(?:json)?\s*/gi, "").replace(/```\s*/g, "").trim();
            const inTok = data.usage?.prompt_tokens || 0;
            const outTok = data.usage?.completion_tokens || 0;
            costCents = (inTok * 0.02 + outTok * 0.02) / 1000; // estimated
            modelUsed = "kimi-k2-turbo";
          } else {
            const errBody = await resp.text().catch(() => "");
            errors.push(`Kimi ${resp.status}: ${errBody.slice(0, 150)}`);
          }
        } catch (e: any) { errors.push(`Kimi error: ${e.message}`); }
      }

      // 1. xAI Grok-3-Mini ($0.30/M in, $0.50/M out)
      const xaiKey = Deno.env.get("XAI_API_KEY") || "";
      if (!content && xaiKey) {
        try {
          const resp = await fetch("https://api.x.ai/v1/chat/completions", {
            method: "POST",
            headers: { "Content-Type": "application/json", "Authorization": `Bearer ${xaiKey}` },
            body: JSON.stringify({
              model: "grok-3-mini",
              temperature: 0.1,
              max_tokens: 4096,
              messages: [{ role: "user", content: prompt }],
            }),
          });
          if (resp.ok) {
            const data = await resp.json();
            content = data.choices?.[0]?.message?.content || "";
            const inTok = data.usage?.prompt_tokens || 0;
            const outTok = data.usage?.completion_tokens || 0;
            costCents = (inTok * 0.03 + outTok * 0.05) / 1000; // $0.30/$0.50 per M tokens
            modelUsed = "grok-3-mini";
          } else {
            const errBody = await resp.text().catch(() => "");
            errors.push(`Grok ${resp.status}: ${errBody.slice(0, 150)}`);
          }
        } catch (e: any) { errors.push(`Grok error: ${e.message}`); }
      }

      // 2. Gemini fallback (free)
      const googleKey = Deno.env.get("GEMINI_API_KEY") || Deno.env.get("GOOGLE_AI_API_KEY") || "";
      if (!content && googleKey) {
        try {
          const gemResp = await geminiFetch(
            `https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-lite-latest:generateContent?key=${googleKey}`,
            {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({
                contents: [{ parts: [{ text: prompt }] }],
                generationConfig: { temperature: 0.1, maxOutputTokens: 4096 },
              }),
            }
          , 'batch-comment-discovery');
          if (gemResp.ok) {
            const gd = await gemResp.json();
            content = gd.candidates?.[0]?.content?.parts?.[0]?.text || "";
            modelUsed = "gemini-flash-lite-latest";
            costCents = 0;
          } else {
            const gemErr = await gemResp.text().catch(() => "");
            errors.push(`Gemini ${gemResp.status}: ${gemErr.slice(0, 150)}`);
          }
        } catch (e: any) { errors.push(`Gemini error: ${e.message}`); }
      }

      // 3. Sonnet 5.5 fallback (the floor; sampling params are rejected by this model)
      if (!content && anthropicKey) {
        try {
          const resp = await fetch("https://api.anthropic.com/v1/messages", {
            method: "POST",
            headers: { "Content-Type": "application/json", "x-api-key": anthropicKey, "anthropic-version": "2023-06-01" },
            body: JSON.stringify({ model: "claude-sonnet-5-5", max_tokens: 4096, thinking: { type: "between_tools" }, messages: [{ role: "user", content: prompt }] }),
          });
          if (resp.ok) {
            const lr = await resp.json();
            content = lr.content?.[0]?.text || "";
            costCents = ((lr.usage?.input_tokens || 0) * 0.0002 + (lr.usage?.output_tokens || 0) * 0.001); // $2 / $10 per MTok
            modelUsed = "claude-sonnet-5-5";
          }
        } catch { /* ignore */ }
      }

      if (!content) {
        errors.push(`No LLM response for ${vId} batch ${i}`);
        continue;
      }

      // Parsing is not completion. Every covered comment must have all its
      // source-linked atoms persisted and read back before progress advances.
      const parsed = parseClaimResponse(content, batch);
      const landed = await landCommentClaims(supabase, {
        vehicleId: vId, comments: batch, claims: parsed.claims,
        processedCommentIds: parsed.processedCommentIds, commentErrors: parsed.commentErrors,
        modelUsed, costCents, promptVersion: "public_comment_atoms_v1",
      });
      errors.push(...parsed.parseErrors.slice(0, 3), ...landed.errors.slice(0, 3));
      totalClaims += landed.claims_total;
      totalProcessed += landed.comments_processed;
      totalCostCents += costCents;
    }

    vehiclesProcessed++;
  }

  // Self-chain if requested
  if (shouldContinue && totalProcessed > 0 && errors.length === 0 && Number(body._batch_num || 1) < 3) {
    const { count: remaining } = await supabase
      .from("comment_claims_progress")
      .select("id", { count: "exact", head: true })
      .eq("llm_processed", false)
      .gte("claim_density_score", 0.3);

    if ((remaining ?? 0) > 0) {
      fetch(`${supabaseUrl}/functions/v1/batch-comment-discovery`, {
        method: "POST",
        headers: { "Authorization": `Bearer ${serviceKey}`, "Content-Type": "application/json" },
        body: JSON.stringify({ mode: "extract_claims", batch_size: body.batch_size, vehicle_id: vehicleId,
          comments_per_call: Math.min(commentsPerCall, 10), _batch_num: Number(body._batch_num || 1) + 1, continue: true }),
      }).catch(e => console.error("[extract_claims] Chain failed:", e));
    }
  }

  return {
    vehicles: vehiclesProcessed,
    comments_processed: totalProcessed,
    claims_total: totalClaims,
    cost_cents: Math.round(totalCostCents * 100) / 100,
    errors: errors.slice(0, 10),
  };
}

// ═══════════════════════════════════════════════════
// MODE: QUESTION_CLASSIFY_LLM — Gemini Flash fallback for unclassified questions
// ═══════════════════════════════════════════════════

async function questionClassifyLlm(
  supabase: any, supabaseUrl: string, serviceKey: string, body: any
) {
  const batchSize = Math.min(body.batch_size || 200, 500);
  const shouldContinue = body.continue ?? false;
  const batchNum = body._batch_num || 1;
  const startTime = Date.now();

  const googleKey = Deno.env.get("GEMINI_API_KEY") || Deno.env.get("GOOGLE_AI_API_KEY") || "";
  if (!googleKey) throw new Error("GEMINI_API_KEY not configured for question_classify_llm");

  // Load taxonomy for system prompt
  const { data: taxonomy, error: taxErr } = await supabase
    .from("question_taxonomy")
    .select("id, l1_category, l2_subcategory, display_name, description")
    .order("l1_category");

  if (taxErr || !taxonomy?.length) {
    throw new Error("question_taxonomy empty or error. Run discover:questions first.");
  }

  // Build taxonomy reference for system prompt
  const taxonomyRef = taxonomy.map((t: any) =>
    `${t.id}: ${t.display_name} — ${t.description || ''}`
  ).join('\n');

  // Find unclassified questions (regex attempted but no l1 assigned)
  const { data: comments, error: fetchErr } = await supabase
    .from("auction_comments")
    .select("id, comment_text, vehicle_id")
    .eq("has_question", true)
    .is("question_primary_l1", null)
    .not("question_classified_at", "is", null) // Already attempted by regex
    .not("comment_text", "is", null)
    .limit(batchSize);

  if (fetchErr) return { error: fetchErr.message, classified: 0 };
  if (!comments?.length) {
    return { classified: 0, remaining: 0, batch_num: batchNum, note: "No unclassified questions remaining" };
  }

  console.log(`[question_classify_llm] Processing ${comments.length} questions, batch ${batchNum}`);

  // Process in sub-batches of 200 (Gemini context limit)
  let totalClassified = 0;
  let totalErrors = 0;
  const l1Counts: Record<string, number> = {};
  const errors: string[] = [];

  const subBatchSize = 200;
  for (let i = 0; i < comments.length; i += subBatchSize) {
    if (Date.now() - startTime > 45000) break; // Time budget

    const batch = comments.slice(i, i + subBatchSize);
    const questionBlock = batch
      .map((q: any, idx: number) => `[${idx + 1}] ${q.comment_text.substring(0, 300)}`)
      .join('\n');

    const prompt = `Classify each question into the taxonomy below. Return a JSON array.

TAXONOMY:
${taxonomyRef}

For each question, return:
[{"index": 1, "id": "l1.l2", "intent": "information_request|evidence_request|clarification|challenge|logistics|negotiation"}]

If a question doesn't fit any category, use "other.general" as the id.

Return ONLY the JSON array.

QUESTIONS:
${questionBlock}`;

    try {
      const resp = await geminiFetch(
        `https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-lite-latest:generateContent?key=${googleKey}`,
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            contents: [{ parts: [{ text: prompt }] }],
            generationConfig: { temperature: 0.1, maxOutputTokens: 8192 },
          }),
        }
      , 'batch-comment-discovery');

      if (!resp.ok) {
        const errText = await resp.text().catch(() => "");
        errors.push(`Gemini ${resp.status}: ${errText.slice(0, 150)}`);
        totalErrors++;
        continue;
      }

      const data = await resp.json();
      const raw = data.candidates?.[0]?.content?.parts?.[0]?.text || "";

      // Parse JSON
      const jsonMatch = raw.match(/\[[\s\S]*\]/);
      if (!jsonMatch) {
        errors.push(`No JSON in Gemini response for batch ${i}`);
        totalErrors++;
        continue;
      }

      let parsed: any[];
      try {
        parsed = JSON.parse(jsonMatch[0]);
      } catch {
        errors.push(`JSON parse failed for batch ${i}`);
        totalErrors++;
        continue;
      }

      // Update each classified comment
      const updatePromises: Promise<any>[] = [];
      for (const item of parsed) {
        const idx = (item.index || 0) - 1;
        if (idx < 0 || idx >= batch.length) continue;

        const comment = batch[idx];
        const taxId = item.id || "other.general";
        const parts = taxId.split(".");
        const l1 = parts[0] || null;
        const l2 = parts[1] || null;

        if (l1) {
          l1Counts[l1] = (l1Counts[l1] || 0) + 1;
          totalClassified++;

          updatePromises.push(
            supabase
              .from("auction_comments")
              .update({
                question_categories: [{
                  id: taxId, l1, l2, score: 1.0,
                  intent: item.intent || "information_request",
                }],
                question_primary_l1: l1,
                question_primary_l2: l2,
                question_classified_at: new Date().toISOString(),
                question_classify_method: "llm_gemini_v1",
              })
              .eq("id", comment.id)
          );
        }
      }

      // Execute updates in parallel (10 at a time)
      for (let u = 0; u < updatePromises.length; u += 10) {
        const results = await Promise.allSettled(updatePromises.slice(u, u + 10));
        for (const r of results) {
          if (r.status === "rejected" || r.value?.error) {
            errors.push(`Update: ${r.status === "rejected" ? r.reason : r.value.error.message}`);
          }
        }
      }
    } catch (e: any) {
      errors.push(`Batch ${i}: ${e.message?.slice(0, 100)}`);
      totalErrors++;
    }

    // Rate limit pause between sub-batches
    await new Promise(r => setTimeout(r, 4500));
  }

  // Estimate remaining
  const { count: remaining } = await supabase
    .from("auction_comments")
    .select("id", { count: "exact", head: true })
    .eq("has_question", true)
    .is("question_primary_l1", null)
    .not("question_classified_at", "is", null);

  // Self-chain
  if (shouldContinue && (remaining ?? 0) > 0 && totalClassified > 0) {
    fetch(`${supabaseUrl}/functions/v1/batch-comment-discovery`, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${serviceKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        mode: "question_classify_llm",
        batch_size: batchSize,
        continue: true,
        _batch_num: batchNum + 1,
      }),
    }).catch(e => console.error("[question_classify_llm] Chain failed:", e));
  }

  return {
    batch_num: batchNum,
    classified: totalClassified,
    errors_count: totalErrors,
    remaining: remaining ?? -1,
    l1_distribution: l1Counts,
    continued: shouldContinue && (remaining ?? 0) > 0 && totalClassified > 0,
    error_details: errors.slice(0, 10),
  };
}

function countFields(obj: any, depth = 0): number {
  if (depth > 5 || obj === null || obj === undefined) return 0;
  if (typeof obj !== "object") return 1;
  if (Array.isArray(obj)) return obj.reduce((s, i) => s + countFields(i, depth + 1), 0);
  return Object.values(obj).reduce((s: number, v) => s + countFields(v, depth + 1), 0);
}

function jsonResponse(data: any, status = 200) {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
