/**
 * API v1 - Signal Score Endpoint
 *
 * Returns the heat score of a vehicle. The model estimate and everything worked out from it (deal score and label,
 * value range, price against the market, comp count, weights, confidence) is withheld and answers null: measured
 * 2026-12-31 on 816 public cars with a trusted sale, it misses the sale by 34% at the median. The stored rows are kept.
 *
 * Supports lookup by vehicle_id or VIN.
 *
 * Authentication: Bearer token (Supabase JWT) or API key (nk_live_...)
 *
 * GET /api-v1-signal?vehicle_id=<uuid>
 * GET /api-v1-signal?vin=<vin>
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { authenticateRequest, reportUsage } from "../_shared/apiUsage.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { vehicleIdForVin, vehicleReader } from "../_shared/vehicleReader.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-api-key",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
};

function jsonResponse(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// The estimate's fields, kept in the answer as null.
const WITHHELD = {
  deal_score: null,
  deal_score_label: null,
  estimated_value: null,
  value_low: null,
  value_high: null,
  price_vs_market: null,
  comp_count: null,
  signal_weights: null,
  confidence: null,
  model_version: null,
  computed_on_demand: false,
  withheld_reason: "The model estimate misses recorded sales by about a third at the median, so it and the fields worked out from it are not given.",
};

// ── Main handler ──────────────────────────────────────────────────────────

Deno.serve(reportUsage(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  if (req.method !== "GET") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!);

    const auth = await authenticateRequest(req, supabase, { endpoint: 'signal' });
    if (auth.error || !auth.userId) {
      return jsonResponse({ error: auth.error || "Authentication required" }, auth.status || 401);
    }
    const userId = auth.userId;

    const url = new URL(req.url);
    const vehicleId = url.searchParams.get("vehicle_id");
    const vin = url.searchParams.get("vin");

    if (!vehicleId && !vin) {
      return jsonResponse({ error: "Either vehicle_id or vin is required" }, 400);
    }

    // Resolve vehicle_id from VIN
    let resolvedVehicleId = vehicleId;
    if (!resolvedVehicleId && vin) {
      resolvedVehicleId = await vehicleIdForVin(supabase, vin);
      if (!resolvedVehicleId || !(await vehicleReader(supabase, auth, resolvedVehicleId))) {
        return jsonResponse({ error: `Vehicle not found for VIN: ${vin}` }, 404);
      }
    } else if (!(await vehicleReader(supabase, auth, resolvedVehicleId!))) {
      return jsonResponse({ error: "Vehicle not found" }, 404);
    }

    // Heat comes from activity, not from the estimate.
    const { data: heat, error: heatError } = await supabase
      .from("nuke_estimates")
      .select("heat_score, heat_score_label, calculated_at, is_stale")
      .eq("vehicle_id", resolvedVehicleId!)
      .maybeSingle();
    if (heatError) throw heatError;

    return jsonResponse({
      data: {
        vehicle_id: resolvedVehicleId,
        heat_score: heat?.heat_score != null ? Number(heat.heat_score) : null,
        heat_score_label: heat?.heat_score_label ?? null,
        ...WITHHELD,
        calculated_at: heat?.calculated_at ?? null,
        is_stale: heat?.is_stale ?? null,
      },
    });
  } catch (err) {
    console.error("[api-v1-signal] Error:", err);
    return jsonResponse({ error: "Internal server error" }, 500);
  }
}));

// authenticateRequest imported from _shared/apiUsage.ts
