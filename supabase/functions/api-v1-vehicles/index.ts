// Redeployed 2026-10-07 (lead skylar-64): the deployed bundle dated 2026-04-12 booted (function_logs 'booted' 23-29 ms) but
// never answered a GET (no function_edge_logs row within 15 s) while api-v1-vehicle-auction answered 401 in 0.3 s with the
// same _shared/apiKeyAuth.ts; rate_limits is 473 rows with no lock waiters. This commit changes no behavior; it makes CI
// deploy the current source so the probe measures today's code. Probe: curl -sS -o /dev/null -w '%{http_code} %{time_total}s' --max-time 15 <function url>
/**
 * API v1 - Vehicles Endpoint
 *
 * RESTful vehicle management API for external integrations.
 * Supports: GET (list/show), POST (create), PATCH (update)
 *
 * Authentication: Bearer token (Supabase JWT) or API key
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { authenticateRequest, logApiUsage, reportUsage } from "../_shared/apiUsage.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { maskOwnerMoney } from "../_shared/ownerMoney.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-api-key",
  "Access-Control-Allow-Methods": "GET, POST, PATCH, DELETE, OPTIONS",
};

interface VehicleInput {
  year?: number;
  make?: string;
  model?: string;
  trim?: string;
  series?: string;
  vin?: string;
  mileage?: number;
  color?: string;
  interior_color?: string;
  transmission?: string;
  engine_type?: string;
  drivetrain?: string;
  body_style?: string;
  purchase_price?: number;
  description?: string;
  is_public?: boolean;
}

const ANON_LIMITS = { perIpPerMinute: 30, perIpPerHour: 300, allPerMinute: 600 };

/** What an anonymous caller may see of a public vehicle, by name: no owner identity, owner money or deletion clock. */
const PUBLIC_FIELDS = new Set([
  "id", "year", "make", "model", "trim", "series", "vin", "mileage", "color", "interior_color", "transmission",
  "engine_type", "engine_displacement", "drivetrain", "body_style", "sale_price", "description", "is_public",
  "created_at", "updated_at", "primary_image_url", "discovery_url", "data_quality_score",
]);
function publicRow(row: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(Object.entries(row).filter(([k]) => PUBLIC_FIELDS.has(k)));
}

