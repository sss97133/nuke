// https://nuke.ag/mcp, rebuilt 2027-01-01. mcp-connector held 58 tools over the service key and most answered administrators
// only; its log showed 7 calls by one person. This one serves the few that work for anyone who signs in. Wiring only: the server
// is server.ts, the tools are tools.ts.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { noteUsage, openUsage, reportUsage } from "../_shared/apiUsage.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { publicClient } from "../_shared/vehicleReader.ts";
import { initAdvisorHandlers } from "../mcp-connector/advisor/protocol.ts";
import { opensPicture } from "./ownCars.ts";
import { createServer, type Login } from "./server.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const KEY = projectSecretKey()!;
const sb = createClient(URL_, KEY, { auth: { persistSession: false, autoRefreshToken: false } });

initAdvisorHandlers({
  sb: () => sb,
  visitor: publicClient,
  callEdgeApi: () => Promise.reject(new Error("not available here")), // the public scope never calls it
});

/** An OAuth login or an API key of a person. The project's own key is not a person and is refused. */
async function login(req: Request, asked: string): Promise<Login> {
  const bearer = /^Bearer (.+)$/.exec(req.headers.get("Authorization") ?? "")?.[1];
  const raw = bearer ?? req.headers.get("X-API-Key") ?? "";
  const oauth = /^nuke_oauth_[a-f0-9]{64}$/.test(raw);
  if (!oauth && !raw.startsWith("nk_live_")) return { ok: false, status: 401, error: "Sign in to Nuke again" };
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(oauth ? raw : raw.slice(8)));
  const hash = "sha256_" + Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  // Counted under the name open_api_usage and the usage page know the connector by.
  const { data, error } = await sb.rpc("check_api_key_rate_limit", { p_key_hash: hash, p_endpoint: `mcp-connector:${asked}` });
  if (error) return { ok: false, status: 503, error: "Sign-in could not be checked. Try again in a minute." };
  if (!data?.allowed) {
    return data?.error === "rate_limit_exceeded"
      ? { ok: false, status: 429, error: "Too many requests on this login. Try again later." }
      : { ok: false, status: 401, error: "This sign-in has ended. Sign in to Nuke again." };
  }
  openUsage(req, sb, data);
  return {
    ok: true,
    caller: {
      userId: data.user_id ?? undefined,
      scopes: Array.isArray(data.scopes) ? data.scopes.map(String) : [],
      ...(oauth ? { oauthToken: raw } : {}),
      ...(typeof data.agent === "string" ? { agent: data.agent } : {}),
    },
  };
}

Deno.serve(reportUsage(createServer({
  login,
  note: (req, outcome) => noteUsage(req, { outcome }),
  rpc: async (fn, args) => await sb.rpc(fn, args),
  opensPicture,
  insertPhoto: async (row) => await sb.from("vehicle_images").insert(row),
  fileFact: async (body) => {
    const res = await fetch(`${URL_}/functions/v1/ingest-observation`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(30_000),
    });
    const data = await res.json().catch(() => null);
    if (!res.ok) console.error(`[nuke-mcp] ingest-observation ${res.status}`);
    return { ok: res.ok, data };
  },
})));
