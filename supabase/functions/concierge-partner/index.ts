/**
 * concierge-partner: a shop's own catalogue, kept in concierge_products. A partner's Shopify feed, or what an open store publishes for anyone:
 * a Shopify product feed or the WooCommerce store API. An open store (concierge_partner_connections.open_store) did not sign up, so its pieces
 * are T2 and never for sale here.
 *
 *   register {org_id, channel, endpoint?, mandate?, access_tier?, consent?, crawler_signature? | token?}
 *            a shop's grant becomes a connection. Sent again, it changes only what it names: that is how a shop's crawler signature
 *            {signature_input, signature, signature_agent?} is added, and renewed before its 90 days are over
 *   sync     {connection_id}           reads that one shop and lands it
 *   status   {connection_id | org_id}  the connection, its last runs, its live pieces
 *
 * feed.ts reads a Shopify shop, store.ts a WooCommerce one. concierge_partner_land lands the reading in one transaction: a changed piece
 * is superseded by its new row, never overwritten, and a piece is closed only when the shop's whole catalogue was read.
 * concierge_partner_miss records a shop that refused, with when to ask again. A shop's refusal answers 200 with ok false: it is on the
 * connection and in the job's own check (concierge_partner_feeds_check). A 5xx is our own failure.
 * Caller: cron concierge-partner-sync, one shop a call (service key). Migration 20261230093700_concierge_partner_feed_land.sql.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { isServiceCaller, requireWriteAuth, writeAuthResponse } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { type Io, keyOf, readShop, text } from "./feed.ts";
import { readStore } from "./store.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const denied = await requireWriteAuth(req, { headers: corsHeaders });
  if (denied) return denied;
  if (!(await isServiceCaller(req))) {
    return writeAuthResponse({ status: 403, reason: "service key required" }, corsHeaders);
  }
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const key = projectSecretKey() ?? "";
  if (!url || !key) return json({ error: "missing SUPABASE_URL or service key" }, 500);
  const db = createClient(url, key, {
    auth: { persistSession: false }, global: { headers: { "X-Nuke-Writer": "concierge-partner" } },
  });
  const body = await req.json().catch(() => ({}));

  if (body.action === "register") {
    const { org_id, channel, token, crawler_signature: signed, mandate, access_tier, consent } = body;
    if (!org_id || !channel) return json({ error: "org_id and channel required" }, 400);
    if (signed && !(text(signed.signature_input) && text(signed.signature))) {
      return json({ error: "crawler_signature needs signature_input and signature" }, 400);
    }
    const endpoint = text(body.endpoint);
    const secret = signed ? JSON.stringify(signed) : token;
    let credential_secret_id: string | null = null;
    if (secret) {
      // The vault keeps one secret to a name, and a renewed one is a new secret.
      const { data, error } = await db.rpc("concierge_store_partner_secret", {
        p_name: `partner:${channel}:${org_id}:${new Date().toISOString()}`, p_secret: secret,
      });
      if (error) return json({ error: error.message }, 500);
      credential_secret_id = data;
    }
    // A column left out keeps its value on a connection that exists, and takes the table's default on a new one.
    const { data: connection, error } = await db.from("concierge_partner_connections").upsert({
      org_id, channel, next_sync_at: new Date().toISOString(),
      ...(endpoint && { endpoint }), ...(credential_secret_id && { credential_secret_id }), ...((endpoint || secret) && { status: "connected" }),
      ...(mandate && { mandate }), ...(access_tier && { access_tier_default: access_tier }), ...(consent && { consent }),
    }, { onConflict: "org_id,channel" }).select("id, org_id, channel, status, mandate, access_tier_default").single();
    return error ? json({ error: error.message }, 500) : json({ connection });
  }

  if (body.action === "sync") {
    const { data: conn, error } = await db.from("concierge_partner_connections")
      .select("id, channel, endpoint, status, credential_secret_id, open_store").eq("id", body.connection_id).maybeSingle();
    if (error) return json({ error: error.message }, 500);
    if (!conn) return json({ error: "connection not found" }, 404);
    if (conn.status === "revoked") return json({ error: "connection revoked" }, 409);
    const shop = (conn.endpoint ?? "").replace(/^https?:\/\//, "").replace(/\/.*$/, "");
    if (!["shopify", "woocommerce"].includes(conn.channel) || !shop) return json({ error: `no feed to read: channel ${conn.channel}, endpoint ${shop || "none"}` }, 422);

    const { data: run, error: unopened } = await db.from("concierge_partner_sync_runs").insert({ connection_id: conn.id }).select("id").single();
    if (unopened) return json({ error: `the run could not be opened: ${unopened.message}` }, 500);
    // deno-lint-ignore no-explicit-any
    const call = async (fn: string, args: Record<string, unknown>): Promise<any> => {
      const { data, error } = await db.rpc(fn, args);
      if (error) throw new Error(`${fn}: ${error.message}`);
      return data;
    };
    try {
      const secret = conn.credential_secret_id ? await call("concierge_read_partner_secret", { p_connection_id: conn.id }) : null;
      const io: Io = {
        // Not archiveFetch: it goes out under a browser's name, and hides the headers a refusal comes with.
        get: (u, init) => fetch(u, init), // guardrail-allow: raw-fetch (a shop is asked under our own name or not at all)
        sleep: (ms) => new Promise((r) => setTimeout(r, ms)), now: () => Date.now(),
      };
      const { pieces, reading } = conn.channel === "woocommerce" ? await readStore(shop, io) : await readShop(shop, keyOf(secret), io, conn.open_store);
      return json(pieces.length
        ? await call("concierge_partner_land", { p_run: run.id, p_rows: pieces, p_reading: reading })
        : await call("concierge_partner_miss", { p_run: run.id, p_error: reading.stopped ?? "the shop publishes no pieces", p_reading: reading }));
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      console.error(`[concierge-partner] ${shop}: ${message}`);
      const { error: unrecorded } = await db.rpc("concierge_partner_miss", { p_run: run.id, p_error: message });
      return json({ ok: false, error: message, recorded: !unrecorded }, 500);
    }
  }

  if (body.action === "status") {
    const asked = db.from("concierge_partner_connections")
      .select("id, org_id, channel, endpoint, mandate, access_tier_default, status, last_sync_at, last_sync_count, last_error, read_whole_at, next_sync_at");
    const { data: conns, error } = await (body.connection_id ? asked.eq("id", body.connection_id) : asked.eq("org_id", body.org_id));
    if (error) return json({ error: error.message }, 500);
    return json({
      connections: await Promise.all((conns ?? []).map(async (c) => {
        const { count } = await db.from("concierge_products").select("id", { count: "exact", head: true })
          .eq("source", "partner_feed").eq("status", "live").eq("is_superseded", false).eq("provenance->>connection_id", c.id);
        const { data: runs } = await db.from("concierge_partner_sync_runs").select("started_at, ok, items_seen, items_landed, error")
          .eq("connection_id", c.id).order("started_at", { ascending: false }).limit(5);
        return { ...c, live_products: count ?? 0, recent_runs: runs ?? [] };
      })),
    });
  }

  return json({ error: `unknown action: ${body.action}` }, 400);
});
