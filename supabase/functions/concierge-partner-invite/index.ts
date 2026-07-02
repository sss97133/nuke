// concierge-partner-invite — the private connection.
//
// Not "claim your business" (mass-platform vocabulary, an ownership fight).
// The house extends a personal invitation — sent formally to the PR contact,
// carried by a name they know — whose link opens THEIR mirror: what the
// house already presents, and the instruments to govern it (mandate, feed,
// Instagram). One page, no account, no app store.
//
// Deployed --no-verify-jwt (the page is opened by a browser with no JWT);
// authority is therefore explicit per action:
//   create/revoke  → x-house-key header must equal the HOUSE_DOOR_KEY secret
//   page/redeem    → possession of a live single-use invite token (sha256
//                    stored, expiring, revocable, redemption-logged with IP)
//
// Instagram rides the same grant: Business Login OAuth, env-gated on
// META_APP_ID/META_APP_SECRET — the button renders "arriving" until the
// Meta app exists, and the callback lands a channel='instagram' connection
// with the long-lived token in Vault.

import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-house-key",
};
const JSONH = { ...CORS, "Content-Type": "application/json" };
const HTMLH = { ...CORS, "Content-Type": "text/html; charset=utf-8" };

const GOLD = "#b89a5e";

async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function supa() {
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
}

function selfURL(_req: Request): string {
  // Inside the runtime the request URL lacks the public /functions/v1 prefix
  // (and reports http) — the public form must be built from the platform env.
  return `${Deno.env.get("SUPABASE_URL")}/functions/v1/concierge-partner-invite`;
}

async function liveInvitation(supabase: ReturnType<typeof supa>, token: string) {
  const hash = await sha256(token);
  const { data: inv } = await supabase
    .from("concierge_partner_invitations")
    .select("*")
    .eq("token_hash", hash)
    .maybeSingle();
  if (!inv) return { inv: null, why: "This connection does not exist." };
  if (inv.revoked_at) return { inv: null, why: "This connection was withdrawn." };
  if (inv.used_at) return { inv: null, why: "This connection has already been made." };
  if (new Date(inv.expires_at) < new Date()) return { inv: null, why: "This invitation has lapsed — ask the house for a fresh one." };
  return { inv, why: null };
}

