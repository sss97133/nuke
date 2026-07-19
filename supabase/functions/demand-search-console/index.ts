// demand-search-console — the crown-jewel demand source (think tank 2026-07-19).
//
// Google Search Console gives the REAL queries that landed on a domain we own
// (lofficielstbarth.com) — first-party St-Barth demand no competitor can copy.
// This pulls Search Analytics (query dimension, 16-month window) and lands one
// demand_signal row per (query, week), matching the query to an org entity by
// name-token where possible. trust='verified' — it's our own logged truth.
//
// ── ONE-TIME OWNER SETUP (this function is inert until then) ──────────────────
//  1. The L'Officiel Google account that owns the VERIFIED Search Console
//     property for lofficielstbarth.com grants OAuth once, scope
//     https://www.googleapis.com/auth/webmasters.readonly, using the existing
//     GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET. That yields a refresh token.
//  2. Store it as a Supabase secret:  supabase secrets set GSC_REFRESH_TOKEN=...
//  3. Confirm GSC_PROPERTY (default 'sc-domain:lofficielstbarth.com') is the
//     exact property string shown in Search Console.
// Then: pg_cron weekly → this function. No key beyond the OAuth we already hold.
//
// Until the refresh token exists the function returns {configured:false} and
// writes nothing — honest, never fabricated.

import { createClient } from "jsr:@supabase/supabase-js@2";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const PROPERTY = Deno.env.get("GSC_PROPERTY") ?? "sc-domain:lofficielstbarth.com";

async function accessToken(): Promise<string | null> {
  const refresh = Deno.env.get("GSC_REFRESH_TOKEN");
  const id = Deno.env.get("GOOGLE_CLIENT_ID");
  const secret = Deno.env.get("GOOGLE_CLIENT_SECRET");
  if (!refresh || !id || !secret) return null;
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: id, client_secret: secret,
      refresh_token: refresh, grant_type: "refresh_token",
    }),
  });
  if (!r.ok) throw new Error(`token exchange ${r.status}: ${await r.text()}`);
  return (await r.json()).access_token as string;
}

// query-token → org_id, so a demand row attaches to the entity it's about.
async function orgMatcher() {
  const { data } = await supabase
    .from("concierge_supply_stbarth").select("org_id, name");
  const fold = (s: string) => s.toLowerCase()
    .replace(/&#039;/g, "'").replace(/&amp;/g, "&")
    .replace(/\b(st|saint)\s*barth\w*\b/g, " ").replace(/[^a-z0-9]+/g, " ").trim();
  const byName = (data ?? []).map((o) => ({ org_id: o.org_id, key: fold(o.name) }))
    .filter((o) => o.key.length >= 4);
  return (query: string) => {
    const q = fold(query);
    const hit = byName.find((o) => q.includes(o.key) || o.key.includes(q));
    return hit?.org_id ?? null;
  };
}

Deno.serve(async () => {
  try {
    const token = await accessToken();
    if (!token) {
      return new Response(JSON.stringify({ configured: false,
        note: "GSC_REFRESH_TOKEN not set — grant OAuth (see file header)" }),
        { headers: { "Content-Type": "application/json" } });
    }
    // last full week
    const end = new Date(); end.setUTCDate(end.getUTCDate() - 3); // GSC lags ~3d
    const start = new Date(end); start.setUTCDate(start.getUTCDate() - 7);
    const iso = (d: Date) => d.toISOString().slice(0, 10);

    const res = await fetch(
      `https://searchconsole.googleapis.com/webmasters/v3/sites/${encodeURIComponent(PROPERTY)}/searchAnalytics/query`,
      { method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          startDate: iso(start), endDate: iso(end),
          dimensions: ["query"], rowLimit: 5000, dataState: "final",
        }),
      });
    if (!res.ok) throw new Error(`GSC ${res.status}: ${await res.text()}`);
    const rows: any[] = (await res.json()).rows ?? [];

    const match = await orgMatcher();
    const observedAt = new Date().toISOString();
    const signals = rows.flatMap((r) => {
      const q = r.keys?.[0]; if (!q) return [];
      const org = match(q);
      const base = {
        entity_type: org ? "org" : "term", entity_id: org, term: q,
        source: "search_console", geo: "BL", // queries to OUR domain = island-intent, first-party
        period_start: iso(start), period_end: iso(end),
        method: "gsc_search_analytics_query", observed_at: observedAt, trust: "verified",
      };
      return [
        { ...base, metric: "impressions", value: r.impressions, unit: "count" },
        { ...base, metric: "clicks", value: r.clicks, unit: "count" },
        { ...base, metric: "position", value: r.position, unit: "rank" },
      ];
    });
    // supersede this week's prior pull, then land fresh
    await supabase.from("demand_signal").delete()
      .eq("source", "search_console").eq("period_start", iso(start));
    for (let i = 0; i < signals.length; i += 500) {
      const { error } = await supabase.from("demand_signal").insert(signals.slice(i, i + 500));
      if (error) throw error;
    }
    return new Response(JSON.stringify({
      configured: true, week: `${iso(start)}..${iso(end)}`,
      queries: rows.length, signals_landed: signals.length,
      matched_to_org: signals.filter((s) => s.entity_id).length / 3,
    }), { headers: { "Content-Type": "application/json" } });
  } catch (e) {
    console.error("demand-search-console:", e);
    return new Response(JSON.stringify({ error: String((e as Error)?.message ?? e) }), { status: 500 });
  }
});
