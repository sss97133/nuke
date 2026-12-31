/**
 * API v1 - VIN Lookup Endpoint
 *
 * One-call vehicle profile by VIN: core fields + valuation + counts + images.
 * GET /v1/vin/{vin}
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { authenticateRequest, logApiUsage, reportUsage } from "../_shared/apiUsage.ts";
import { decodeOneVin } from "../_shared/nhtsa-vin.ts";
import { decodeVin as decodeVinLocally } from "../_shared/vin-decoder.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { maskOwnerMoney } from "../_shared/ownerMoney.ts";
import { requestedVin } from "./vinRequest.ts";
import { readEstimateCurrent } from "../_shared/nukeEstimateCurrent.ts";
import { jsonForReader, ownClosedRows, textForReader, vehicleReader } from "../_shared/vehicleReader.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-api-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

function jsonResponse(data: any, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(reportUsage(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  if (req.method !== "GET" && req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const supabaseKey = projectSecretKey()!;
    const supabase = createClient(supabaseUrl, supabaseKey);

    // Authenticate
    const auth = await authenticateRequest(req, supabase, { endpoint: 'vin-lookup' });
    if (auth.error || !auth.userId) {
      return jsonResponse({ error: auth.error || "Authentication required" }, auth.status || 401);
    }
    const userId = auth.userId;
    const isServiceRole = auth.isServiceRole;

    // The VIN: GET path segment, or POST body {"vin"} (the MCP decode_vin tool's shape).
    const url = new URL(req.url);
    const body = req.method === "POST" ? await req.json().catch(() => null) : null;
    const vin = requestedVin(req.method, url.pathname, body);

    if (!vin || vin.length < 5) {
      return jsonResponse({ error: "VIN is required. Use GET /api-v1-vin-lookup/{vin} or POST {\"vin\": \"...\"}" }, 400);
    }

    // Resolve VIN → id through find_vehicle_by_vin (SQL, STABLE), which
    // filters on upper(btrim(vin)) and so uses idx_vehicles_vin_norm_trim.
    // A plain vin = $1 has no usable index (every vin index is partial or an
    // expression), so both ilike and eq sequential-scanned ~1.1M rows and a
    // miss hit the 10 s statement_timeout. Measured 2026-10-06, EXPLAIN:
    // eq → statement timeout; upper(vin) = $1 → Index Scan, 0.5 ms.
    const { data: vehicleId, error: resolveError } = await supabase
      .rpc("find_vehicle_by_vin", { p_vin: vin });
    // A car this caller may not see answers as one Nuke does not hold.
    const reader = vehicleId ? await vehicleReader(supabase, auth, vehicleId) : null;

    if (resolveError || !vehicleId || !reader) {
      // Nuke holds no record for this VIN. Answer with a cited factory decode
      // instead of a bare 404: NHTSA vPIC for 17-character VINs, the local
      // WMI/year-code decoder for pre-1981 VINs or when NHTSA is unreachable.
      // held:false tells the caller these are reference facts, not testimony.
      const cleanVin = vin.trim().toUpperCase();
      if (cleanVin.length === 17) {
        try {
          const nhtsa = await decodeOneVin(cleanVin);
          if (nhtsa) {
            return jsonResponse({
              data: null,
              held: false,
              vin: cleanVin,
              decode: nhtsa.fields,
              source: { ...nhtsa.source, error_code: nhtsa.error_code, error_text: nhtsa.error_text, trust: "T1 reference (manufacturer filing)" },
            });
          }
        } catch (e) {
          console.warn("[vin-lookup] NHTSA decode failed:", e instanceof Error ? e.message : String(e));
        }
      }
      const local = decodeVinLocally(cleanVin);
      if (local.year || local.make || local.manufacturer) {
        const { is_pre_1981, ...fields } = local;
        return jsonResponse({
          data: null,
          held: false,
          vin: cleanVin,
          decode: Object.fromEntries(Object.entries(fields).filter(([, v]) => v !== null && v !== "")),
          source: { name: "Nuke vin-decoder", method: is_pre_1981 ? "pre-1981 WMI/year-code tables" : "WMI/year-code tables", trust: "T3 heuristic" },
        });
      }
      return jsonResponse({ error: "Vehicle not found for VIN", vin }, 404);
    }

    const { data: vehicle, error: vehicleError } = await supabase
      .from("vehicles")
      .select(`
        id, year, make, model, trim, series, vin, mileage,
        color, interior_color, transmission, engine_type, engine_displacement,
        drivetrain, body_style, sale_price, purchase_price, description,
        is_public, created_at, updated_at, owner_id, primary_image_url
      `)
      .eq("id", vehicleId)
      .maybeSingle();

    if (vehicleError || !vehicle) {
      return jsonResponse({ error: "Vehicle not found for VIN", vin }, 404);
    }

    const observationsIn = (db: any) =>
      db
        .from("vehicle_observations")
        .select("id, kind, structured_data, confidence, confidence_score, observed_at, source_url")
        .eq("vehicle_id", vehicle.id)
        .eq("is_superseded", false)
        .order("observed_at", { ascending: false });

    // Run parallel queries for FULL intelligence
    const [
      valuationResult,
      listingCountResult,
      observationsResult,
      own,
      imagesResult,
      commentDiscoveriesResult,
      descriptionDiscoveriesResult,
      imageCountResult,
    ] = await Promise.all([
      // Valuation (nuke_estimates) — full row including signal_weights
      reader.db
        .from("nuke_estimates")
        .select("*")
        .eq("vehicle_id", vehicle.id)
        .maybeSingle(),

      // Listing count (vehicle_events)
      reader.db
        .from("vehicle_events")
        .select("id", { count: "exact", head: true })
        .eq("vehicle_id", vehicle.id),

      // All observations — the full intelligence layer
      observationsIn(reader.db),

      // What the caller sent about a car that is not theirs, beside what everyone reads
      ownClosedRows<any>(supabase, reader, auth, observationsIn),

      // First 5 images
      reader.db
        .from("vehicle_images")
        .select("id, image_url, image_type, category, is_primary")
        .eq("vehicle_id", vehicle.id)
        .order("is_primary", { ascending: false })
        .order("position", { ascending: true })
        .limit(5),

      // Comment discoveries — community intelligence. This and the next are read with the service key and masked below:
      // the row policy withholds a reading that holds a contact, and a stranger keeps the rest of it.
      supabase
        .from("comment_discoveries")
        .select("overall_sentiment, sentiment_score, comment_count, total_fields, raw_extraction, data_quality_score")
        .eq("vehicle_id", vehicle.id)
        .order("discovered_at", { ascending: false })
        .limit(1)
        .maybeSingle(),

      // Description discoveries — extracted specs
      supabase
        .from("description_discoveries")
        .select("raw_extraction, keys_found, total_fields")
        .eq("vehicle_id", vehicle.id)
        .order("discovered_at", { ascending: false })
        .limit(1)
        .maybeSingle(),

      // Total image count
      reader.db
        .from("vehicle_images")
        .select("id", { count: "exact", head: true })
        .eq("vehicle_id", vehicle.id),
    ]);

    // Without everyone's rows the count and the newest of each kind would look right and be wrong.
    if (observationsResult.error) throw new Error(`reading the car's observations failed: ${observationsResult.error.message}`);

    // Build observations index by kind
    const observations: Record<string, any> = {};
    const all: any[] = [...own, ...(observationsResult.data || [])]
      .sort((a, b) => Date.parse(b.observed_at) - Date.parse(a.observed_at));
    for (const obs of all) {
      if (!observations[obs.kind]) {
        observations[obs.kind] = obs;
      }
    }

    // Only what is returned is masked: the first observation of each kind and the two extractions. The caller's own words are not.
    const theirs = new Set(own.map((r) => r.id));
    const kinds = Object.keys(observations).filter((k) => !theirs.has(observations[k].id));
    const [insights, extracted, ...masked] = await jsonForReader(supabase, reader, [
      commentDiscoveriesResult.data?.raw_extraction ?? null,
      descriptionDiscoveriesResult.data?.raw_extraction ?? null,
      ...kinds.map((k) => observations[k].structured_data),
    ]);
    kinds.forEach((k, i) => { observations[k] = { ...observations[k], structured_data: masked[i] }; });

    // Owner money is owner-only (#1164): the owner and the service role keep purchase_price, every other API
    // key gets null.
    const response = {
      data: {
        ...maskOwnerMoney(vehicle, userId, isServiceRole),
        description: await textForReader(supabase, reader, vehicle.description),
        valuation: (await readEstimateCurrent(supabase, vehicle.id)) ?? valuationResult.data ?? null,
        counts: {
          listings: listingCountResult.count || 0,
          observations: all.length,
          images: imageCountResult.count || 0,
          comments: commentDiscoveriesResult.data?.comment_count || 0,
        },
        images: imagesResult.data || [],
        // The full intelligence layer
        intelligence: {
          observations,
          community: commentDiscoveriesResult.data ? {
            sentiment: commentDiscoveriesResult.data.overall_sentiment,
            sentiment_score: commentDiscoveriesResult.data.sentiment_score,
            comment_count: commentDiscoveriesResult.data.comment_count,
            data_quality: commentDiscoveriesResult.data.data_quality_score,
            insights,
          } : null,
          description: extracted || null,
        },
      },
    };

    // Log API usage
    await logApiUsage(req, supabase, userId, "vin-lookup", "get", vehicle.id);

    return jsonResponse(response);

  } catch (error: any) {
    console.error("API error:", error);
    return jsonResponse(
      { error: "Internal server error", details: error instanceof Error ? error.message : String(error) },
      500
    );
  }
}));

// authenticateRequest and logApiUsage imported from _shared/apiUsage.ts
