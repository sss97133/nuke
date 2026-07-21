// concierge-ground — the grounding organ (L'Officiel Concierge, P2).
//
// Three verbs, one invariant: no client-facing fact without source DNA.
//   decompose  brief → transitive need-tree over dependency_rules (operator-seeded)
//   ground     need-tree → real supply (v_villa_canonical + concierge_supply_stbarth)
//              with per-claim source DNA, overlaid with the freshest non-superseded
//              price_observations for the exact dates. PURE SQL SCORING — no model
//              ever touches the fact path. Unknown → status SOURCING, never a number.
//   assemble   fold the grounded picks into a concierge_quotes 'assembling' row;
//              every demotion becomes an agent_tasks(concierge-sourcing) row the
//              operator answers via ingest-observation, which re-grounds.
//
// Claim statuses map 1:1 onto the app's RootedValue ladder:
//   GROUNDED → .attributed   PROJECTED → .projected
//   SOURCING → .pending      ON_REQUEST → .facade ("on request")
//
// Bindability is NOT decided here — price_claim_bindable() + the quote bind gate
// own that at the data layer. This function only reports which claims carry a
// live bind ceiling so the app can render "confirming exact pricing now".

import { createClient } from "jsr:@supabase/supabase-js@2";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
};

// Need slug → supply-view category. Taxonomy plumbing only — WHICH needs a brief
// implies stays operator knowledge (dependency_rules); where each need shops in
// the catalog is ours.
const NEED_CATEGORY: Record<string, string> = {
  villa_stay: "villa",
  housekeeping: "home_services",
  home_services: "home_services",
  transport: "transport",
  marina_transport: "transport",
  provisioning: "provisioning",
  chef: "dining_nightlife",
  dining: "dining_nightlife",
  experience: "experience",
  yacht_day: "experience",
  shopping: "retail",
};

interface Brief {
  needs: string[];
  guests?: number;
  arrival?: string;    // yyyy-mm-dd
  departure?: string;  // yyyy-mm-dd
  budget_weekly?: number;
  notes?: string;
}

interface Claim {
  label: string;
  value: string | number | null;
  unit?: string;
  currency?: string;
  status: "GROUNDED" | "PROJECTED" | "SOURCING" | "ON_REQUEST";
  source: string | null;
  method: string | null;
  observed_at: string | null;
  bindable: boolean;
  price_observation_id?: string;
}

interface NeedNode {
  need: string;
  via: string;          // 'brief' or the trigger need that implied it
  relation: string;     // 'ask' | 'requires' | 'suggests'
  depth: number;
}

// ── decompose: transitive closure of the brief over the anticipation graph ──
async function decompose(brief: Brief): Promise<NeedNode[]> {
  const { data: rules, error } = await supabase
    .from("dependency_rules")
    .select("trigger_need, implies_need, relation, priority")
    .eq("active", true)
    .order("priority");
  if (error) throw error;

  const tree: NeedNode[] = [];
  const seen = new Set<string>();
  const queue: NeedNode[] = (brief.needs ?? []).map((n) => ({
    need: n, via: "brief", relation: "ask", depth: 0,
  }));

  while (queue.length) {
    const node = queue.shift()!;
    if (seen.has(node.need)) continue;
    seen.add(node.need);
    tree.push(node);
    for (const r of rules ?? []) {
      if (r.trigger_need === node.need && !seen.has(r.implies_need)) {
        queue.push({
          need: r.implies_need, via: node.need,
          relation: r.relation, depth: node.depth + 1,
        });
      }
    }
  }
  return tree;
}

// ── ground: score real supply per need, claims carrying source DNA ──────────
async function groundVillas(brief: Brief) {
  let q = supabase
    .from("v_villa_canonical")
    .select("id, name, region, base_price, price_currency, bedrooms_max, guests_estimate, price_verdict, lead_image, source_url")
    .order("price_verdict", { ascending: true })       // GROUNDED < ON_REQUEST
    .order("base_price", { ascending: true, nullsFirst: false })
    .limit(5);
  if (brief.guests) q = q.gte("guests_estimate", brief.guests);
  if (brief.budget_weekly) {
    q = q.or(`base_price.lte.${brief.budget_weekly},base_price.is.null`);
  }
  const { data: villas, error } = await q;
  if (error) throw error;

  // Overlay: freshest non-superseded seasonal claims covering the exact dates.
  const ids = (villas ?? []).map((v) => v.id);
  let overlays: Record<string, any> = {};
  if (ids.length && brief.arrival && brief.departure) {
    const { data: obs, error: obsErr } = await supabase
      .from("price_observations")
      .select("id, entity_id, season_label, rate, rate_unit, currency, source, method, observed_at, bindable_until")
      .in("entity_id", ids)
      .eq("is_superseded", false)
      .lte("season_start", brief.arrival)
      .gte("season_end", brief.departure)
      .order("observed_at", { ascending: false });
    if (obsErr) throw obsErr;
    for (const o of obs ?? []) {
      if (!overlays[o.entity_id]) overlays[o.entity_id] = o; // freshest wins
    }
  }

  return (villas ?? []).map((v) => {
    const o = overlays[v.id];
    const price: Claim = o
      ? {
          label: o.season_label ? `rate · ${o.season_label}` : "rate",
          value: o.rate, unit: o.rate_unit, currency: o.currency,
          status: "GROUNDED", source: o.source, method: o.method,
          observed_at: o.observed_at,
          bindable: !!o.bindable_until && new Date(o.bindable_until) > new Date(),
          price_observation_id: o.id,
        }
      : v.price_verdict === "GROUNDED" && v.base_price != null
      ? {
          label: "rate · listed",
          value: v.base_price, unit: "per_week", currency: v.price_currency ?? "USD",
          status: "GROUNDED", source: v.source_url, method: "listing_scrape",
          observed_at: null, bindable: false,
        }
      : {
          label: "rate", value: null, status: "ON_REQUEST",
          source: null, method: null, observed_at: null, bindable: false,
        };

    const guests: Claim = {
      label: "guests", value: v.guests_estimate, status: "PROJECTED",
      source: "v_villa_canonical", method: "bedrooms×2",
      observed_at: null, bindable: false,
    };
    const availability: Claim = {
      label: "availability", value: null, status: "SOURCING",
      source: null, method: null, observed_at: null, bindable: false,
    };

    return {
      entity_type: "villa", entity_id: v.id, name: v.name, region: v.region,
      lead_image: v.lead_image,
      claims: { price, guests, availability },
    };
  });
}

