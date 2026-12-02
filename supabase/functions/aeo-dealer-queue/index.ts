/**
 * Admin-only weekly dealer queue.
 *
 * Auth: requireWriteAuth, then requireAdminOrService (active admin_users row
 * or the service key). The handler then reads aeo_new_dealers_weekly and
 * aeo_new_seller_weekly_rates with the service role. The service key never
 * leaves this function.
 *
 * Read-only. Nothing is sent. OPTIONS is unauthenticated CORS preflight.
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { handleDealerQueueRequest } from "./handler.ts";
import { utcMonday } from "./map.ts";

const cors = {
  ...corsHeaders,
  "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
};

const jsonHeaders = { ...cors, "Content-Type": "application/json" };

function serviceClient() {
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const key = projectSecretKey();
  if (!url || !key) throw new Error("service role is not configured");
  return createClient(url, key, { auth: { persistSession: false } });
}

async function loadQueue(week: string | null) {
  const weekStart = week ?? utcMonday();
  const service = serviceClient();
  const { data: dealers, error: dealersError } = await service.rpc("aeo_new_dealers_weekly", {
    p_week_start: weekStart,
  });
  if (dealersError) throw new Error(dealersError.message);

  const { data: rates, error: ratesError } = await service
    .from("aeo_new_seller_weekly_rates")
    .select("week_start,source,new_sellers,new_dealer,new_private,new_both,new_untyped")
    .order("week_start", { ascending: true });
  if (ratesError) throw new Error(ratesError.message);

  let enrichment: unknown[] = [];
  const { data: enrichRows, error: enrichError } = await service
    .from("aeo_dealer_contact_enrichment")
    .select(
      "week_start,source,handle,website,website_source_url,email,email_source_url,phone,phone_source_url,location,location_source_url,member_page_url,contact_status,reachable,listing_status,listing_matched_name,listing_matched_location,listing_source_url,listing_official_site,listing_confidence,listing_why",
    )
    .eq("week_start", weekStart);
  if (enrichError) {
    // Table may not exist yet on a preview that has not applied the migration.
    const missing = /does not exist|42P01|schema cache/i.test(enrichError.message || "");
    if (!missing) throw new Error(enrichError.message);
  } else {
    enrichment = enrichRows ?? [];
  }

  return {
    week_start: weekStart,
    dealers: dealers ?? [],
    enrichment,
    rates: rates ?? [],
  };
}

Deno.serve((req) =>
  handleDealerQueueRequest(req, {
    requireWriteAuth: (r) => requireWriteAuth(r, { headers: cors }),
    requireAdminOrService: (r) => requireAdminOrService(r, { headers: cors }),
    loadQueue,
    jsonHeaders,
  }),
);
