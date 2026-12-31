/**
 * DISCOVER FROM OBSERVATIONS
 *
 * Source-agnostic AI discovery. Analyzes observations from ANY source
 * to extract sentiment, themes, and structured data.
 *
 * Unlike discover-comment-data (BaT-specific), this works on:
 * - Auction comments (BaT, C&B, etc.)
 * - Forum posts (Rennlist, Pelican Parts)
 * - Social media mentions
 * - Any text observation
 *
 * POST /functions/v1/discover-from-observations
 * {
 *   "vehicle_id": "uuid",
 *   "kinds": ["comment", "social_mention"],  // optional filter
 *   "min_confidence": 0.5,                   // optional filter
 *   "discovery_types": ["sentiment", "themes", "market_signals"]
 * }
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import Anthropic from "npm:@anthropic-ai/sdk@0.39.0";
import { isServiceCaller, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { mustWrite } from '../_shared/writeResult.ts';
import { observationReader } from "./reader.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

interface DiscoveryInput {
  vehicle_id: string;
  kinds?: string[];
  min_confidence?: number;
  discovery_types?: string[];
  max_observations?: number;
  /** Bake-off only: one of ALLOWED_MODELS. Anything else uses DEFAULT_MODEL. */
  model?: string;
  /** Run the model and return its output and token usage without storing anything. */
  dry_run?: boolean;
}

const ALLOWED_MODELS = ["claude-sonnet-5-5", "claude-opus-5-5"];
const DEFAULT_MODEL = "claude-sonnet-5-5";

const SENTIMENT_PROMPT = `Analyze the sentiment and themes in these observations about a vehicle.

Observations (from various sources like auctions, forums, social media):
<observations>
{{OBSERVATIONS}}
</observations>

Extract:
1. Overall sentiment (positive/negative/mixed/neutral)
2. Sentiment score (-1.0 to 1.0)
3. Key themes mentioned (e.g., "condition concerns", "price discussion", "authenticity", "restoration quality")
4. Notable quotes that capture the sentiment
5. Red flags or concerns raised
6. Positive highlights mentioned

Respond in JSON:
{
  "overall_sentiment": "positive|negative|mixed|neutral",
  "sentiment_score": 0.0,
  "themes": [{"theme": "...", "frequency": 0, "sentiment": "..."}],
  "notable_quotes": ["..."],
  "red_flags": ["..."],
  "highlights": ["..."],
  "confidence": 0.0
}`;

