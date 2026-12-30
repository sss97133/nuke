/**
 * device-notices: sends the notices that wait in device_notices to the phones that asked for them, through Apple's push service.
 *
 * Callers: the database, as soon as a notice is queued, and job device-notices every five minutes (service key). Nobody else.
 * POST {}               sends what is due.
 * POST {"check": true}  and, if nothing was, asks Apple about a token no phone has: that shows whether the road and the key work.
 * The answer is counts and Apple's words, never a token or a text. Without a key it sends nothing, claims nothing and says so, with 200.
 *
 * OUTBOUND_MODE (_shared/outbound.ts) holds messages to a person's address, and its allowlist is a list of addresses. A notice has none:
 * it goes only to a phone whose owner said yes on that phone, and carries a fixed line and a subject. So `off` stops it here too, and
 * `internal_only`, which would hold it for want of an address, does not.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { outboundMode } from "../_shared/outbound.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { isServiceCaller, requireWriteAuth, writeAuthResponse } from "../_shared/writeGuard.ts";
import type { Notice } from "./apns.ts";
import { type Queue, run } from "./run.ts";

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
  const db = createClient(url, key, { auth: { persistSession: false } });
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await db.rpc(name, args);
    if (error) throw new Error(`${name}: ${error.message}`);
    return data;
  };
  const queue: Queue = {
    claim: async (limit) => (await call("device_notice_claim", { p_limit: limit }) ?? []) as Notice[],
    answer: async (id, said) => String(await call("device_notice_answer", { p_id: id, p_status: said.status, p_reason: said.reason })),
    ran: async (state, appleAnswered, said) => {
      await call("device_notice_ran", { p_key: state, p_apple_answered: appleAnswered, p_said: said });
    },
  };
  const body = await req.json().catch(() => null);
  try {
    return json(await run(queue, {
      env: (name) => Deno.env.get(name),
      mode: outboundMode(),
      send: (to, init) => fetch(to, init), // guardrail-allow: raw-fetch (Apple's push service, a JSON API)
      now: () => Date.now(),
      sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
    }, body?.check === true));
  } catch (e) {
    console.error("device-notices", e instanceof Error ? e.message : String(e));
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