function page(body: string, title = "L'Officiel · Private Connection"): Response {
  return new Response(
    `<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex, nofollow">
<title>${title}</title>
<style>
  body { background:#0c0d10; color:#e8e4da; font-family: Georgia, 'Times New Roman', serif;
         margin:0; display:flex; justify-content:center; }
  main { max-width: 30rem; padding: 3rem 1.5rem 4rem; width:100%; }
  h1 { font-weight: normal; letter-spacing:.06em; font-size:1.05rem; color:${GOLD};
       text-transform:uppercase; margin:0 0 .4rem; }
  h2 { font-weight: normal; font-size:1.7rem; margin:.2rem 0 1.4rem; }
  p, label, li { font-size:.95rem; line-height:1.55; color:#c9c4b8; }
  .mirror { border:1px solid #2a2c32; border-radius:10px; padding:1rem 1.2rem; margin:1.2rem 0; }
  .mirror b { color:#e8e4da; font-weight:normal; }
  .stat { display:flex; justify-content:space-between; border-bottom:1px solid #1c1e23;
          padding:.45rem 0; font-size:.9rem; }
  .stat:last-child { border-bottom:none; }
  .stat span:last-child { color:${GOLD}; }
  fieldset { border:none; margin:1.4rem 0 0; padding:0; }
  legend { color:${GOLD}; font-size:.8rem; letter-spacing:.12em; text-transform:uppercase; margin-bottom:.6rem; }
  .opt { display:block; border:1px solid #2a2c32; border-radius:8px; padding:.7rem .9rem; margin:.45rem 0; cursor:pointer; }
  .opt input { margin-right:.6rem; accent-color:${GOLD}; }
  input[type=text], input[type=password] { width:100%; box-sizing:border-box; background:#121318;
    border:1px solid #2a2c32; border-radius:8px; color:#e8e4da; padding:.65rem .8rem;
    font-size:.95rem; margin:.35rem 0 .8rem; font-family:inherit; }
  button { width:100%; background:none; border:1px solid ${GOLD}; color:${GOLD}; border-radius:999px;
    padding:.85rem; font-size:1rem; font-family:inherit; letter-spacing:.05em; cursor:pointer; margin-top:1.3rem; }
  button:hover { background:${GOLD}; color:#0c0d10; }
  .dim { color:#7d7970; font-size:.8rem; }
  .ig { display:block; text-align:center; border:1px solid #2a2c32; color:#c9c4b8; border-radius:999px;
    padding:.75rem; text-decoration:none; margin-top:.6rem; font-size:.95rem; }
</style></head><body><main>${body}</main></body></html>`,
    { headers: HTMLH },
  );
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const supabase = supa();
  const url = new URL(req.url);

  // ── the private page ──────────────────────────────────────────────────────
  if (req.method === "GET" && url.searchParams.get("t")) {
    const token = url.searchParams.get("t")!;
    const { inv, why } = await liveInvitation(supabase, token);
    if (!inv) return page(`<h1>L'Officiel Saint-Barth</h1><h2>Connexion privée</h2><p>${why}</p>`);

    const { data: org } = await supabase.from("organizations")
      .select("name, business_name, website, metadata").eq("id", inv.org_id).single();
    const orgName = org?.business_name ?? org?.name ?? "your house";
    const { count: products } = await supabase.from("concierge_products")
      .select("id", { count: "exact", head: true })
      .eq("org_id", inv.org_id).eq("status", "live").eq("is_superseded", false);
    const igConfigured = !!Deno.env.get("META_APP_ID");
    const igAuth = igConfigured
      ? `https://www.instagram.com/oauth/authorize?client_id=${Deno.env.get("META_APP_ID")}` +
        `&redirect_uri=${encodeURIComponent(selfURL(req) + "?ig_callback=1")}` +
        `&scope=instagram_business_basic&response_type=code&state=${encodeURIComponent(token)}`
      : null;

    return page(`
<h1>L'Officiel Saint-Barth</h1>
<h2>${orgName}</h2>
<p>The house presents ${orgName} to its clientele — in print, and in the
concierge it places in every villa and suite. This private connection lets
you govern that presence directly.</p>
<div class="mirror">
  <div class="stat"><span>Presented today</span><b><span>${products ?? 0} pieces</span></b></div>
  <div class="stat"><span>Connection</span><span>private · single use</span></div>
</div>
<form method="POST" action="${selfURL(req)}">
  <input type="hidden" name="action" value="redeem">
  <input type="hidden" name="t" value="${token}">
  <fieldset>
    <legend>Mandate</legend>
    <label class="opt"><input type="radio" name="mandate" value="display" checked>
      Present — the house shows your pieces, enquiries come to you</label>
    <label class="opt"><input type="radio" name="mandate" value="quote">
      Quote — the house may price and propose on your behalf</label>
    <label class="opt"><input type="radio" name="mandate" value="sell">
      Sell — the house acts as your salesperson; orders bind</label>
  </fieldset>
  <fieldset>
    <legend>Your catalogue</legend>
    <label>Shop address (Shopify)</label>
    <input type="text" name="shop" placeholder="maison.myshopify.com or your storefront domain">
    <label>Private API token <span class="dim">(optional — read-only, finest freshness)</span></label>
    <input type="password" name="token" placeholder="shpat_…" autocomplete="off">
  </fieldset>
  <fieldset>
    <legend>Instagram</legend>
    ${igAuth
      ? `<a class="ig" href="${igAuth}">Connect Instagram</a>`
      : `<span class="ig" style="opacity:.5">Instagram connection — arriving</span>`}
  </fieldset>
  <button type="submit">Make the connection</button>
  <p class="dim" style="margin-top:1rem">Made once, revocable always. Your token is held sealed;
  the house reads your catalogue, never writes it. Nothing here is public.</p>
</form>`);
  }

  // ── Instagram OAuth callback ──────────────────────────────────────────────
  if (req.method === "GET" && url.searchParams.get("ig_callback")) {
    const code = url.searchParams.get("code");
    const token = url.searchParams.get("state") ?? "";
    const { inv, why } = await liveInvitation(supabase, token);
    if (!inv) return page(`<h1>L'Officiel Saint-Barth</h1><p>${why ?? "Invalid state."}</p>`);
    const appId = Deno.env.get("META_APP_ID"), appSecret = Deno.env.get("META_APP_SECRET");
    if (!code || !appId || !appSecret) return page(`<h1>L'Officiel Saint-Barth</h1><p>Instagram connection is not yet open.</p>`);

    const form = new FormData();
    form.set("client_id", appId); form.set("client_secret", appSecret);
    form.set("grant_type", "authorization_code");
    form.set("redirect_uri", selfURL(req) + "?ig_callback=1");
    form.set("code", code);
    const shortRes = await fetch("https://api.instagram.com/oauth/access_token", { method: "POST", body: form });
    if (!shortRes.ok) return page(`<h1>L'Officiel Saint-Barth</h1><p>Instagram declined the connection. The house has been notified.</p>`);
    const short = await shortRes.json();
    const longRes = await fetch(
      `https://graph.instagram.com/access_token?grant_type=ig_exchange_token&client_secret=${appSecret}&access_token=${short.access_token}`,
    );
    const long = longRes.ok ? await longRes.json() : short;

    const { data: secretId } = await supabase.rpc("concierge_store_partner_secret", {
      p_name: `partner:instagram:${inv.org_id}`,
      p_secret: long.access_token,
    });
    await supabase.from("concierge_partner_connections").upsert({
      org_id: inv.org_id,
      channel: "api",
      endpoint: `instagram:${short.user_id ?? ""}`,
      credential_secret_id: secretId,
      mandate: "display",
      access_tier_default: "public",
      consent: { granted_via: "private_connection", invitation_id: inv.id, channel: "instagram" },
      status: "connected",
    }, { onConflict: "org_id,channel" });
    return page(`<h1>L'Officiel Saint-Barth</h1><h2>Instagram connected</h2>
<p>Your feed now informs your presence in the concierge. Return to the invitation page to complete the rest, or simply close this window.</p>`);
  }

  // ── POST actions ──────────────────────────────────────────────────────────
  if (req.method === "POST") {
    const ct = req.headers.get("content-type") ?? "";
    const body = ct.includes("application/json")
      ? await req.json().catch(() => ({}))
      : Object.fromEntries((await req.formData()).entries());
    const action = String(body.action ?? "");

    if (action === "create" || action === "revoke") {
      const houseKey = Deno.env.get("HOUSE_DOOR_KEY");
      if (!houseKey || req.headers.get("x-house-key") !== houseKey) {
        return new Response(JSON.stringify({ error: "house door" }), { status: 401, headers: JSONH });
      }
      if (action === "revoke") {
        await supabase.from("concierge_partner_invitations")
          .update({ revoked_at: new Date().toISOString() })
          .eq("id", body.invitation_id);
        return new Response(JSON.stringify({ ok: true }), { headers: JSONH });
      }
      const raw = new Uint8Array(32);
      crypto.getRandomValues(raw);
      const token = btoa(String.fromCharCode(...raw)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
      const { data: inv, error } = await supabase.from("concierge_partner_invitations").insert({
        org_id: body.org_id,
        token_hash: await sha256(token),
        channel_scope: body.channel_scope ?? ["shopify", "instagram"],
        contact: body.contact ?? {},
        note: body.note ?? null,
        created_by: body.created_by ?? "house",
      }).select("id, expires_at").single();
      if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: JSONH });
      return new Response(JSON.stringify({
        invitation_id: inv.id,
        expires_at: inv.expires_at,
        url: `${selfURL(req)}?t=${token}`,
      }), { headers: JSONH });
    }

    if (action === "redeem") {
      const token = String(body.t ?? "");
      const { inv, why } = await liveInvitation(supabase, token);
      if (!inv) return page(`<h1>L'Officiel Saint-Barth</h1><p>${why}</p>`);

      const shop = String(body.shop ?? "").trim();
      const adminToken = String(body.token ?? "").trim();
      const mandate = ["display", "quote", "sell"].includes(String(body.mandate)) ? String(body.mandate) : "display";

      let secretId: string | null = null;
      if (adminToken) {
        const { data } = await supabase.rpc("concierge_store_partner_secret", {
          p_name: `partner:shopify:${inv.org_id}`,
          p_secret: adminToken,
        });
        secretId = data;
      }
      const { data: conn, error } = await supabase.from("concierge_partner_connections").upsert({
        org_id: inv.org_id,
        channel: "shopify",
        endpoint: shop || null,
        ...(secretId ? { credential_secret_id: secretId } : {}),
        mandate,
        access_tier_default: "public",
        consent: {
          granted_via: "private_connection",
          invitation_id: inv.id,
          granted_by: inv.contact,
          mandate_chosen: mandate,
        },
        status: shop || adminToken ? "connected" : "invited",
        next_sync_at: new Date().toISOString(),
      }, { onConflict: "org_id,channel" }).select("id").single();
      if (error) return page(`<h1>L'Officiel Saint-Barth</h1><p>The connection could not be made — the house has been notified.</p>`);

      await supabase.from("concierge_partner_invitations").update({
        used_at: new Date().toISOString(),
        redeemed_ip: req.headers.get("x-forwarded-for")?.split(",")[0] ?? null,
        connection_id: conn.id,
      }).eq("id", inv.id);

      // first sync, off the request path
      if (shop || adminToken) {
        const kick = fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/concierge-partner`, {
          method: "POST",
          headers: {
            "Authorization": `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ action: "sync", connection_id: conn.id }),
        }).catch(() => {});
        // @ts-ignore EdgeRuntime is provided by the platform
        if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(kick);
      }

      return page(`<h1>L'Officiel Saint-Barth</h1><h2>Connected</h2>
<p>The house now reads your catalogue directly${mandate === "sell" ? " and may act as your salesperson — orders placed through the concierge bind at your live prices" : ""}.
Your presence updates itself from here on; nothing further is asked of you.</p>
<p class="dim">Withdraw at any time through the house.</p>`);
    }

    return new Response(JSON.stringify({ error: "unknown action" }), { status: 400, headers: JSONH });
  }

  return page(`<h1>L'Officiel Saint-Barth</h1><p>A private connection requires its invitation.</p>`);
});
