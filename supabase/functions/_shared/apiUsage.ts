/**
 * One usage row per call made with a key, for the api-v1 functions and the connector.
 *
 * check_api_key_rate_limit opens the api_usage_logs row when it lets a key in, and answers with the row's id. This file
 * keeps that id beside the request and reports how the call ended once the response is ready (finish_api_usage):
 *
 *   Deno.serve(reportUsage(async (req) => {
 *     const auth = await authenticateRequest(req, supabase, { endpoint: "vision" });
 *     if (auth.error) return json(...);                             // a refusal is reported too, as failed
 *     noteUsage(req, { unit: "photo", units: 20, unitsDone: 18 });  // what the HTTP status does not say
 *     return json(...);
 *   }));
 *
 * A signed-in person's own request opens no row. logApiUsage writes it once the work is done, as it always has.
 *
 * Sign-in is wrapped here and not changed in apiKeyAuth.ts because writeGuard.ts imports that file: a change there
 * redeploys 210 of the 248 functions (scripts/ci/functions-to-deploy.mjs, 2026-12-15), a change here only these.
 */

import { authenticateRequest as checkCaller, type AuthOptions, type AuthResult, logApiUsage as insertUsage } from "./apiKeyAuth.ts";
import { checkRateLimit, getClientIp } from "./rateLimit.ts";

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void } | undefined;

/** What a function knows about its call that the HTTP status does not say. Anything left out keeps what the row has. */
export interface UsageNote {
  /** Default: done when the response is below 400, failed otherwise. */
  outcome?: "done" | "failed" | "plan_limit";
  /** What the call did, when the function's name does not say it ("create", "forecast"). */
  action?: string;
  /** The record it filed or returned. */
  resourceId?: string;
  /** What was asked for and how much of it came back. Default: one call. */
  unit?: "photo" | "call";
  units?: number;
  unitsDone?: number;
  /** The model that did the work. */
  model?: string;
}

export interface ApiCaller extends AuthResult {
  /** assistant_platforms.key of the agent this key belongs to. Unset for a signed-in person and for the service key. */
  agent?: string;
  /** api_keys.id of the key that made the call (check_api_key_rate_limit answers it). Unset without a key. */
  keyId?: string;
  /** True when the caller sent no credential and an endpoint that reads public data let it in (`anonymous` option). */
  anonymous?: boolean;
}

/**
 * Limits for a caller who sends no credential, on an endpoint that serves public data only. Three counters, all in
 * rate_limits through rate_limit_increment: this endpoint per IP per minute, every anonymous endpoint per IP per hour,
 * and this endpoint for all anonymous callers together per minute (one IP header can be forged; the shared ceiling
 * bounds the database either way). A counter that cannot be read refuses the call: anonymous reads fail closed.
 */
export interface AnonymousLimits {
  perIpPerMinute: number;
  perIpPerHour: number;
  allPerMinute: number;
}

export interface ApiAuthOptions extends AuthOptions {
  /** Let a caller with no credential in, under these limits. Omit it and such a caller gets 401, as before. */
  anonymous?: AnonymousLimits;
}

/** A bearer that only names the project (the publishable key, or a legacy anon JWT), which proves no identity. */
function isProjectKeyOnly(token: string): boolean {
  if (token.startsWith("sb_publishable_")) return true;
  const parts = token.split(".");
  if (parts.length !== 3) return false;
  try {
    const payload = JSON.parse(atob(parts[1].replace(/-/g, "+").replace(/_/g, "/")));
    return payload?.role === "anon";
  } catch {
    return false;
  }
}

/** Did the request carry a credential? A wrong, expired or revoked one still counts: it is answered 401, not let in. */
export function sentCredential(req: Request): boolean {
  if (req.headers.get("X-API-Key")) return true;
  const authz = req.headers.get("Authorization");
  if (!authz) return false;
  const token = authz.replace(/^Bearer\s+/i, "").trim();
  return token.length > 0 && !isProjectKeyOnly(token);
}

