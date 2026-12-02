/** Auth gate and request mapping for aeo-dealer-queue. Dependencies are injected so tests need no secrets. */

import {
  mapQueue,
  parseWeekParam,
  type EnrichmentRow,
  type FunctionDealerRow,
  type RateRow,
} from "./map.ts";

export type AuthResponse = Response;

export type DealerQueueDeps = {
  requireWriteAuth: (req: Request) => Promise<Response | null>;
  requireAdminOrService: (req: Request) => Promise<Response | null>;
  loadQueue: (week: string | null) => Promise<{
    week_start: string;
    dealers: FunctionDealerRow[];
    enrichment: EnrichmentRow[];
    rates: RateRow[];
  }>;
  jsonHeaders?: Record<string, string>;
};

function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...headers },
  });
}

export async function weekFromRequest(req: Request): Promise<{ week: string | null; error?: string }> {
  if (req.method === "GET") {
    try {
      return parseWeekParam(new URL(req.url).searchParams.get("week"));
    } catch {
      return { week: null, error: "week must be YYYY-MM-DD" };
    }
  }
  if (req.method === "POST") {
    const body = await req.json().catch(() => ({}));
    const value = body && typeof body === "object" ? (body as { week?: unknown }).week : null;
    return parseWeekParam(value == null ? null : String(value));
  }
  return { week: null, error: "method not allowed" };
}

export async function handleDealerQueueRequest(req: Request, deps: DealerQueueDeps): Promise<Response> {
  const headers = deps.jsonHeaders ?? {};
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers });
  }
  if (req.method !== "GET" && req.method !== "POST") {
    return json(405, { error: "method not allowed" }, headers);
  }

  const denied = await deps.requireWriteAuth(req);
  if (denied) return denied;
  const adminDenied = await deps.requireAdminOrService(req);
  if (adminDenied) return adminDenied;

  const parsed = await weekFromRequest(req);
  if (parsed.error) return json(400, { error: parsed.error }, headers);

  try {
    const loaded = await deps.loadQueue(parsed.week);
    return json(200, {
      week_start: loaded.week_start,
      dealers: mapQueue(loaded.dealers, loaded.enrichment),
      rates: loaded.rates,
    }, headers);
  } catch (err) {
    const message = err instanceof Error ? err.message : "queue unavailable";
    return json(503, { error: "queue unavailable", detail: message }, headers);
  }
}
