/**
 * COMPUTE ORG SELLER STATS — Organization-level seller analytics
 *
 * Folds source-attributed listing episodes, explicit-currency prices and native counters
 * for organizations that sell vehicles on auction platforms.
 *
 * POST /functions/v1/compute-org-seller-stats
 * Body: {
 *   "business_id": "uuid",            // Single org
 *   "business_ids": ["uuid", ...],    // Batch (max 50)
 *   "all": true,                      // Oldest 50 orgs with indexed listing evidence
 *   "force": false,                   // Re-compute even if recent
 *   "ttl_hours": 23                   // Skip orgs computed within this many hours (default 23, max 168)
 * }
 */

import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const DEFAULT_TTL_HOURS = 23;

async function computeStatsForOrg(supabase: SupabaseClient, orgId: string): Promise<Record<string, unknown>> {
  const { data, error } = await supabase.rpc("compute_organization_listing_activity", { p_org_id: orgId });
  if (error) throw new Error(`Listing activity fold failed: ${error.message}`);
  if (data?.contract !== "listing_activity_v1" || data.organization_id !== orgId || data.population_complete !== true) {
    throw new Error("Invalid listing activity receipt");
  }
  return data;
}

Deno.serve(async (req: Request) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      projectSecretKey() ?? ""
    );

    const body = await req.json().catch(() => ({}));
    const {
      business_id,
      business_ids,
      all: computeAll,
      force,
      ttl_hours,
    } = body;
    // A listing-activity fold re-reads an org's whole retained listing history (about 0.7 s each, 220 orgs) and the cache
    // moves slowly, so an org is recomputed at most once a day by default. The 1 h window this had refolded all 220 orgs
    // every hour (5,280 folds a day for the 220 the day needs; 4.7k DB-seconds per 34 h, 2026-12-09 compute audit).
    const ttlHours = Math.min(Math.max(Number(ttl_hours) || DEFAULT_TTL_HOURS, 1), 168);

    let orgIds: string[] = [];

    if (business_id) {
      orgIds = [business_id];
    } else if (business_ids && Array.isArray(business_ids)) {
      orgIds = business_ids.slice(0, 50);
    } else if (computeAll) {
      const { data: orgs, error } = await supabase.rpc("organization_listing_activity_candidates", { p_limit: 50 });
      if (error) throw new Error(`Candidate reading failed: ${error.message}`);
      orgIds = (orgs || []).map((o: { organization_id: string }) => o.organization_id);
    } else {
      return new Response(
        JSON.stringify({
          error:
            'Provide business_id, business_ids[], or all:true',
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    let recentlySkipped = 0;
    // Skip only qualified recent caches unless force.
    if (!force) {
      const freshSince = new Date(Date.now() - ttlHours * 60 * 60 * 1000).toISOString();
      const { data: recent } = await supabase
        .from("organization_seller_stats")
        .select("organization_id")
        .in("organization_id", orgIds)
        .eq("evidence_summary->>contract", "listing_activity_v1")
        .gte("calculated_at", freshSince);

      const recentIds = new Set(
        (recent || []).map((r: any) => r.organization_id)
      );
      const skipped = orgIds.filter((id) => recentIds.has(id));
      recentlySkipped = skipped.length;
      orgIds = orgIds.filter((id) => !recentIds.has(id));

      if (skipped.length > 0) {
        console.log(
          `Skipping ${skipped.length} orgs computed within last ${ttlHours} h`
        );
      }
    }

    const results: Array<Record<string, unknown>> = [];
    const errors: string[] = [];
    const deadline = Date.now() + 120_000;

    for (const orgId of orgIds) {
      if (Date.now() >= deadline) {
        errors.push("organization_batch_budget_exhausted");
        break;
      }
      try {
        const stats = await computeStatsForOrg(supabase, orgId);
        results.push(stats);
      } catch (err: any) {
        console.error(`Error computing stats for ${orgId}:`, err.message);
        errors.push(`${orgId}: ${err.message}`);
      }
    }

    return new Response(
      JSON.stringify({
        success: errors.length === 0,
        computed: results.length,
        skipped: recentlySkipped,
        errors: errors.length > 0 ? errors : undefined,
        results,
      }),
      {
        status: errors.length ? 500 : 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  } catch (error: any) {
    console.error("Error:", error);
    return new Response(
      JSON.stringify({ error: error.message || "Internal error" }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }
});
