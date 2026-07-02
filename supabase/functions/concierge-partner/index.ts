// concierge-partner — the partner inventory port.
//
// Merchants grant the house read access to their back office; the house
// becomes their salesperson. This function is the entire surface of that
// grant: register the connection, pull the inventory, mirror the health
// back to the partner. House-operated for now (service-role only) — the
// self-serve form page fronts this same API later.
//
// Trust law: everything landed here is T1 'partner_feed' (first-party
// merchant testimony). That is what makes it SELLABLE — the item-level
// bind predicate (concierge_product_bindable) only passes T1 partner_feed
// rows fresh within the window. Scraped/OCR inventory displays; consented
// inventory sells. That asymmetry IS the merchant's reason to connect.
//
// Discipline: supersede-never-overwrite. A price change closes the old row
// (is_superseded, superseded_by) and opens a new one; history stays legible.
// Every pull writes a sync_run row — success is rows landed, not exit 0.

import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
};

const SHOPIFY_API_VERSION = "2024-10";

type ShopifyProduct = {
  id: number;
  title: string;
  body_html?: string;
  product_type?: string;
  handle?: string;
  status?: string;
  images?: { src: string }[];
  variants?: { id: number; title: string; price: string; available?: boolean }[];
};

function productKind(productType: string | undefined): string {
  const t = (productType ?? "").toLowerCase();
  if (/art|painting|sculpture|print|photograph/.test(t)) return "artwork";
  if (/spa|massage|treatment/.test(t)) return "treatment";
  if (/experience|excursion|charter|class/.test(t)) return "experience";
  return "retail_item";
}

