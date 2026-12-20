import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { osmPlaceCandidates, US_STATES } from "./places.ts";

/**
 * discover-osm-places: every car dealer, garage, restorer and parts shop that
 * OpenStreetMap knows in one US state, landed as organization entity keys.
 *
 * One Overpass query per call (POST {state: "NV"} or the state visited longest
 * ago). Places with a name and their own website become candidates for
 * create_organization_batch(..., 'openstreetmap'): keyed by canonical domain,
 * COALESCE-fill only, is_public false, business_type NULL. The OSM element, its
 * coordinates and its shop/craft tags travel as an external key with source,
 * licence (ODbL) and clock; they are observations, not a stored taxonomy.
 * A place with no website stays out: a listing feed needs a site to read.
 * onboard-dealer-feeds then probes each new website for an inventory feed.
 * One extraction_runs receipt (source "osm-places") per state visit.
 */

const OVERPASS = "https://overpass-api.de/api/interpreter";
const RUN_SOURCE = "osm-places";

Deno.serve(async (req) => {
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  const body = await req.json().catch(() => ({}));
  const dryRun = body.dry_run === true;
  const db = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!, { auth: { persistSession: false } });

  let state = typeof body.state === "string" ? body.state.toUpperCase() : null;
  if (state && !US_STATES.includes(state)) return Response.json({ error: `unknown state ${state}` }, { status: 400 });
  if (!state) {
    // The state whose last visit is oldest; never-visited states first.
    const runs = await db.from("extraction_runs").select("metadata,started_at").eq("source", RUN_SOURCE)
      .order("started_at", { ascending: false }).limit(500);
    if (runs.error) return Response.json({ error: "visit history unavailable" }, { status: 500 });
    const last = new Map<string, number>();
    for (const r of runs.data ?? []) { const s = r.metadata?.state; if (s && !last.has(s)) last.set(s, Date.parse(r.started_at)); }
    state = [...US_STATES].sort((a, b) => (last.get(a) ?? 0) - (last.get(b) ?? 0))[0];
  }

  const started = new Date().toISOString();
  const query = `[out:json][timeout:90];area["ISO3166-2"="US-${state}"][admin_level=4]->.a;(` +
    `nwr["shop"~"^(car|car_repair|car_parts|tyres|motorcycle)$"](area.a);nwr["craft"~"^(car_repair|car_painter|upholsterer)$"](area.a);` +
    `nwr["amenity"="car_rental"]["website"](area.a););out center tags;`;
  let elements: any[];
  try {
    const res = await fetch(OVERPASS, { method: "POST", body: new URLSearchParams({ data: query }),
      headers: { "User-Agent": "NukeBot/1.0 (+https://nuke.ag)" }, signal: AbortSignal.timeout(110_000) });
    if (!res.ok) throw Error(`overpass HTTP ${res.status}`);
    elements = (await res.json())?.elements ?? [];
  } catch (e) {
    const error = e instanceof Error ? e.message : String(e);
    if (!dryRun) await db.from("extraction_runs").insert({ source: RUN_SOURCE, status: "failed", started_at: started,
      completed_at: new Date().toISOString(), metadata: { state, error } });
    return Response.json({ state, error }, { status: 502 });
  }

  const candidates = osmPlaceCandidates(elements, state, started);
  let landed = { created: 0, enriched: 0, conflicts: 0, skipped_no_key: 0, input: 0 };
  if (!dryRun) {
    for (let i = 0; i < candidates.length; i += 500) {
      const r = await db.rpc("create_organization_batch", { p_orgs: candidates.slice(i, i + 500), p_source_slug: "openstreetmap", p_force_new: false });
      if (r.error) {
        await db.from("extraction_runs").insert({ source: RUN_SOURCE, status: "failed", started_at: started,
          completed_at: new Date().toISOString(), metadata: { state, elements: elements.length, candidates: candidates.length, landed, error: r.error.message } });
        return Response.json({ state, error: r.error.message, landed }, { status: 500 });
      }
      for (const k of Object.keys(landed) as (keyof typeof landed)[]) landed[k] += Number(r.data?.[k] ?? 0);
    }
    await db.from("extraction_runs").insert({ source: RUN_SOURCE, status: "completed", started_at: started,
      completed_at: new Date().toISOString(), metadata: { state, elements: elements.length, candidates: candidates.length, landed } });
  }
  return Response.json({ state, dry_run: dryRun, elements: elements.length, candidates: candidates.length, landed,
    sample: dryRun ? candidates.slice(0, 5) : undefined });
});