// deno-lint-ignore no-explicit-any
async function admitAnonymous(req: Request, supabase: any, endpoint: string, limits: AnonymousLimits): Promise<ApiCaller> {
  const ip = getClientIp(req);
  const [minute, hour, all] = await Promise.all([
    checkRateLimit(supabase, ip, { namespace: `api-v1-${endpoint}-anon`, windowSeconds: 60, maxRequests: limits.perIpPerMinute }),
    checkRateLimit(supabase, ip, { namespace: "api-v1-anon-hour", windowSeconds: 3600, maxRequests: limits.perIpPerHour }),
    checkRateLimit(supabase, "all", { namespace: `api-v1-${endpoint}-anon-all`, windowSeconds: 60, maxRequests: limits.allPerMinute }),
  ]);
  // checkRateLimit answers count 0 only when it could not count (it fails open); a counted call is at least 1.
  if (minute.count === 0 || hour.count === 0 || all.count === 0) {
    return { userId: null, error: "Rate limiter unavailable; retry shortly or use an API key", status: 503, headers: { "Retry-After": "30" } };
  }
  const refused = [minute, hour, all].find((r) => !r.allowed);
  if (refused) {
    const shared = refused === all;
    return {
      userId: null,
      status: 429,
      error: shared
        ? "Too many anonymous requests to this endpoint right now. Retry shortly, or use a free API key."
        : `Anonymous rate limit reached. Retry after ${refused.retryAfter ?? 60} seconds, or use a free API key.`,
      headers: { "Retry-After": String(refused.retryAfter ?? 60) },
    };
  }
  return {
    userId: null,
    anonymous: true,
    headers: {
      "X-RateLimit-Limit": String(limits.perIpPerMinute),
      "X-RateLimit-Remaining": String(minute.remaining),
      "X-RateLimit-Reset": String(minute.resetAt),
    },
  };
}

// deno-lint-ignore no-explicit-any
type Client = any;

const openCalls = new WeakMap<Request, { supabase: Client; usageId: string; note: UsageNote }>();

/** Keep the row the limiter opened for this request. `answer` is what check_api_key_rate_limit returned. */
export function openUsage(req: Request, supabase: Client, answer: unknown): void {
  const usageId = (answer as { usage_id?: unknown } | null)?.usage_id;
  if (typeof usageId === "string") openCalls.set(req, { supabase, usageId, note: {} });
}

/** Add to what will be reported about this request. Does nothing when the request opened no row. */
export function noteUsage(req: Request, note: UsageNote): void {
  const call = openCalls.get(req);
  if (call) Object.assign(call.note, note);
}

/** Serve a request, then report how it ended. A call is answered whether or not its report could be written. */
export function reportUsage(serve: (req: Request) => Response | Promise<Response>): (req: Request) => Promise<Response> {
  return async (req) => {
    const startedAt = Date.now();
    let status = 500; // what the caller gets when the handler throws
    try {
      const res = await serve(req);
      status = res.status;
      return res;
    } finally {
      const report = finishUsage(req, status, Date.now() - startedAt);
      // The answer does not wait for the row. Without the edge runtime (a test) there is nothing to hand it to.
      if (typeof EdgeRuntime !== "undefined" && EdgeRuntime?.waitUntil) EdgeRuntime.waitUntil(report);
      else await report;
    }
  };
}

async function finishUsage(req: Request, status: number, ms: number): Promise<void> {
  const call = openCalls.get(req);
  if (!call) return;
  const { outcome, action, resourceId, unit, units, unitsDone, model } = call.note;
  try {
    const { error } = await call.supabase.rpc("finish_api_usage", {
      p_usage_id: call.usageId,
      p_outcome: outcome ?? (status < 400 ? "done" : "failed"),
      p_action: action ?? null,
      p_resource_id: resourceId ?? null,
      p_unit: unit ?? null,
      p_units: units ?? null,
      p_units_done: unitsDone ?? null,
      p_model: model ?? null,
      p_ms: ms,
    });
    if (error) console.warn(`[apiUsage] row ${call.usageId} not finished: ${error.message}`);
  } catch (e) {
    console.warn(`[apiUsage] row ${call.usageId} not finished: ${e instanceof Error ? e.message : e}`);
  }
}

/** apiKeyAuth.authenticateRequest, with the row the limiter opened kept for this request and the agent named. */
export async function authenticateRequest(req: Request, supabase: Client, options: ApiAuthOptions): Promise<ApiCaller> {
  if (options.anonymous && !sentCredential(req)) return admitAnonymous(req, supabase, options.endpoint, options.anonymous);
  let agent: string | undefined;
  let keyId: string | undefined;
  const auth = await checkCaller(req, {
    auth: supabase.auth,
    rpc: async (fn: string, args: Record<string, unknown>) => {
      const answer = await supabase.rpc(fn, args);
      if (fn === "check_api_key_rate_limit" && answer.data?.allowed) {
        openUsage(req, supabase, answer.data);
        if (typeof answer.data.agent === "string") agent = answer.data.agent;
        if (typeof answer.data.key_id === "string") keyId = answer.data.key_id;
      }
      return answer;
    },
  }, options);
  return { ...auth, ...(agent ? { agent } : {}), ...(keyId ? { keyId } : {}) };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** What this call did: named on its row when a key opened one, written as a row for a signed-in person. */
export async function logApiUsage(req: Request, supabase: Client, userId: string, resource: string, action: string, resourceId?: string): Promise<void> {
  if (openCalls.has(req)) noteUsage(req, { action, resourceId });
  else if (UUID.test(userId)) await insertUsage(supabase, userId, resource, action, resourceId);
}
