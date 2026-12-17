/**
 * POST /api-v1-content-drafts — a person's connected agent drafts a post from a content pattern.
 *
 * Auth: an API key (`X-API-Key: nk_live_…`) or the connector's OAuth bearer (`nuke_oauth_…`), holding the
 * `draft:content` scope. The function passes only the authenticated key's id to submit_agent_content_draft; the
 * database reads the owner, the agent and the key's state from that key row, refuses a key that belongs to no
 * person, applies the per-key daily cap and checks every cited row is public. Owner, status, trust and confidence
 * are never read from the body. The draft is private to its owner until they approve it from their own session
 * (approve_agent_content_draft), which no key can call.
 *
 * Body: { pattern_key, blanks: { <name>: { value, unit?, source_reader?, source_row_ids?, reader_args?, sample_size? } },
 *         model?, vehicle_id?, image_ids?, sources? }
 * vehicle_id: the car a post is about (the key's person must own or manage it); image_ids: photos of that car, in order,
 * each picked for it by that person (owner_confirmed_photo). A market post has neither.
 * sources: what the post cites in its comments, [{ label, url|null, source, n|null, date_from, date_to }]; the database
 * requires at least one whenever the post shows a number and checks each entry's shape.
 */
import { createClient } from "jsr:@supabase/supabase-js@2";
import { authenticateWriter, writeAuthResponse } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-api-key",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KEY_OPTS = { apiKeys: { endpoint: "content-drafts", requiredScopes: ["draft:content"] } };

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

// Database refusals, by SQLSTATE, to the status the caller sees.
const STATUS_BY_CODE: Record<string, number> = { "42501": 403, P0001: 429, "22023": 400, "23514": 422, "22P02": 400 };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  // One authentication call: check_api_key_rate_limit spends one of the key's hourly calls each time it runs.
  const verdict = await authenticateWriter(req, KEY_OPTS);
  if (!verdict.ok) return writeAuthResponse(verdict, CORS);
  if (verdict.caller.kind !== "api_key" || !verdict.caller.keyId) {
    return json({ error: "Drafts are made by a connected agent's key with the draft:content scope" }, 403);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Body must be JSON" }, 400);
  }
  if (typeof body.pattern_key !== "string" || !body.blanks || typeof body.blanks !== "object" || Array.isArray(body.blanks)) {
    return json({ error: "pattern_key (string) and blanks (object) are required" }, 400);
  }
  if (body.model !== undefined && typeof body.model !== "string") return json({ error: "model must be a string" }, 400);
  if (body.vehicle_id !== undefined && (typeof body.vehicle_id !== "string" || !UUID.test(body.vehicle_id))) {
    return json({ error: "vehicle_id must be a uuid" }, 400);
  }
  if (body.image_ids !== undefined && (!Array.isArray(body.image_ids) || body.image_ids.length > 20
      || !body.image_ids.every((x) => typeof x === "string" && UUID.test(x)))) {
    return json({ error: "image_ids must be at most 20 uuids" }, 400);
  }
  if (body.sources !== undefined && !Array.isArray(body.sources)) return json({ error: "sources must be an array" }, 400);

  const url = Deno.env.get("SUPABASE_URL");
  const key = projectSecretKey();
  if (!url || !key) return json({ error: "Server misconfigured" }, 500);
  const supabase = createClient(url, key);
  const { data, error } = await supabase.rpc("submit_agent_content_draft", {
    p_api_key_id: verdict.caller.keyId,
    p_pattern_key: body.pattern_key,
    p_blanks: body.blanks,
    p_model: (body.model as string | undefined) ?? null,
    p_vehicle_id: (body.vehicle_id as string | undefined) ?? null,
    p_image_ids: (body.image_ids as string[] | undefined) ?? null,
    p_sources: (body.sources as unknown[] | undefined) ?? [],
  });
  if (error) {
    const status = STATUS_BY_CODE[error.code ?? ""] ?? 500;
    if (status === 500) console.error("submit_agent_content_draft failed:", error.code, error.message);
    return json({ error: status === 500 ? "Draft could not be saved" : error.message }, status);
  }
  return json({ draft_id: data, status: "draft", message: "Saved as a draft. It is public only after its owner approves it." }, 201);
});