const MARKET_SIGNALS_PROMPT = `Analyze these observations for market signals about this vehicle.

Observations:
<observations>
{{OBSERVATIONS}}
</observations>

Extract market intelligence:
1. Price expectations mentioned
2. Comparisons to similar vehicles
3. Market trend indicators (rising/falling interest)
4. Buyer/seller sentiment
5. Value factors mentioned (rarity, condition, provenance)

Respond in JSON:
{
  "price_mentions": [{"amount": 0, "context": "...", "source_type": "..."}],
  "comparisons": [{"vehicle": "...", "relationship": "...", "price_diff": "..."}],
  "market_trend": "rising|stable|falling|unclear",
  "demand_indicators": ["..."],
  "value_factors": [{"factor": "...", "impact": "positive|negative", "weight": 0.0}],
  "confidence": 0.0
}`;

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    projectSecretKey() ?? ""
  );

  const anthropic = new Anthropic({
    apiKey: Deno.env.get("ANTHROPIC_API_KEY") ?? ""
  });

  try {
    const input: DiscoveryInput = await req.json();

    if (!input.vehicle_id) {
      return new Response(JSON.stringify({ error: "vehicle_id required" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" }
      });
    }

    // Build query for observations: what whoever reads the stored result may read (reader.ts)
    const reader = await observationReader(input.vehicle_id, req.headers.get("Authorization"), await isServiceCaller(req));
    let query = reader
      .from("vehicle_observations_read")
      .select(`
        id,
        kind,
        observed_at,
        content_text,
        confidence_score,
        source:observation_sources(display_name, category)
      `)
      .eq("vehicle_id", input.vehicle_id)
      .eq("is_superseded", false)
      .not("content_text", "is", null)
      .order("observed_at", { ascending: false });

    if (input.kinds?.length) {
      query = query.in("kind", input.kinds);
    }

    if (input.min_confidence) {
      query = query.gte("confidence_score", input.min_confidence);
    }

    query = query.limit(input.max_observations || 200);

    const { data: observations, error: obsError } = await query;

    if (obsError) {
      throw new Error(`Failed to fetch observations: ${obsError.message}`);
    }

    if (!observations?.length) {
      return new Response(JSON.stringify({
        success: true,
        message: "No observations found for this vehicle",
        discoveries: []
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // Format observations for prompts
    const formattedObs = observations.map((o: any) => {
      const source = o.source?.display_name || "Unknown";
      const category = o.source?.category || "unknown";
      const date = new Date(o.observed_at).toLocaleDateString();
      return `[${source} (${category}) - ${date}]: ${o.content_text}`;
    }).join("\n\n");

    const discoveryTypes = input.discovery_types || ["sentiment"];
    const model = ALLOWED_MODELS.includes(input.model ?? "") ? input.model! : DEFAULT_MODEL;
    const dryRun = input.dry_run === true;
    const usage = { input_tokens: 0, output_tokens: 0, calls: 0 };
    const skipped: string[] = [];
    // A stored discovery over the same number of observations is current: no second paid call.
    const isCurrent = async (type: string) => {
      if (dryRun) return false;
      const { data } = await supabase.from("observation_discoveries")
        .select("observation_count").eq("vehicle_id", input.vehicle_id).eq("discovery_type", type)
        .order("discovered_at", { ascending: false }).limit(1).maybeSingle();
      if (data?.observation_count !== observations.length) return false;
      skipped.push(type);
      return true;
    };
    const discoveries: any[] = [];
    const observationIds = observations.map((o: any) => o.id);
    const sourceCategories = [...new Set(observations.map((o: any) => o.source?.category).filter(Boolean))];

    // Run sentiment discovery
    if (discoveryTypes.includes("sentiment") && !(await isCurrent("sentiment"))) {
      const prompt = SENTIMENT_PROMPT.replace("{{OBSERVATIONS}}", formattedObs);

      const response = await anthropic.messages.create({
        model,
        max_tokens: 4000,
        ...(model === "claude-sonnet-5-5" ? { thinking: { type: "between_tools" } } : {}),
        messages: [{ role: "user", content: prompt }]
      } as any) as any;
      usage.input_tokens += response.usage.input_tokens;
      usage.output_tokens += response.usage.output_tokens;
      usage.calls++;

      const content = response.content.find((b: any) => b.type === "text") ?? response.content[0];
      if (content.type === "text") {
        try {
          // Extract JSON from response
          const jsonMatch = content.text.match(/\{[\s\S]*\}/);
          if (jsonMatch) {
            const sentimentData = JSON.parse(jsonMatch[0]);

            // Store discovery
            const { data: discovery } = dryRun ? { data: null } : await supabase
              .from("observation_discoveries")
              .insert({
                vehicle_id: input.vehicle_id,
                observation_ids: observationIds,
                observation_count: observations.length,
                source_categories: sourceCategories,
                date_range_start: observations[observations.length - 1]?.observed_at,
                date_range_end: observations[0]?.observed_at,
                discovery_type: "sentiment",
                raw_extraction: sentimentData,
                confidence_score: sentimentData.confidence || 0.7,
                model_used: model,
                prompt_version: "v1"
              })
              .select()
              .single();

            discoveries.push({
              type: "sentiment",
              data: sentimentData,
              discovery_id: discovery?.id
            });
          }
        } catch (e) {
          console.error("Failed to parse sentiment response:", e);
        }
      }
    }

    // Run market signals discovery
    if (discoveryTypes.includes("market_signals") && !(await isCurrent("market_signals"))) {
      const prompt = MARKET_SIGNALS_PROMPT.replace("{{OBSERVATIONS}}", formattedObs);

      const response = await anthropic.messages.create({
        model,
        max_tokens: 4000,
        ...(model === "claude-sonnet-5-5" ? { thinking: { type: "between_tools" } } : {}),
        messages: [{ role: "user", content: prompt }]
      } as any) as any;
      usage.input_tokens += response.usage.input_tokens;
      usage.output_tokens += response.usage.output_tokens;
      usage.calls++;

      const content = response.content.find((b: any) => b.type === "text") ?? response.content[0];
      if (content.type === "text") {
        try {
          const jsonMatch = content.text.match(/\{[\s\S]*\}/);
          if (jsonMatch) {
            const marketData = JSON.parse(jsonMatch[0]);

            const { data: discovery } = dryRun ? { data: null } : await supabase
              .from("observation_discoveries")
              .insert({
                vehicle_id: input.vehicle_id,
                observation_ids: observationIds,
                observation_count: observations.length,
                source_categories: sourceCategories,
                date_range_start: observations[observations.length - 1]?.observed_at,
                date_range_end: observations[0]?.observed_at,
                discovery_type: "market_signals",
                raw_extraction: marketData,
                confidence_score: marketData.confidence || 0.6,
                model_used: model,
                prompt_version: "v1"
              })
              .select()
              .single();

            discoveries.push({
              type: "market_signals",
              data: marketData,
              discovery_id: discovery?.id
            });
          }
        } catch (e) {
          console.error("Failed to parse market signals response:", e);
        }
      }
    }

    // Mark observations as processed
    if (!dryRun && usage.calls > 0) mustWrite('vehicle_observations update', await supabase
      .from("vehicle_observations")
      .update({ is_processed: true })
      .in("id", observationIds));

    return new Response(JSON.stringify({
      success: true,
      vehicle_id: input.vehicle_id,
      observations_analyzed: observations.length,
      source_categories: sourceCategories,
      model, dry_run: dryRun, usage, skipped_current: skipped,
      discoveries
    }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });

  } catch (e: any) {
    console.error("Error:", e);
    // Out of API credit is a known state, not a failure: answer 200 so the caller's logs stay clean.
    if (/credit balance/i.test(String(e?.message))) {
      return new Response(JSON.stringify({ success: false, skipped: "api_credit_exhausted" }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" }
      });
    }
    return new Response(JSON.stringify({ error: e.message }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" }
    });
  }
});