// THE HOUSE'S EDIT = L'OFFICIEL'S OWN EDITORIAL (operator 2026-07-19: "too
// much guest book collusion — guestbook is one of 100 competitors"). Prestige
// on this app is what L'OFFICIEL printed, never a rival directory. The signal:
// the org's brand carries an organization_brands link, i.e. it appears in the
// L'Officiel magazine corpus (the 24+ maisons: LV, Cartier, Chrome Hearts…).
// The Saint Barth Guest Book is a COMPETITOR — its data may inform internally
// but is never credited client-facing as an endorsement or a gold badge.
async function lofficielFeatured(): Promise<Set<string>> {
  const { data, error } = await supabase
    .from("organization_brands").select("organization_id");
  if (error) throw error;
  return new Set((data ?? []).map((r) => r.organization_id as string));
}

// PostgREST caps any single response at 1,000 rows. The island outgrew that
// (1,717 supply rows / 1,706 geocoded orgs) and both catalog queries were
// silently truncated — stores vanished from the map AS coverage grew. Page
// everything that reads the whole island.
async function pagedAll<T>(build: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: unknown }>): Promise<T[]> {
  const rows: T[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build(from, from + 999);
    if (error) throw error;
    rows.push(...(data ?? []));
    if ((data ?? []).length < 1000) break;
  }
  return rows;
}

async function groundService(need: string) {
  const category = NEED_CATEGORY[need];
  if (!category || category === "villa") return [];
  const [{ data, error }, featured] = await Promise.all([
    supabase
      .from("concierge_supply_stbarth")
      .select("org_id, name, city, concierge_category, relevance_tier, price_low, price_high, phone, website, lead_image, source")
      .eq("concierge_category", category)
      .lte("relevance_tier", 3)
      .order("relevance_tier")
      .order("lead_image", { ascending: false, nullsFirst: false })
      .limit(15),
    lofficielFeatured(),
  ]);
  if (error) throw error;

  // L'Officiel's own edit leads the tray, then tier, then imaged.
  const ranked = (data ?? []).sort((a, b) => {
    const ea = featured.has(a.org_id) ? 0 : 1;
    const eb = featured.has(b.org_id) ? 0 : 1;
    if (ea !== eb) return ea - eb;
    if (a.relevance_tier !== b.relevance_tier) return a.relevance_tier - b.relevance_tier;
    return (b.lead_image ? 1 : 0) - (a.lead_image ? 1 : 0);
  }).slice(0, 5);

  return ranked.map((s) => {
    const house: Claim | null = featured.has(s.org_id)
      ? {
          label: "the house",
          value: "In the pages of L'Officiel",
          status: "GROUNDED",
          source: null,
          method: "lofficiel_editorial",
          observed_at: null,
          bindable: false,
        }
      : null;
    return withServiceClaims(s, house);
  });
}

function withServiceClaims(s: any, house: Claim | null) {
  const price: Claim = s.price_low != null
    ? {
        label: "from", value: s.price_low, currency: "USD",
        status: "PROJECTED", source: s.source, method: "directory_range",
        observed_at: null, bindable: false,
      }
    : {
        label: "price", value: null, status: "ON_REQUEST",
        source: null, method: null, observed_at: null, bindable: false,
      };
  const contact: Claim = s.phone
    ? {
        label: "contact", value: s.phone, status: "GROUNDED",
        source: s.source, method: "directory", observed_at: null, bindable: false,
      }
    : {
        label: "contact", value: null, status: "SOURCING",
        source: null, method: null, observed_at: null, bindable: false,
      };
  const claims: Record<string, Claim> = { price, contact };
  if (house) claims.house = house;
  return {
    entity_type: "organization", entity_id: s.org_id, name: s.name,
    region: s.city, lead_image: s.lead_image,
    claims,
  };
}

async function ground(brief: Brief, tree: NeedNode[]) {
  const grounded = [];
  for (const node of tree) {
    const candidates = node.need === "villa_stay" || NEED_CATEGORY[node.need] === "villa"
      ? await groundVillas(brief)
      : await groundService(node.need);
    grounded.push({
      ...node,
      candidates,
      demoted: candidates.length === 0
        ? "no grounded supply — sourcing task required"
        : null,
    });
  }
  return grounded;
}

// ── caller identity: the P7 promote seam ─────────────────────────────────────
// The app sends the signed-in user's JWT when a session exists (anon key
// otherwise). A real user's assemble stamps their identity on the quote —
// the local brief promotes itself the moment they sign in; profile absorbed,
// never asked (C2).
async function callerIdentity(req: Request): Promise<{ id: string; email: string | null } | null> {
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return null;
  const { data, error } = await supabase.auth.getUser(jwt);
  if (error || !data?.user) return null;   // the bare anon key is not a user
  return { id: data.user.id, email: data.user.email ?? null };
}