Deno.serve(reportUsage(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const supabaseKey = projectSecretKey()!;
    const supabase = createClient(supabaseUrl, supabaseKey);

    const url = new URL(req.url);
    // This source view reuses the canonical service-key verifier, including rotated
    // keys on apikey. Other API paths keep their existing authentication unchanged.
    let sourceService: Awaited<ReturnType<typeof authenticateRequest>> | undefined;
    if (url.searchParams.has("source_url") && [req.headers.get("apikey"), req.headers.get("Authorization")?.replace(/^Bearer /, "")]
      .some(value => value?.startsWith("sb_secret_"))) {
      const { authenticateWriter } = await import("../_shared/writeGuard.ts");
      const checked = await authenticateWriter(req);
      if (checked.ok && checked.caller.kind === "service_role") sourceService = { userId: "service-role", isServiceRole: true };
      else if (!checked.ok) return new Response(JSON.stringify({ error: "Invalid or missing authentication" }),
        { status: checked.status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    // User JWTs and API keys retain the existing atomic rate-limiting path.
    // A GET with no credential reads public, undeleted vehicles without owner fields, under anonymous limits.
    const readsOnly = req.method === "GET" && !url.searchParams.has("source_url");
    const auth = sourceService ?? await authenticateRequest(req, supabase,
      { endpoint: 'vehicles', ...(readsOnly ? { anonymous: ANON_LIMITS } : {}) });
    if (auth.error || (!auth.userId && !auth.anonymous)) {
      return new Response(
        JSON.stringify({ error: auth.error || "Authentication required" }),
        { status: auth.status || 401, headers: { ...corsHeaders, ...auth.headers, "Content-Type": "application/json" } }
      );
    }
    const anonymous = auth.anonymous === true;
    const userId = auth.userId ?? "anonymous";
    const isServiceRole = auth.isServiceRole;

    if (url.searchParams.has("source_url")) {
      if (req.method !== "GET") return new Response(JSON.stringify({ error: "Source profiles are read-only" }),
        { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      if (url.searchParams.getAll("source_url").length !== 1 || url.searchParams.getAll("capture_id").length > 1
        || !/\/(?:api-v1-vehicles|vehicles)\/?$/.test(url.pathname)) return new Response(
        JSON.stringify({ error: "Select one source URL without a physical vehicle ID" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      const { readSourceProfile } = await import("./sourceProfile.ts");
      const deadline = AbortSignal.any([req.signal, AbortSignal.timeout(10000)]);
      const sourceDb = createClient(supabaseUrl, supabaseKey, { global: { fetch: (supabaseUrlOrRequest, init) => {
        const target = new URL(supabaseUrlOrRequest instanceof Request ? supabaseUrlOrRequest.url : String(supabaseUrlOrRequest));
        if (target.origin !== new URL(supabaseUrl).origin || !/^\/(rest|storage)\/v1\//.test(target.pathname))
          throw Error("Unexpected source profile SDK target");
        return fetch(supabaseUrlOrRequest, { ...init, signal: deadline });
      } } });
      const answer = await readSourceProfile(sourceDb, url.searchParams.get("source_url") ?? "", url.searchParams.get("capture_id"));
      return new Response(JSON.stringify(answer.body), {
        status: answer.status, headers: { ...corsHeaders, ...auth.headers, "Content-Type": "application/json", "Cache-Control": "no-store" },
      });
    }
    const pathParts = url.pathname.split('/').filter(Boolean);
    const lastPart = pathParts[pathParts.length - 1];
    const secondToLast = pathParts[pathParts.length - 2];

    // Detect /by-vin/:vin route
    const isByVinRoute = secondToLast === 'by-vin' || lastPart === 'by-vin';
    const vinParam = secondToLast === 'by-vin' ? lastPart : null;

    const vehicleId = lastPart && lastPart !== 'api-v1-vehicles' && lastPart !== 'by-vin' ? lastPart : null;
    const isSpecificVehicle = !!vehicleId && !isByVinRoute;

    // GET /api/v1/vehicles/by-vin/:vin - Look up vehicle(s) by VIN
    if (req.method === "GET" && isByVinRoute) {
      if (!vinParam) {
        return new Response(
          JSON.stringify({ error: "VIN is required. Use GET /api-v1-vehicles/by-vin/{vin}" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const vinClean = vinParam.trim().toUpperCase();

      // Support both exact 17-char VINs and partial VINs (at least 5 chars)
      if (vinClean.length < 5) {
        return new Response(
          JSON.stringify({ error: "VIN must be at least 5 characters" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const isExactVin = vinClean.length === 17;
      if (anonymous && !isExactVin) {
        return new Response(
          JSON.stringify({ error: "Partial VIN search needs an API key; anonymous callers can look up a full 17-character VIN" }),
          { status: 401, headers: { ...corsHeaders, ...auth.headers, "Content-Type": "application/json" } }
        );
      }

      let data: any[] | null;
      let error: any;

      if (isExactVin) {
        // Exact 17-char VIN: btree index handles this fine
        const result = await supabase
          .from("vehicles")
          .select(`
            id, year, make, model, trim, series, vin, mileage,
            color, interior_color, transmission, engine_type,
            drivetrain, body_style, sale_price, is_public,
            created_at, updated_at, primary_image_url, discovery_url
          `)
          .eq("is_public", true)
          .is("deleted_at", null)
          .ilike("vin", vinClean)
          .limit(10);
        data = result.data;
        error = result.error;
      } else {
        // Partial VIN: use RPC which writes lower(vin) LIKE lower('%...%')
        // This correctly uses the vehicles_vin_trgm_idx trigram index
        // (plain ILIKE causes the planner to pick btree → seq scan timeout)
        const result = await supabase.rpc("search_vehicles_by_partial_vin", {
          partial_vin: vinClean,
          row_limit: 10,
        });
        data = result.data;
        error = result.error;
      }

      if (error) throw error;

      if (!data || data.length === 0) {
        return new Response(
          JSON.stringify({ error: "No vehicles found for VIN", vin: vinClean, data: [] }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // For exact VIN hit, return enriched single result
      const single = isExactVin && data.length === 1;
      const response = single
        ? { data: data[0], vin: vinClean }
        : { data, vin: vinClean, count: data.length };

      return new Response(
        JSON.stringify(response),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // GET /api/v1/vehicles - List vehicles
    // GET /api/v1/vehicles/:id - Get single vehicle
    if (req.method === "GET") {
      if (isSpecificVehicle) {
        // Get single vehicle
        const { data, error } = await supabase
          .from("vehicles")
          .select(`
            id, year, make, model, trim, series, vin, mileage,
            color, interior_color, transmission, engine_type, engine_displacement,
            drivetrain, body_style, sale_price, purchase_price, description,
            is_public, deleted_at, created_at, updated_at, owner_id, primary_image_url
          `)
          .eq("id", vehicleId)
          .maybeSingle();

        if (error || !data) {
          return new Response(
            JSON.stringify({ error: "Vehicle not found" }),
            { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }

        // Check access (owner, public, or service role). Anonymous: public and undeleted only, as not found otherwise.
        if (anonymous && (!data.is_public || data.deleted_at)) {
          return new Response(
            JSON.stringify({ error: "Vehicle not found" }),
            { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        if (!isServiceRole && data.owner_id !== userId && !data.is_public) {
          return new Response(
            JSON.stringify({ error: "Access denied" }),
            { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }

        // Owner money is owner-only, as in vehicle_owner_books (#1164): a public vehicle is visible to any
        // caller, but its purchase_price is not. The owner and the service role keep it; everyone else gets null.
        return new Response(
          JSON.stringify({ data: anonymous ? publicRow(data) : maskOwnerMoney(data, userId, isServiceRole) }),
          { headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      } else {
        // List vehicles
        const rawPage = parseInt(url.searchParams.get("page") || "1", 10);
        const rawLimit = parseInt(url.searchParams.get("limit") || "20", 10);
        const page = Math.max(1, isNaN(rawPage) ? 1 : rawPage);
        const limit = Math.max(1, Math.min(isNaN(rawLimit) ? 20 : rawLimit, 100));
        const offset = (page - 1) * limit;
        const mine = url.searchParams.get("mine") === "true";

        // Filter parameters
        const makeFilter = url.searchParams.get("make");
        const modelFilter = url.searchParams.get("model");
        const yearFilter = url.searchParams.get("year");
        const yearMinFilter = url.searchParams.get("year_min");
        const yearMaxFilter = url.searchParams.get("year_max");
        const vinFilter = url.searchParams.get("vin");
        const priceMinFilter = url.searchParams.get("price_min");
        const priceMaxFilter = url.searchParams.get("price_max");
        const transmissionFilter = url.searchParams.get("transmission");
        const mileageMaxFilter = url.searchParams.get("mileage_max");
        const sortBy = url.searchParams.get("sort") || "data_quality_score";
        const sortDir = url.searchParams.get("sort_dir") === "asc";
        const allowedSortFields = ["created_at", "year", "sale_price", "mileage", "updated_at", "data_quality_score"];
        const safeSortBy = allowedSortFields.includes(sortBy) ? sortBy : "data_quality_score";

        let query = supabase
          .from("vehicles")
          .select(`
            id, year, make, model, trim, series, vin, mileage,
            color, transmission, body_style, sale_price,
            purchase_price, is_public, created_at, owner_id, primary_image_url,
            data_quality_score
          `, { count: "estimated" })
          // Filter stub vehicles (no year/make/model) from inventory listings
          .not("year", "is", null)
          .not("make", "is", null)
          .not("model", "is", null);

        if (anonymous) {
          if (mine) {
            return new Response(
              JSON.stringify({ error: "mine=true needs a signed-in caller or an API key" }),
              { status: 401, headers: { ...corsHeaders, ...auth.headers, "Content-Type": "application/json" } }
            );
          }
          query = query.eq("is_public", true).is("deleted_at", null);
        } else if (mine && !isServiceRole) {
          query = query.eq("owner_id", userId);
        } else if (isServiceRole) {
          // Service role: show all public vehicles (no owner filter)
          query = query.eq("is_public", true);
        } else {
          const safeUserId = String(userId || '').replace(/[",().\\]/g, '');
          query = query.or(`owner_id.eq."${safeUserId}",is_public.eq.true`);
        }

        // Apply filters — these were entirely missing (P0 bug: ?make=Porsche was ignored)
        if (makeFilter) query = query.ilike("make", `%${makeFilter}%`);
        if (modelFilter) query = query.ilike("model", `%${modelFilter}%`);
        if (yearFilter) {
          const year = parseInt(yearFilter, 10);
          if (!isNaN(year)) query = query.eq("year", year);
        }
        if (yearMinFilter) {
          const yearMin = parseInt(yearMinFilter, 10);
          if (!isNaN(yearMin)) query = query.gte("year", yearMin);
        }
        if (yearMaxFilter) {
          const yearMax = parseInt(yearMaxFilter, 10);
          if (!isNaN(yearMax)) query = query.lte("year", yearMax);
        }
        if (vinFilter) {
          const cleanVin = vinFilter.trim().toUpperCase();
          if (cleanVin.length === 17) {
            query = query.eq("vin", cleanVin);
          } else {
            query = query.ilike("vin", `%${cleanVin}%`);
          }
        }
        if (priceMinFilter) {
          const priceMin = parseFloat(priceMinFilter);
          if (!isNaN(priceMin)) query = query.gte("sale_price", priceMin);
        }
        if (priceMaxFilter) {
          const priceMax = parseFloat(priceMaxFilter);
          if (!isNaN(priceMax)) query = query.lte("sale_price", priceMax);
        }
        if (transmissionFilter) query = query.ilike("transmission", `%${transmissionFilter}%`);
        if (mileageMaxFilter) {
          const mileageMax = parseInt(mileageMaxFilter, 10);
          if (!isNaN(mileageMax)) query = query.lte("mileage", mileageMax);
        }

        const { data, error, count } = await query
          .order(safeSortBy, { ascending: sortDir, nullsFirst: false })
          .range(offset, offset + limit - 1);

        if (error) {
          throw error;
        }

        // Owner money is owner-only (#1164): keep purchase_price on the caller's own rows, null it on the
        // public rows this list also returns.
        const masked = (data || []).map((row: Record<string, unknown>) =>
          anonymous ? publicRow(row) : maskOwnerMoney(row, userId, isServiceRole));

        return new Response(
          JSON.stringify({
            data: masked,
            vehicles: masked,
            pagination: {
              page,
              limit,
              total: count,
              pages: Math.ceil((count || 0) / limit),
            },
          }),
          { headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
    }

    // POST /api/v1/vehicles - Create vehicle
    if (req.method === "POST") {
      if (isServiceRole) {
        return new Response(
          JSON.stringify({ error: "Service role keys are read-only. Use a user API key for write operations." }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
      let body: VehicleInput;
      try {
        body = await req.json();
      } catch {
        return new Response(
          JSON.stringify({ error: "Invalid JSON in request body" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // Validate required fields
      if (!body.year && !body.make && !body.model && !body.vin) {
        return new Response(
          JSON.stringify({ error: "At least one of year, make, model, or vin is required" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const { data, error } = await supabase
        .from("vehicles")
        .insert({
          year: body.year,
          make: body.make,
          model: body.model,
          vin: body.vin,
          mileage: body.mileage,
          color: body.color,
          interior_color: body.interior_color,
          transmission: body.transmission,
          engine_type: body.engine_type,
          drivetrain: body.drivetrain,
          body_style: body.body_style,
          purchase_price: body.purchase_price,
          description: body.description,
          is_public: body.is_public ?? false,
          owner_id: userId,
        })
        .select()
        .single();

      if (error) {
        throw error;
      }

      // Log API usage
      await logApiUsage(req, supabase, userId, "vehicles", "create", data.id);

      return new Response(
        JSON.stringify({ data, message: "Vehicle created successfully" }),
        { status: 201, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // PATCH /api/v1/vehicles/:id - Update vehicle
    if (req.method === "PATCH" && isSpecificVehicle) {
      let body: VehicleInput;
      try {
        body = await req.json();
      } catch {
        return new Response(
          JSON.stringify({ error: "Invalid JSON in request body" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // Check ownership
      const { data: existing } = await supabase
        .from("vehicles")
        .select("owner_id")
        .eq("id", vehicleId)
        .maybeSingle();

      if (!existing || existing.owner_id !== userId) {
        return new Response(
          JSON.stringify({ error: "Vehicle not found or access denied" }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const updateData: any = {};
      if (body.year !== undefined) updateData.year = body.year;
      if (body.make !== undefined) updateData.make = body.make;
      if (body.model !== undefined) updateData.model = body.model;
      if (body.vin !== undefined) updateData.vin = body.vin;
      if (body.mileage !== undefined) updateData.mileage = body.mileage;
      if (body.color !== undefined) updateData.color = body.color;
      if (body.interior_color !== undefined) updateData.interior_color = body.interior_color;
      if (body.transmission !== undefined) updateData.transmission = body.transmission;
      if (body.engine_type !== undefined) updateData.engine_type = body.engine_type;
      if (body.drivetrain !== undefined) updateData.drivetrain = body.drivetrain;
      if (body.body_style !== undefined) updateData.body_style = body.body_style;
      if (body.purchase_price !== undefined) updateData.purchase_price = body.purchase_price;
      if (body.description !== undefined) updateData.description = body.description;
      if (body.is_public !== undefined) updateData.is_public = body.is_public;

      const { data, error } = await supabase
        .from("vehicles")
        .update(updateData)
        .eq("id", vehicleId)
        .select()
        .single();

      if (error) {
        throw error;
      }

      await logApiUsage(req, supabase, userId, "vehicles", "update", vehicleId);

      return new Response(
        JSON.stringify({ data, message: "Vehicle updated successfully" }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // DELETE /api/v1/vehicles/:id - Delete (archive) vehicle
    if (req.method === "DELETE" && isSpecificVehicle) {
      // Check ownership
      const { data: existing } = await supabase
        .from("vehicles")
        .select("owner_id")
        .eq("id", vehicleId)
        .maybeSingle();

      if (!existing || existing.owner_id !== userId) {
        return new Response(
          JSON.stringify({ error: "Vehicle not found or access denied" }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // Soft delete by marking as archived
      const { error } = await supabase
        .from("vehicles")
        .update({ archived_at: new Date().toISOString() })
        .eq("id", vehicleId);

      if (error) {
        throw error;
      }

      await logApiUsage(req, supabase, userId, "vehicles", "delete", vehicleId);

      return new Response(
        JSON.stringify({ message: "Vehicle archived successfully" }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    return new Response(
      JSON.stringify({ error: "Method not allowed" }),
      { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );

  } catch (error: any) {
    console.error("API error:", error);
    return new Response(
      JSON.stringify({ error: "Internal server error" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
}));

// authenticateRequest, hashApiKey, logApiUsage imported from _shared/apiUsage.ts