function stripHtml(html: string | undefined): string | null {
  if (!html) return null;
  const text = html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
  return text.length ? text.slice(0, 600) : null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });

  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  // House-operated organ: the gateway has already verified the bearer's
  // signature (verify_jwt); we additionally require the service_role claim.
  // Partner self-serve arrives later behind its own scoped tokens, not here.
  const bearer = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const role = (() => {
    try {
      const p = bearer.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
      return JSON.parse(atob(p)).role as string;
    } catch { return null; }
  })();
  if (role !== "service_role") {
    return new Response(JSON.stringify({ error: "house door" }), { status: 401, headers: CORS });
  }

  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey);
  const body = await req.json().catch(() => ({}));
  const action = body.action as string;

  // ── register: the grant becomes a row ────────────────────────────────────
  if (action === "register") {
    const { org_id, channel, endpoint, token, mandate, access_tier, consent } = body;
    if (!org_id || !channel) {
      return new Response(JSON.stringify({ error: "org_id and channel required" }), { status: 400, headers: CORS });
    }

    let credential_secret_id: string | null = null;
    if (token) {
      const { data, error } = await supabase.rpc("concierge_store_partner_secret", {
        p_name: `partner:${channel}:${org_id}`,
        p_secret: token,
      });
      if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: CORS });
      credential_secret_id = data;
    }

    const { data: conn, error } = await supabase
      .from("concierge_partner_connections")
      .upsert({
        org_id,
        channel,
        endpoint: endpoint ?? null,
        credential_secret_id,
        mandate: mandate ?? "display",
        access_tier_default: access_tier ?? "public",
        consent: consent ?? {},
        status: (token || endpoint) ? "connected" : "invited",
        next_sync_at: new Date().toISOString(),
      }, { onConflict: "org_id,channel" })
      .select("id, org_id, channel, status, mandate, access_tier_default")
      .single();
    if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: CORS });
    return new Response(JSON.stringify({ connection: conn }), { headers: CORS });
  }

  // ── sync: pull the consented inventory, land T1 rows ─────────────────────
  if (action === "sync") {
    const { connection_id } = body;
    const { data: conn, error: connErr } = await supabase
      .from("concierge_partner_connections")
      .select("*")
      .eq("id", connection_id)
      .single();
    if (connErr || !conn) {
      return new Response(JSON.stringify({ error: "connection not found" }), { status: 404, headers: CORS });
    }
    if (conn.status === "revoked") {
      return new Response(JSON.stringify({ error: "connection revoked" }), { status: 409, headers: CORS });
    }
    if (conn.channel !== "shopify") {
      return new Response(JSON.stringify({ error: `channel ${conn.channel} has no sync driver yet` }), { status: 422, headers: CORS });
    }

    const { data: run } = await supabase
      .from("concierge_partner_sync_runs")
      .insert({ connection_id })
      .select("id")
      .single();

    const finish = async (patch: Record<string, unknown>, connPatch: Record<string, unknown>) => {
      await supabase.from("concierge_partner_sync_runs")
        .update({ finished_at: new Date().toISOString(), ...patch })
        .eq("id", run!.id);
      await supabase.from("concierge_partner_connections")
        .update({
          updated_at: new Date().toISOString(),
          last_sync_at: new Date().toISOString(),
          next_sync_at: new Date(Date.now() + conn.sync_interval_minutes * 60_000).toISOString(),
          ...connPatch,
        })
        .eq("id", conn.id);
    };

    try {
      const shop = (conn.endpoint ?? "").replace(/^https?:\/\//, "").replace(/\/.*$/, "");
      if (!shop) throw new Error("connection has no shop endpoint");

      const token: string | null = conn.credential_secret_id
        ? (await supabase.rpc("concierge_read_partner_secret", { p_connection_id: conn.id })).data
        : null;
      const method = token ? "shopify_admin_api" : "shopify_public_feed";

      // Pull every page. Admin API when credentialed; the shop's own
      // published products.json otherwise (still consented — they registered).
      const products: ShopifyProduct[] = [];
      if (token) {
        let url: string | null =
          `https://${shop}/admin/api/${SHOPIFY_API_VERSION}/products.json?limit=250&status=active`;
        while (url) {
          const res: Response = await fetch(url, { headers: { "X-Shopify-Access-Token": token } });
          if (!res.ok) throw new Error(`shopify admin ${res.status}: ${(await res.text()).slice(0, 200)}`);
          products.push(...((await res.json()).products ?? []));
          const link = res.headers.get("link") ?? "";
          url = link.match(/<([^>]+)>;\s*rel="next"/)?.[1] ?? null;
        }
      }
      let partial = false;
      if (!token) {
        for (let page = 1; page <= 20; page++) {
          const res = await fetch(`https://${shop}/products.json?limit=250&page=${page}`);
          if (!res.ok) throw new Error(`shopify public feed ${res.status}`);
          const batch: ShopifyProduct[] = (await res.json()).products ?? [];
          products.push(...batch);
          if (batch.length < 250) break;
          if (page === 20) partial = true; // cap hit with a full page — catalog continues
        }
      }

      // Existing live rows from this connection, keyed by external id.
      // Paginated: PostgREST silently caps un-ranged reads at 1,000 rows,
      // which under-fills the dedup map and re-lands known items (caught
      // live on the MC2 catalog, 2026-07-02).
      const existing: { id: string; name: string; price: number | null; provenance: Record<string, unknown> }[] = [];
      for (let from = 0; ; from += 1000) {
        const { data: page, error: exErr } = await supabase
          .from("concierge_products")
          .select("id, name, price, provenance")
          .eq("org_id", conn.org_id)
          .eq("source", "partner_feed")
          .eq("status", "live")
          .eq("is_superseded", false)
          .filter("provenance->>connection_id", "eq", conn.id)
          .range(from, from + 999);
        if (exErr) throw new Error(`existing fetch failed: ${exErr.message}`);
        existing.push(...(page ?? []));
        if ((page ?? []).length < 1000) break;
      }
      const byExternal = new Map(
        existing.map((r) => [String(r.provenance?.external_id), r]),
      );

      let landed = 0;
      let superseded = 0;
      const seenExternal = new Set<string>();
      const toLand: Record<string, unknown>[] = [];
      const priorIds = new Map<string, string>(); // external_id → prior row id

      const observedAt = new Date().toISOString();
      for (const p of products) {
        if (p.status && p.status !== "active") continue;
        const variant = p.variants?.[0];
        const price = variant ? Number(variant.price) : null;
        const externalId = String(p.id);
        seenExternal.add(externalId);

        const prior = byExternal.get(externalId);
        if (prior && Number(prior.price) === price && prior.name === p.title) continue;
        if (prior) priorIds.set(externalId, prior.id);

        toLand.push({
          org_id: conn.org_id,
          name: p.title,
          description: stripHtml(p.body_html),
          kind: productKind(p.product_type),
          price,
          currency: "EUR",
          price_unit: "each",
          source: "partner_feed",
          method,
          observed_at: observedAt,
          trust: "T1",
          confidence_score: token ? 0.99 : 0.95,
          provenance: {
            connection_id: conn.id,
            external_id: externalId,
            url: p.handle ? `https://${shop}/products/${p.handle}` : `https://${shop}`,
          },
          media: p.images?.length ? { images: p.images.slice(0, 4).map((i) => i.src) } : {},
          structured_data: { product_type: p.product_type ?? null, variants: (p.variants ?? []).length },
          access_tier: conn.access_tier_default,
          status: "live",
        });
      }

      // Chunked batch landing — the 150s gateway budget can't afford row-trips.
      for (let i = 0; i < toLand.length; i += 200) {
        const chunk = toLand.slice(i, i + 200);
        const { data: freshRows, error: insErr } = await supabase
          .from("concierge_products")
          .insert(chunk)
          .select("id, provenance");
        if (insErr) throw new Error(`land failed: ${insErr.message}`);
        landed += freshRows!.length;
        // chain supersede pointers for the (rare) changed items
        for (const fresh of freshRows!) {
          const ext = String(fresh.provenance?.external_id);
          const priorId = priorIds.get(ext);
          if (priorId) {
            await supabase.from("concierge_products")
              .update({ is_superseded: true, superseded_by: fresh.id })
              .eq("id", priorId);
            superseded++;
          }
        }
      }

      // Items the merchant delisted: close them out (retired, not deleted).
      // A partial pull saw only a prefix of the catalog — absence proves
      // nothing, so the retire pass only runs on complete pulls.
      const delisted = partial ? [] : [...byExternal.entries()]
        .filter(([ext]) => !seenExternal.has(ext))
        .map(([, row]) => row.id);
      for (let i = 0; i < delisted.length; i += 200) {
        await supabase.from("concierge_products")
          .update({ status: "retired" })
          .in("id", delisted.slice(i, i + 200));
      }
      superseded += delisted.length;

      await finish(
        {
          ok: true,
          items_seen: products.length,
          items_landed: landed,
          items_superseded: superseded,
          error: partial ? `partial: page cap reached at ${products.length}; catalog continues` : null,
        },
        { status: "connected", last_sync_count: landed, last_error: null },
      );
      return new Response(
        JSON.stringify({ ok: true, method, seen: products.length, landed, superseded, partial }),
        { headers: CORS },
      );
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      await finish({ ok: false, error: msg }, { status: "error", last_error: msg });
      return new Response(JSON.stringify({ ok: false, error: msg }), { status: 502, headers: CORS });
    }
  }

  // ── status: the merchant-facing mirror ───────────────────────────────────
  if (action === "status") {
    const { connection_id, org_id } = body;
    let q = supabase.from("concierge_partner_connections")
      .select("id, org_id, channel, endpoint, mandate, access_tier_default, status, last_sync_at, last_sync_count, last_error");
    q = connection_id ? q.eq("id", connection_id) : q.eq("org_id", org_id);
    const { data: conns, error } = await q;
    if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: CORS });

    const enriched = await Promise.all((conns ?? []).map(async (c) => {
      const { count: live } = await supabase
        .from("concierge_products")
        .select("id", { count: "exact", head: true })
        .eq("org_id", c.org_id).eq("source", "partner_feed")
        .eq("status", "live").eq("is_superseded", false);
      const { data: runs } = await supabase
        .from("concierge_partner_sync_runs")
        .select("started_at, ok, items_seen, items_landed, error")
        .eq("connection_id", c.id)
        .order("started_at", { ascending: false })
        .limit(5);
      return { ...c, live_products: live ?? 0, recent_runs: runs ?? [] };
    }));
    return new Response(JSON.stringify({ connections: enriched }), { headers: CORS });
  }

  return new Response(JSON.stringify({ error: `unknown action: ${action}` }), { status: 400, headers: CORS });
});