// ── assemble: fold into an 'assembling' quote + sourcing tasks ───────────────
async function assemble(brief: Brief, selections?: Record<string, string>,
                        identity?: { id: string; email: string | null } | null) {
  const tree = await decompose(brief);
  const grounded = await ground(brief, tree);

  const line_items = [];
  const sourcing: { title: string; metadata: Record<string, unknown> }[] = [];

  for (const g of grounded) {
    const pick = (selections && g.candidates.find((c: any) => c.entity_id === selections[g.need]))
      ?? g.candidates[0];
    if (!pick) {
      sourcing.push({
        title: `Source supply: ${g.need} (no grounded candidates)`,
        metadata: { need: g.need, brief },
      });
      continue;
    }
    const price = pick.claims.price;
    line_items.push({
      title: `${pick.name} — ${g.need.replace(/_/g, " ")}`,
      need: g.need,
      entity_type: pick.entity_type,
      entity_id: pick.entity_id,
      unit_rate: price.value,
      currency: price.currency ?? "USD",
      // indicative until an operator-confirmed observation binds it — the DB
      // gate refuses any payable transition while this is not 'bindable'
      price_status: price.status === "ON_REQUEST" ? "on_request" : "indicative",
      price_observation_id: price.price_observation_id ?? null,
      source: price.source,
    });
    // availability is always sourced in v1; exact-date pricing rides the same call
    sourcing.push({
      title: `Confirm availability + exact-date pricing: ${pick.name} (${brief.arrival} → ${brief.departure})`,
      metadata: {
        need: g.need, entity_type: pick.entity_type, entity_id: pick.entity_id,
        arrival: brief.arrival, departure: brief.departure, guests: brief.guests,
      },
    });
  }

  const { data: quote, error } = await supabase
    .from("concierge_quotes")
    .insert({
      status: "assembling",
      brief: identity ? { ...brief, client_user_id: identity.id } : brief,
      need_tree: tree,
      line_items,
      arrival_date: brief.arrival,
      departure_date: brief.departure,
      guest_count: brief.guests,
      guest_email: identity?.email ?? null,
      request_summary: brief.notes ?? `${brief.needs?.join(", ")} · ${brief.guests ?? "?"} guests`,
    })
    .select("id, status, line_items, need_tree, created_at")
    .single();
  if (error) throw error;

  if (sourcing.length) {
    const { error: taskErr } = await supabase.from("agent_tasks").insert(
      sourcing.map((s) => ({
        title: s.title,
        agent_type: "concierge-sourcing",   // registered in agent_registry
        status: "pending",
        metadata: { ...s.metadata, quote_id: quote.id },
      })),
    );
    if (taskErr) {
      // No orphan quotes: the two inserts aren't one transaction over REST,
      // so compensate — a quote whose sourcing loop never opened is not real.
      await supabase.from("concierge_quotes").delete().eq("id", quote.id);
      throw taskErr;
    }
  }

  return { quote, sourcing_tasks: sourcing.length, grounded };
}

// ── HTTP surface ─────────────────────────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { action, brief, selections } = await req.json();
    // `rules`, `map`, `dossier` need no brief.needs — pure catalog reads;
    // everything else requires them.
    if (!["rules", "map", "dossier", "requests", "directory"].includes(action) && !brief?.needs?.length) {
      return new Response(JSON.stringify({ error: "brief.needs required" }), { status: 400, headers: CORS });
    }
    switch (action) {
      case "map": {
        // The island, all at once: every luxury-relevant org with real
        // coordinates — plus anything the house's own Guest Book printed,
        // whatever tier the scraper filed it under (the house's edit outranks
        // the directory's). Pure catalog read — no client context involved.
        // One filtered query per table, joined in memory — an .in() with 1,171
        // uuids blows the PostgREST URL limit (learned by 500). Precision rides
        // along: address-grade renders as a particle; locality-grade may only
        // ever be heat (the electron rule — coarse data never fakes a point).
        // logo_url is the mirrored mark (org-assets/marks/) — the stone
        // becomes the store's own face where one exists. All three reads are
        // independent — parallel, or the cold call stacks their latencies.
        const [featured, supply, orgs, auth] = await Promise.all([
          lofficielFeatured(),
          pagedAll<any>((from, to) =>
            supabase
              .from("concierge_supply_stbarth")
              .select("org_id, name, concierge_category, relevance_tier, phone, lead_image")
              .order("org_id")
              .range(from, to)),
          pagedAll<any>((from, to) =>
            supabase
              .from("organizations")
              .select("id, latitude, longitude, logo_url, metadata->geocode->>precision")
              .eq("metadata->>project", "lofficiel-concierge")
              .not("latitude", "is", null)
              .order("id")
              .range(from, to)),
          // the authentication band per org — the map reads as the spectrum
          pagedAll<any>((from, to) =>
            supabase.from("v_org_authentication")
              .select("org_id, score, band").order("org_id").range(from, to)),
        ]);
        const authBy: Record<string, { score: number; band: string }> = {};
        for (const a of auth) authBy[a.org_id] = { score: a.score, band: a.band };
        const data = supply.filter((r) => r.relevance_tier <= 3 || featured.has(r.org_id));
        const coords: Record<string, { lat: number; lon: number; precision: string; logo: string | null }> = {};
        for (const o of orgs) {
          coords[o.id] = {
            lat: o.latitude,
            lon: o.longitude,
            precision: (o as any).precision ?? "address",
            logo: o.logo_url ?? null,
          };
        }
        // A villa's website is its AGENCY's site, so the mark ladder handed
        // every managed villa the agency's favicon (operator: "S was used on
        // all the villa rentals — not good; villas are multi-managed"). A
        // villa carries no brand mark; the client renders the house glyph.
        const villaIds = new Set(data.filter((r) => r.concierge_category === "villa").map((r) => r.org_id));
        for (const id of villaIds) if (coords[id]) coords[id].logo = null;
        // Prominence IS the authentication level: the island reads as the
        // spectrum — embedded maisons glow, absent dots are quiet. Gold =
        // established+ (score ≥ 3). featured kept for back-compat.
        const pins = data
          .filter((r) => coords[r.org_id])
          .map((r) => {
            const a = authBy[r.org_id] ?? { score: 0, band: "absent" };
            return {
              ...r,
              ...coords[r.org_id],
              auth_score: a.score,
              auth_band: a.band,
              featured: a.score >= 3,
              featured_page: null,
            };
          });
        // The whisper layer: live pulses ride the map payload — the app's
        // awareness of tonight comes from dated, sourced rows, never copy.
        const { data: pulse } = await supabase
          .from("concierge_pulse")
          .select("org_id, headline, note, starts_at, ends_at, source")
          .lte("starts_at", new Date().toISOString())
          .gte("ends_at", new Date().toISOString())
          .order("starts_at");
        return new Response(JSON.stringify({ pins, pulse: pulse ?? [] }), { headers: CORS });
      }
      case "directory": {
        // The island, downloadable — a real directory the client carries.
        // St Barth has bad internet; the concierge cannot depend on signal.
        // One snapshot: pins + org meta + every live public product. The
        // device stores it and serves the map & dossiers offline; the network
        // is then only for freshness and binding (a price shows offline from
        // the last snapshot, but NEVER binds without a live re-ground).
        const featured = await lofficielFeatured();
        const [allSupply, orgRows, auth, { data: pulse }] = await Promise.all([
          pagedAll<any>((from, to) =>
            supabase.from("concierge_supply_stbarth")
              .select("org_id, name, concierge_category, relevance_tier, phone, lead_image, instagram, website, subcategory")
              .order("org_id")
              .range(from, to)),
          pagedAll<any>((from, to) =>
            supabase.from("organizations")
              .select("id, latitude, longitude, website, logo_url, metadata")
              .eq("metadata->>project", "lofficiel-concierge")
              .not("latitude", "is", null)
              .order("id")
              .range(from, to)),
          pagedAll<any>((from, to) =>
            supabase.from("v_org_authentication")
              .select("org_id, score, band").order("org_id").range(from, to)),
          supabase.from("concierge_pulse")
            .select("org_id, headline, note, starts_at, ends_at, source")
            .gte("ends_at", new Date().toISOString()).order("starts_at"),
        ]);
        const authBy: Record<string, { score: number; band: string }> = {};
        for (const a of auth) authBy[a.org_id] = { score: a.score, band: a.band };
        const supply = allSupply.filter((r) => r.relevance_tier <= 3 || featured.has(r.org_id));

        const meta: Record<string, { lat: number; lon: number; precision: string; website: string | null; logo: string | null; m: Record<string, unknown> }> = {};
        for (const o of orgRows) {
          meta[o.id] = {
            lat: o.latitude, lon: o.longitude,
            precision: ((o.metadata as any)?.geocode?.precision) ?? "address",
            website: o.website, logo: (o.logo_url as string | null) ?? null,
            m: (o.metadata as Record<string, unknown>) ?? {},
          };
        }
        const orgs = (supply ?? [])
          .filter((r) => meta[r.org_id])
          .map((r) => {
            const md = meta[r.org_id];
            const rawImgs = [
              ...(Array.isArray(md.m.images) ? md.m.images as string[] : []),
              ...(Array.isArray(md.m.photos) ? md.m.photos as string[] : []),
            ].filter((u) => typeof u === "string");
            const photos = [...new Set(rawImgs)]
              .filter((u) => !/logo|icon|favicon|placeholder|sprite|map[_.-]|\.svg/i.test(u)).slice(0, 8);
            const dead = !!md.m.website_dead_at;
            return {
              org_id: r.org_id, name: r.name, concierge_category: r.concierge_category,
              relevance_tier: r.relevance_tier, phone: r.phone, lead_image: r.lead_image,
              instagram: r.instagram ?? (md.m.instagram as string ?? null),
              website: dead ? null : (r.website ?? md.website ?? null),
              description: (md.m.description as string) ?? null,
              photos,
              lat: md.lat, lon: md.lon, precision: md.precision, logo: md.logo,
              auth_score: authBy[r.org_id]?.score ?? 0,
              auth_band: authBy[r.org_id]?.band ?? "absent",
              featured: (authBy[r.org_id]?.score ?? 0) >= 3, featured_page: null,
            };
          });

        // Every live public product, paginated past PostgREST's 1k cap.
        const products: unknown[] = [];
        for (let from = 0; ; from += 1000) {
          const { data: page, error: pErr } = await supabase.from("concierge_products")
            .select("id, org_id, name, kind, price, currency, description, observed_at, trust, provenance")
            .eq("status", "live").eq("access_tier", "public").eq("is_superseded", false)
            .order("org_id").range(from, from + 999);
          if (pErr) throw pErr;
          products.push(...(page ?? []));
          if ((page ?? []).length < 1000) break;
        }

        // group colorway rows per org for the carried directory too
        const grouped: unknown[] = [];
        const byOrg = new Map<string, any[]>();
        for (const p of products as any[]) {
          const k = String(p.org_id);
          (byOrg.get(k) ?? byOrg.set(k, []).get(k)!).push(p);
        }
        for (const rows of byOrg.values()) {
          const m = new Map<string, any>();
          for (const r of rows) {
            const g = m.get(r.name);
            if (!g) m.set(r.name, { ...r, price_max: r.price, variants: 1 });
            else {
              g.variants += 1;
              if (r.price != null && (g.price == null || r.price < g.price)) g.price = r.price;
              if (r.price != null && (g.price_max == null || r.price > g.price_max)) g.price_max = r.price;
            }
          }
          grouped.push(...m.values());
        }
        return new Response(JSON.stringify({
          version: new Date().toISOString(),
          orgs, products: grouped, pulse: pulse ?? [],
        }), { headers: { ...CORS, "Cache-Control": "public, max-age=300" } });
      }
      case "dossier": {
        // The loupe's payload: everything the substrate holds on one org —
        // its claims, and every Guest Book feature (menus with verbatim
        // prices, editorials, ads) page-cited. Nothing invented: the dossier
        // is exactly as deep as the testimony.
        const orgId = brief?.org_id ?? selections?.org_id;
        if (!orgId) {
          return new Response(JSON.stringify({ error: "org_id required (pass as brief.org_id)" }), { status: 400, headers: CORS });
        }
        const [{ data: org, error: orgErr }, { data: orgRow }, { data: feats, error: featErr }, { data: products, error: prodErr, count: productCount }] = await Promise.all([
          supabase.from("concierge_supply_stbarth").select("*").eq("org_id", orgId).maybeSingle(),
          supabase.from("organizations").select("name, business_name, slug, website, logo_url, latitude, longitude, metadata, description").eq("id", orgId).maybeSingle(),
          supabase.from("publication_features")
            .select("page, printed_page, feature_kind, details, source_url, publication_id, edition, publication, publications(publisher_slug, slug, title, issue_number, publication_date, metadata)")
            .eq("org_id", orgId)
            .order("page"),
          // PRODUCTS are the entity now (operator, 2026-07-02): item-level
          // profiles with their own price claims + provenance. Public tier
          // only on this unauthenticated surface — gated products never leave
          // the house's port.
          supabase.from("concierge_products")
            .select("id, name, kind, price, currency, description, observed_at, trust, provenance, structured_data", { count: "exact" })
            .eq("org_id", orgId)
            .eq("status", "live")
            .eq("access_tier", "public")
            .eq("is_superseded", false)
            .order("observed_at", { ascending: false })
            .order("kind")
            .order("name")
            // Partner-feed catalogs run to thousands; the loupe shows the
            // freshest slice and states the true total, never a fake "all".
            .limit(200),
        ]);
        if (orgErr) throw orgErr;
        if (featErr) throw featErr;
        if (prodErr) throw prodErr;
        // Colorways/sizes arrive as distinct rows sharing a title (Shopify
        // lists each color as its own product — Lolita Jaca: 172 rows, 81
        // names; operator: "lot of repeats"). The rows are real and stay in
        // the substrate; the SERVE groups them: one card per name, price
        // range + variant count riding along.
        const groupByName = <T extends { name: string; price: number | null }>(rows: T[]) => {
          const m = new Map<string, T & { price_max?: number | null; variants?: number }>();
          for (const r of rows) {
            const g = m.get(r.name);
            if (!g) m.set(r.name, { ...r, price_max: r.price, variants: 1 });
            else {
              g.variants = (g.variants ?? 1) + 1;
              if (r.price != null && (g.price == null || r.price < g.price)) g.price = r.price;
              if (r.price != null && (g.price_max == null || r.price > g.price_max)) g.price_max = r.price;
            }
          }
          return [...m.values()];
        };
        // The evidence terminal: each feature's actual printed page, served
        // from the house's own mirror (never the ad-wrapped flipbook host).
        // ── The citation record, rebuilt (owner, 2026-07-21) ────────────────
        // A brand's features span EVERY issue it appears in (Chrome Hearts: 71
        // features across 16 publications). Three bugs were compounded here:
        // (1) page images resolved only for features[0].publication_id, so ~95%
        //     rendered empty; (2) the client hard-coded the label "Guest Book
        //     2024" on every row, so a real L'Officiel Issue 5 p.52 read as a
        //     competitor's page; (3) a competitor citation with no evidence
        //     (the CH "Saint Barth Guest Book" ad, spatial tags don't attest it)
        //     rendered as if corroborated. Fix: resolve each page from its OWN
        //     publication, label from its OWN publication, dedup re-scans, and
        //     apply the competitor policy — house L'Officiel citations lead;
        //     third-party renders only when it can show evidence, in a separate
        //     block; non-corroborated third-party does not render at all.
        const rawFeatures = feats ?? [];
        const pubIds = [...new Set(rawFeatures.map((f) => f.publication_id).filter(Boolean))];
        const pageNums = [...new Set(rawFeatures.map((f) => f.page))];
        const imgByKey: Record<string, string> = {};
        if (pubIds.length && pageNums.length) {
          const { data: pages } = await supabase
            .from("publication_pages")
            .select("publication_id, page_number, image_url")
            .in("publication_id", pubIds)
            .in("page_number", pageNums);
          for (const p of pages ?? []) imgByKey[`${p.publication_id}:${p.page_number}`] = p.image_url;
        }

        const HOUSE_PUBLISHERS = new Set(["lofficiel_stbarth", "lofficiel_riviera"]);
        const houseName = (slug: string) =>
          slug === "lofficiel_stbarth" ? "L'Officiel St Barth"
          : slug === "lofficiel_riviera" ? "L'Officiel Riviera"
          : null;
        // Evidence a third-party citation must SHOW to render (owner: "citing
        // other mags needs to be handled excellently and factually"): READABLE
        // content — a menu, a chef, a verbatim line, or a substantive verbatim
        // snippet. A bare auto-anchored `provenance` stamp is NOT evidence a
        // reader can see (a sibling integrity pass stamps "org name attested on
        // the cited page" on rows whose spatial tags do NOT attest the org — the
        // exact CH Guest Book case the owner said must not render), so it does
        // not qualify. House citations never reach this gate.
        const hasReadableEvidence = (d: unknown): boolean => {
          if (!d || typeof d !== "object") return false;
          const o = d as Record<string, unknown>;
          if (Array.isArray(o.menu_items) && o.menu_items.length) return true;
          if (typeof o.chef === "string" && o.chef.trim()) return true;
          if (typeof o.description_verbatim === "string" && o.description_verbatim.trim()) return true;
          if (typeof o.evidence === "string" && o.evidence.trim().length >= 40) return true;
          return false;
        };
        // The canonical issue (verbatim mag_canon_issue): publisher : issue# (or
        // season, or slug) : year. Re-scans of one issue collapse to one key.
        const canonOf = (pub: any): string => {
          const slug = pub?.slug ?? "";
          const num = (pub?.issue_number && String(pub.issue_number).trim())
            || (pub?.metadata?.season && String(pub.metadata.season).trim())
            || slug;
          const yr = (pub?.metadata?.year && String(pub.metadata.year))
            || (pub?.publication_date ? String(pub.publication_date).slice(0, 4) : "");
          return `${pub?.publisher_slug ?? ""}:${num}:${yr}`;
        };

        const enriched = rawFeatures.map((f: any) => {
          const pub = Array.isArray(f.publications) ? f.publications[0] : f.publications;
          const pslug = pub?.publisher_slug ?? "";
          const house = HOUSE_PUBLISHERS.has(pslug);
          return {
            page: f.page,
            printed_page: f.printed_page,
            feature_kind: f.feature_kind,
            details: f.details,
            source_url: f.source_url,
            page_image_url: imgByKey[`${f.publication_id}:${f.page}`] ?? null,
            house,
            // Label from the row's OWN publication, never a hard-coded name.
            pub_label: house ? houseName(pslug) : (pub?.title ?? f.publication ?? "Other publication"),
            issue_label: (f.edition && String(f.edition).trim()) || pub?.title || null,
            _canon: canonOf(pub),
            _date: pub?.publication_date ?? null,
            _corroborated: house || hasReadableEvidence(f.details),
          };
        });

        // Dedup re-scans: one row per (canon issue, page); keep the richest
        // (page image present + corroborated wins).
        type Enriched = (typeof enriched)[number];
        const bestByKey = new Map<string, Enriched>();
        const richness = (x: Enriched) => (x.page_image_url ? 2 : 0) + (x._corroborated ? 1 : 0);
        for (const f of enriched) {
          const key = `${f._canon}|${f.page}`;
          const prev = bestByKey.get(key);
          if (!prev || richness(f) > richness(prev)) bestByKey.set(key, f);
        }
        const deduped = [...bestByKey.values()]
          .sort((a, b) => String(b._date ?? "").localeCompare(String(a._date ?? "")) || (a.page - b.page));
        const strip = ({ _canon, _date, _corroborated, ...f }: Enriched) => f;
        // House citations lead the record; corroborated third-party is a small
        // separate block; non-corroborated third-party is dropped entirely.
        const features = deduped.filter((f) => f.house).map(strip);
        const other_citations = deduped.filter((f) => !f.house && f._corroborated).map(strip);
        // Entity profiling on the Nuke backbone (operator, 2026-07-02): not a
        // directory listing — a node with a STORY. Every event below is a real
        // observation the substrate holds, dated and sourced; nothing decorative.
        const [{ data: closures }, { data: conns }, { data: prodStats }] = await Promise.all([
          supabase.from("user_observations")
            .select("created_at, structured_data, trust_tier")
            .eq("kind", "availability")
            .filter("structured_data->>org_id", "eq", orgId),
          supabase.from("concierge_partner_connections")
            .select("channel, status, mandate, last_sync_at, last_sync_count, created_at")
            .eq("org_id", orgId).neq("status", "revoked"),
          supabase.from("concierge_products")
            .select("source, observed_at")
            .eq("org_id", orgId).eq("status", "live").eq("is_superseded", false)
            .order("observed_at", { ascending: false }).limit(1),
        ]);

        // The org's own imagery, held in the substrate since the site sweep
        // but never surfaced (the "boring tap" gap). Logos/maps/icons filtered.
        const meta = orgRow?.metadata ?? {};
        // A dead/hijacked domain never gets a drill (one site now serves a
        // gambling SEO farm) — the URL stays in the substrate as history,
        // but the concierge won't hand a client a rotten link.
        const siteDead = !!meta.website_dead_at;
        const rawImgs: string[] = [
          ...(Array.isArray(meta.images) ? meta.images : []),
          ...(Array.isArray(meta.photos) ? meta.photos : []),
        ].filter((u) => typeof u === "string");
        const photos = [...new Set(rawImgs)]
          .filter((u) => !/logo|icon|favicon|placeholder|sprite|map[_.-]|\.svg/i.test(u))
          .slice(0, 12);
        // The story: dated, sourced events only.
        const story: { at: string; label: string; source: string }[] = [];
        if (meta.scraped_at) {
          story.push({ at: String(meta.scraped_at), label: "entered the island register", source: String(meta.source ?? "directory") });
        }
        // The house record is L'OFFICIEL — never "Guest Book" (that's the
        // competitor; calling L'Officiel pages "Guest Book" was the same
        // mislabel the citation rail carried). A concise page count, not a
        // wall of ~50 page numbers.
        const featPages = [...new Set((features ?? []).map((f) => f.printed_page ?? f.page).filter(Boolean))];
        if (featPages.length) {
          const shown = featPages.slice(0, 10);
          const label = `featured in L'Officiel · ${featPages.length} page${featPages.length === 1 ? "" : "s"}`
            + ` (p.${shown.join(", p.")}${featPages.length > shown.length ? " …" : ""})`;
          story.push({ at: "2024-01-01T00:00:00Z", label, source: "L'Officiel" });
        }
        if (meta.description_at) {
          story.push({ at: String(meta.description_at), label: "profile read from their own site", source: "site sweep" });
        }
        for (const c of closures ?? []) {
          const sd = c.structured_data as Record<string, unknown>;
          if (sd?.status === "closed") {
            story.push({ at: c.created_at, label: "reported closed — removed from the house's surfaces", source: "house observation" });
          }
        }
        for (const c of conns ?? []) {
          story.push({
            at: c.created_at,
            label: `connected to the house · ${c.mandate === "sell" ? "sells through the concierge" : c.mandate === "quote" ? "quotes through the house" : "presents through the house"}`,
            source: c.channel,
          });
          if (c.last_sync_at && c.last_sync_count) {
            story.push({ at: c.last_sync_at, label: `catalogue synced · ${c.last_sync_count} pieces`, source: c.channel });
          }
        }
        if (!conns?.length && prodStats?.[0]?.source === "merchant_site") {
          story.push({ at: prodStats[0].observed_at, label: "catalogue read from their public surface", source: "site sweep" });
        }
        story.sort((a, b) => a.at.localeCompare(b.at));

        // The IDENTITY block — the org-profile spine (operator, 2026-07-18:
        // "the whole set of pages that define org profiles is undeveloped").
        // EVERY org id resolves: supply row first, bare organizations row as
        // the fallback — so the house itself, brands, and boutiques all get
        // the same kind of page. Sections render by what the substrate holds.
        // The magazine record, through the org↔brand seam (operator 2026-07-18:
        // Chrome Hearts held 70 pages across 9 issues and its org page showed
        // one Guest Book ad — the two knowledge systems never joined). Links
        // come from organization_brands (backfilled by canonicalized name
        // match, provenance in metadata); the footprint is the mag layer's own
        // dedup'd truth. Systemic: every linked advertiser gets this for free.
        const { data: brandLinks } = await supabase
          .from("organization_brands")
          .select("brand_name, authorization_level")
          .eq("organization_id", orgId)
          .limit(3);
        let magazine: unknown = null;
        if (brandLinks?.length) {
          const { data: fp } = await supabase.rpc("mag_brand_footprint", { q: brandLinks[0].brand_name });
          if (fp && (fp as any).total > 0) magazine = fp;
        }

        // THE AUTHENTICATION LEVEL — the profile's position on the spectrum
        // from absent → deeply embedded (operator 2026-07-19: "our system is a
        // validator, not a window onto other sources; profiles are a spectrum;
        // gaps are the work order"). Each axis carries BOTH its evidence (what
        // proves it, from which witness) and its DISPATCH — the production
        // service that would fill the gap. The score drills all the way down;
        // absence is honest, never a clean-looking lie.
        const gc = (meta.geocode ?? {}) as Record<string, unknown>;
        const geoVerified = ["field_survey", "applemaps_localsearch", "osm_poi_name_match"].includes(String(gc.source))
          || gc.apple_confirmed_m != null;
        const isVilla = (org?.concierge_category ?? (meta.kind as string)) === "villa";
        const description = (meta.description as string | undefined) ?? (orgRow?.description as string | undefined) ?? null;
        const igConn = (conns ?? []).find((c) => c.channel === "instagram" && c.status === "connected");
        const axes = [
          {
            key: "location", present: geoVerified,
            evidence: geoVerified
              ? `verified · ${gc.source === "field_survey" ? "walked in person" : gc.source === "applemaps_localsearch" ? "Apple Maps" : gc.source === "osm_poi_name_match" ? "OpenStreetMap" : "Apple-confirmed"}`
              : (orgRow?.latitude != null ? "a scraped point, uncorroborated" : "unknown"),
            dispatch: geoVerified ? null : "storefront survey — walk it, GPS-stamp the door",
          },
          {
            // A villa's mark is its AGENCY's favicon mirrored onto it (the
            // borrowed-"S" class) — never its own authentication. Same rule
            // v_org_authentication carries (repointed 2026-07-20); the map
            // floor and this dossier must agree about the same org.
            key: "mark", present: !!orgRow?.logo_url && !isVilla,
            evidence: orgRow?.logo_url && !isVilla ? "mirrored mark on file"
              : isVilla ? "villas carry no brand mark" : "no mark",
            dispatch: orgRow?.logo_url && !isVilla ? null
              : isVilla ? null : "capture the mark from their surface",
          },
          {
            key: "catalogue", present: (productCount ?? 0) > 0,
            evidence: (productCount ?? 0) > 0 ? `${productCount} pieces` : "no products",
            dispatch: (productCount ?? 0) > 0 ? null : "ingest their catalogue (Shopify feed / brand input API)",
          },
          {
            key: "feed", present: !!igConn,
            evidence: igConn ? `@${(igConn.consent as any)?.username ?? "connected"} · live` : "not connected",
            dispatch: igConn ? null : "Instagram Connect — owner-authorized feed",
          },
          {
            key: "editorial", present: magazine != null,
            evidence: magazine != null ? `${(magazine as any).total} pages in L'Officiel` : "not in the magazine",
            dispatch: null, // editorial is earned, not dispatched
          },
          {
            // The real descriptions live in organizations.description (~525
            // orgs); metadata.description was the minority slot. Same repoint
            // as the view's ax_story (144 -> 669 measured).
            key: "story", present: !!description,
            evidence: description ? "profile on file" : "no profile text",
            dispatch: description ? null : "read a profile from their surface",
          },
        ];
        const present = axes.filter((a) => a.present).length;
        const band = present >= 5 ? "embedded" : present >= 3 ? "established" : present >= 1 ? "emerging" : "absent";
        const authentication = {
          score: present, of: axes.length, band,
          axes,
          gaps: axes.filter((a) => a.dispatch).map((a) => ({ need: a.key, dispatch: a.dispatch })),
        };

        // Prestige = L'Officiel's own editorial (the magazine footprint),
        // never the competitor Guest Book (operator 2026-07-19). guestbook_pages
        // stays empty client-facing — the "IN L'OFFICIEL" block is the credit.
        const identity = {
          org_id: orgId,
          name: org?.name ?? orgRow?.name ?? orgRow?.business_name ?? null,
          category: org?.concierge_category ?? (meta.kind as string) ?? null,
          city: org?.city ?? null,
          logo: (orgRow as any)?.logo_url ?? null,
          instagram: org?.instagram ?? (meta.instagram as string) ?? null,
          website: siteDead ? null : (org?.website ?? orgRow?.website ?? null),
          phone: org?.phone ?? null,
          lead_image: org?.lead_image ?? null,
          lat: (orgRow as any)?.latitude ?? null,
          lon: (orgRow as any)?.longitude ?? null,
          featured: magazine != null,
          guestbook_pages: [] as number[],
        };
        // THE VILLA WELD — read half (2026-07-20). A villa org is an empty
        // shell until it follows organizations.metadata.canonical_property_id
        // into the property substrate. The link is written ON THE ORG SIDE by
        // the villa-weld resolver (never properties.owner_org_id — that slot is
        // the single Sibarth agency and overloading it reproduces the mess).
        // canonical_view=true resolves through v_villa_canonical (the rich,
        // name-deduped surface keyed by property id); the rest fall back to the
        // raw properties row. Additive, no new join key — the dossier already
        // holds orgRow.metadata. Seasonal rates ride the same price_observations
        // overlay groundVillas() uses (entity_id = the property id); reported,
        // never bound here (the bind gate owns bindability).
        let villa: Record<string, unknown> | null = null;
        const canonicalPropertyId = meta.canonical_property_id as string | undefined;
        if (canonicalPropertyId) {
          const { data: vc } = await supabase
            .from("v_villa_canonical")
            .select("id, name, region, base_price, price_currency, bedrooms_max, bedrooms_min, guests_estimate, price_verdict, lead_image, source_url")
            .eq("id", canonicalPropertyId)
            .maybeSingle();
          if (vc) {
            villa = { ...vc, canonical_view: true };
          } else {
            const { data: pr } = await supabase
              .from("properties")
              .select("id, name, region, base_price, price_currency, specs, source_url")
              .eq("id", canonicalPropertyId)
              .maybeSingle();
            if (pr) {
              const specs = (pr.specs ?? {}) as Record<string, unknown>;
              const bedsMax = (specs.bedrooms_max as number | undefined) ?? null;
              villa = {
                id: pr.id, name: pr.name, region: pr.region,
                base_price: pr.base_price, price_currency: pr.price_currency,
                bedrooms_max: bedsMax, bedrooms_min: (specs.bedrooms_min as number | undefined) ?? null,
                guests_estimate: bedsMax != null ? bedsMax * 2 : null,
                price_verdict: null, lead_image: null, source_url: pr.source_url,
                canonical_view: false,
              };
            }
          }
          if (villa) {
            // Seasonal rate overlay for the MATCHED listing (entity_id = the
            // property id). One agency's own price claims — unit+currency are
            // reliable here (WIMCO per_night, others per_week); the bind gate
            // owns bindability, this only REPORTS.
            const { data: seasons } = await supabase
              .from("price_observations")
              .select("season_label, rate, rate_unit, currency, source, method, observed_at, season_start, season_end, bindable_until")
              .eq("entity_id", canonicalPropertyId)
              .eq("is_superseded", false)
              .order("observed_at", { ascending: false })
              .limit(12);
            villa.match = meta.canonical_property_match ?? null;
            villa.seasons = seasons ?? [];

            // THE CLUSTER METRICS — a villa is listed by 2-4 agencies; the org's
            // canonical property is ONE of them. v_villa_metrics aggregates the
            // whole cluster (agencies, sleeps, calendar, place, seasonal price
            // shapes) keyed by villa_key. Bridge property_id -> villa_key through
            // v_villa_listing (the only surface holding both keys). This also
            // reaches villas v_villa_canonical drops (no image / out of band).
            const { data: bridge } = await supabase
              .from("v_villa_listing")
              .select("villa_key")
              .eq("property_id", canonicalPropertyId)
              .limit(1)
              .maybeSingle();
            let m: Record<string, any> | null = null;
            if (bridge?.villa_key) {
              const { data: metrics } = await supabase
                .from("v_villa_metrics")
                .select("villa_key, display_name, agencies, channel_count, bedrooms_min, bedrooms_max, sleeps, sleeps_status, calendar_status, quartier_variants, nearest_dining_m, amenities_within_1km, price_shapes")
                .eq("villa_key", bridge.villa_key)
                .maybeSingle();
              m = metrics ?? null;
            }

            // PRICE — never assert a period we do not hold. Prefer the matched
            // listing's own observation (unit+currency present; v_villa_metrics'
            // price_shapes omits currency). A price with no single period is
            // "on request". seasonal = an observed seasonal/festive shape across
            // the cluster, else >1 season row on the matched listing.
            const seas = (seasons ?? []) as any[];
            const units = [...new Set(seas.map((s) => s.rate_unit).filter(Boolean))];
            const currs = [...new Set(seas.map((s) => s.currency).filter(Boolean))];
            const rates = seas.map((s) => Number(s.rate)).filter((n) => Number.isFinite(n));
            const shapes: any[] = Array.isArray(m?.price_shapes) ? m!.price_shapes : [];
            const seasonal = shapes.some((s) => s.shape === "seasonal" || s.shape === "festive") || seas.length > 1;
            const price = (rates.length && units.length === 1)
              ? { from: Math.min(...rates), unit: units[0], currency: currs.length === 1 ? currs[0] : null, seasonal }
              : { from: null, unit: null, currency: currs[0] ?? null, seasonal, on_request: true };

            // THE VILLA BLOCK (spec 2026-07-20) — ADDITIVE; every existing key
            // above is preserved, the cluster truth is layered on.
            const bMin = (m?.bedrooms_min as number | null) ?? (villa.bedrooms_min as number | null) ?? null;
            const bMax = (m?.bedrooms_max as number | null) ?? (villa.bedrooms_max as number | null) ?? null;
            villa.bedrooms = { min: bMin, max: bMax };
            villa.sleeps = (m?.sleeps as number | null) ?? (villa.guests_estimate as number | null) ?? null;
            villa.agencies = (m?.agencies as string[] | null) ?? [];
            villa.channel_count = (m?.channel_count as number | null) ?? ((m?.agencies as string[] | null)?.length ?? null);
            villa.calendar_status = (m?.calendar_status as string | null) ?? "unknown";
            // v_villa_metrics exposes only quartier_variants[] (not the base
            // view's canonicalized `quartier`); take the first variant.
            villa.quartier = ((m?.quartier_variants as string[] | null) ?? [])[0] ?? null;
            villa.nearest_dining_m = (m?.nearest_dining_m as number | null) ?? null;
            villa.amenities_within_1km = (m?.amenities_within_1km as number | null) ?? null;
            villa.price = price;
            villa.price_shapes = m?.price_shapes ?? null;
            villa.metrics_key = (m?.villa_key as string | null) ?? null;

            // The profile's face. The org's own lead_image is the 2024 site
            // scrape (wp-content hotlinks, measured 404 on the weld's verify
            // pass); the property's canonical crawl is the live observation.
            // Freshest witness wins — same rule as every other field.
            if (villa.lead_image) identity.lead_image = villa.lead_image;
          }
        }
        return new Response(JSON.stringify({
          identity,
          authentication,
          magazine,
          villa,
          org: org
            ? { ...org, website: siteDead ? null : (org.website ?? orgRow?.website ?? null), description }
            : (orgRow ? { website: siteDead ? null : orgRow.website, description } : null),
          photos,
          features,
          other_citations,
          products: groupByName(products ?? []),
          product_count: productCount ?? 0,
          story,
        }), { headers: CORS });
      }
      case "requests": {
        // The living thread: a client re-enters their requests by the quote
        // ids their device holds (uuids as bearer — device-bound in v1, user-
        // bound at the P7 promote). Status is read fresh, never cached: the
        // heartbeat of the loop is the house's actual state, not theater.
        const ids: string[] = (brief?.quote_ids ?? []).slice(0, 50);
        if (!ids.length) return new Response(JSON.stringify({ requests: [] }), { headers: CORS });
        const { data: quotes, error: qErr } = await supabase
          .from("concierge_quotes")
          .select("id, status, request_summary, arrival_date, departure_date, guest_count, line_items, created_at")
          .in("id", ids)
          .order("created_at", { ascending: false });
        if (qErr) throw qErr;
        const { data: tasks } = await supabase
          .from("agent_tasks")
          .select("status, metadata")
          .in("metadata->>quote_id", ids);
        const taskTally: Record<string, { open: number; done: number }> = {};
        for (const t of tasks ?? []) {
          const qid = (t.metadata as Record<string, unknown>)?.quote_id as string;
          if (!qid) continue;
          taskTally[qid] ??= { open: 0, done: 0 };
          if (t.status === "completed") taskTally[qid].done++;
          else taskTally[qid].open++;
        }
        return new Response(JSON.stringify({
          requests: (quotes ?? []).map((q) => ({
            id: q.id,
            status: q.status,
            summary: q.request_summary,
            arrival: q.arrival_date,
            departure: q.departure_date,
            guests: q.guest_count,
            lines: Array.isArray(q.line_items) ? q.line_items.length : 0,
            sourcing_open: taskTally[q.id]?.open ?? 0,
            sourcing_done: taskTally[q.id]?.done ?? 0,
            created_at: q.created_at,
          })),
        }), { headers: CORS });
      }
      case "rules": {
        const { data, error } = await supabase
          .from("dependency_rules")
          .select("trigger_need, implies_need, relation, priority")
          .eq("active", true)
          .order("priority");
        if (error) throw error;
        return new Response(JSON.stringify({ rules: data ?? [] }), { headers: CORS });
      }
      case "decompose": {
        const tree = await decompose(brief);
        return new Response(JSON.stringify({ need_tree: tree }), { headers: CORS });
      }
      case "ground": {
        const tree = await decompose(brief);
        const grounded = await ground(brief, tree);
        return new Response(JSON.stringify({ need_tree: tree, grounded }), { headers: CORS });
      }
      case "assemble": {
        const identity = await callerIdentity(req);
        const result = await assemble(brief, selections, identity);
        return new Response(JSON.stringify(result), { headers: CORS });
      }
      default:
        return new Response(JSON.stringify({ error: `unknown action: ${action}` }), { status: 400, headers: CORS });
    }
  } catch (e) {
    console.error("concierge-ground error:", e);
    return new Response(JSON.stringify({ error: String(e?.message ?? e) }), { status: 500, headers: CORS });
  }
});
