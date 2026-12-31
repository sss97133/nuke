/**
 * Firecrawl v1 client wrapper for Supabase Edge Functions.
 *
 * Goals:
 * - Stop hard failures from deprecated v0 endpoints
 * - Normalize response shapes (success=false but HTML exists, etc.)
 * - Add small, bounded retry/backoff for 429/5xx/timeouts
 * - Provide helpers for /scrape and /map (URL discovery)
 */
 
import { meterAllowance, meterRecord, type MeterClient } from './firecrawlMeter.ts';

// Firecrawl retired /v1/scrape (HTTP 410 "deprecated, use /v2/scrape", seen on KSL feeds 2026-12-18).
// Every scrape goes to v2; v1-shaped requests are translated by toV2Body.
export const FIRECRAWL_SCRAPE_URL = 'https://api.firecrawl.dev/v2/scrape';
const FIRECRAWL_V2_URL = FIRECRAWL_SCRAPE_URL;
export const FIRECRAWL_MAP_URL = 'https://api.firecrawl.dev/v2/map';

/**
 * A v1-shaped scrape request in v2 form. v2 takes an LLM extraction as a
 * {type: "json"} format instead of the "extract" format and option, and serves
 * cached pages unless maxAge is set; maxAge 0 keeps v1's fresh-fetch behaviour.
 */
export function toV2Body(request: FirecrawlScrapeRequest): Record<string, unknown> {
  const { extract, formats, ...rest } = request;
  const out: unknown[] = (formats ?? []).filter((f) => f !== 'extract' && f !== 'json');
  if (extract?.schema || extract?.prompt || (formats ?? []).some((f) => f === 'extract' || f === 'json')) {
    out.push({ type: 'json', ...(extract?.schema ? { schema: extract.schema } : {}), ...(extract?.prompt ? { prompt: extract.prompt } : {}) });
  }
  return { maxAge: 0, ...rest, formats: out };
}
 
// The v1 endpoint intermittently returned 410. Fail closed on any invalid
// response, including a null balance (Number(null) would read it as zero).
export async function firecrawlRemainingCredits(key: string): Promise<number> {
  try {
    const response = await fetch("https://api.firecrawl.dev/v2/team/credit-usage", {
      headers: { Authorization: `Bearer ${key}` }, signal: AbortSignal.timeout(15_000), redirect: "error",
    });
    if (!response.ok) return NaN;
    const body = await response.json();
    const remaining = body?.data?.remainingCredits;
    return body?.success === true && typeof remaining === "number" && remaining >= 0 ? remaining : NaN;
  } catch { return NaN; }
}

export type FirecrawlProxyMode = 'stealth' | 'auto' | 'basic' | string;
 
export interface FirecrawlScrapeRequest {
  url: string;
  formats: string[];
  onlyMainContent?: boolean;
  waitFor?: number;
  timeout?: number;
  headers?: Record<string, string>;
  includeTags?: string[];
  excludeTags?: string[];
  removeBase64Images?: boolean;
  actions?: any[];
  mobile?: boolean;
  proxy?: FirecrawlProxyMode;
  extract?: {
    schema: any;
    prompt?: string;
    systemPrompt?: string;
  };
  // Allow forward-compatible Firecrawl options
  [key: string]: any;
}
 
export interface FirecrawlScrapeResult {
  httpStatus: number;
  ok: boolean;
  success: boolean;
  data: {
    html: string | null;
    markdown: string | null;
    extract: any | null;
    metadata: any | null;
  };
  blocked: boolean;
  blockedSignals: string[];
  error: string | null;
  raw: any | null;
  attempts: number;
}
 
export interface FirecrawlMapResult {
  httpStatus: number;
  ok: boolean;
  success: boolean;
  links: string[];
  error: string | null;
  raw: any | null;
  attempts: number;
}
 
export interface FirecrawlClientOptions {
  /** The calling function, written to firecrawl_spend_log as the lane of the scrape. */
  caller?: string;
  /** Test seam: an rpc client for the allowance and spend functions (default: the project's service client). */
  meterClient?: MeterClient;
  /** Retained for callers; every scrape is now a fresh (maxAge 0) v2 scrape. */
  freshV2?: boolean;
  apiKey?: string;
  timeoutMs?: number;
  maxAttempts?: number;
  backoffBaseMs?: number;
  backoffMaxMs?: number;
}
 
function sleep(ms: number) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
 
function getFirecrawlApiKey(explicit?: string): string {
  const key = (explicit ?? Deno.env.get('FIRECRAWL_API_KEY') ?? '').trim();
  if (!key) throw new Error('FIRECRAWL_API_KEY not configured');
  return key;
}
 
function safeJsonParse(text: string): any | null {
  const trimmed = (text || '').trim();
  if (!trimmed) return null;
  if (!(trimmed.startsWith('{') || trimmed.startsWith('['))) return null;
  try {
    return JSON.parse(trimmed);
  } catch {
    return null;
  }
}

// A 15MB source image encodes to 20MB. Bound the v2 JSON envelope before parsing,
// including chunked replies without Content-Length; ordinary HTML callers are unchanged.
async function boundedOriginalResponse(response: Response): Promise<string> {
  const limit = 21_000_000;
  if (Number(response.headers.get('content-length')) > limit) {
    await response.body?.cancel(); throw new Error('Firecrawl original-byte response too large');
  }
  const reader = response.body?.getReader(); if (!reader) return '';
  const chunks: Uint8Array[] = []; let size = 0;
  try {
    for (;;) {
      const { value, done } = await reader.read(); if (done) break;
      size += value.length;
      if (size > limit) { await reader.cancel(); throw new Error('Firecrawl original-byte response too large'); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  return new TextDecoder().decode(bytes);
}
 
function asString(val: any): string {
  if (val == null) return '';
  if (typeof val === 'string') return val;
  try {
    return JSON.stringify(val);
  } catch {
    return String(val);
  }
}
 
function isRetryableHttpStatus(status: number): boolean {
  return status === 408 || status === 429 || (status >= 500 && status <= 599);
}
 
function detectBlockSignals(html: string | null, markdown: string | null): string[] {
  const haystack = `${html || ''}\n${markdown || ''}`.toLowerCase();
  const signals: string[] = [];
 
  // KSL / PerimeterX
  if (haystack.includes('perimeterx')) signals.push('PerimeterX');
  if (haystack.includes('_pxcustomlogo')) signals.push('_pxCustomLogo');
  if (haystack.includes('blocked request notification')) signals.push('Blocked Request Notification');
  if (haystack.includes('forbiddenconnection@deseretdigital.com')) signals.push('KSL forbiddenconnection@deseretdigital.com');
  if (haystack.includes('access to this page has been denied')) signals.push('Access denied');
 
  // Common bot walls
  if (haystack.includes('attention required') && haystack.includes('cloudflare')) signals.push('Cloudflare');
  if (haystack.includes('captcha')) signals.push('CAPTCHA');
 
  return signals;
}
 
function normalizeScrapePayload(parsed: any): {
  success: boolean;
  html: string | null;
  markdown: string | null;
  extract: any | null;
  metadata: any | null;
  error: any | null;
} {
  const success = Boolean(parsed?.success);
 
  // v1 shape
  // rawHtml keeps the page's <script> blocks (__NEXT_DATA__, flight payloads, JSON-LD); html strips them. Used when a caller asks for it.
  const html = typeof parsed?.data?.rawHtml === 'string' ? parsed.data.rawHtml
    : typeof parsed?.data?.html === 'string' ? parsed.data.html : null;
  const markdown = typeof parsed?.data?.markdown === 'string' ? parsed.data.markdown : null;
  const extract = parsed?.data?.extract ?? parsed?.data?.json ?? null;
  const metadata = parsed?.data?.metadata ?? null;
 
  // Some older callers assumed root-level fields; keep a small compatibility shim
  const compatHtml = html ?? (typeof parsed?.html === 'string' ? parsed.html : null);
  const compatMarkdown = markdown ?? (typeof parsed?.markdown === 'string' ? parsed.markdown : null);
  const compatExtract = extract ?? parsed?.extract ?? null;
 
  return {
    success,
    html: compatHtml,
    markdown: compatMarkdown,
    extract: compatExtract,
    metadata,
    error: parsed?.error ?? null,
  };
}
 
async function firecrawlScrapeRaw(
  request: FirecrawlScrapeRequest,
  options: FirecrawlClientOptions = {}
): Promise<FirecrawlScrapeResult> {
  const apiKey = getFirecrawlApiKey(options.apiKey);
  const timeoutMs = options.timeoutMs ?? 45000;
  const maxAttempts = Math.max(1, options.maxAttempts ?? 3);
  const backoffBaseMs = options.backoffBaseMs ?? 800;
  const backoffMaxMs = options.backoffMaxMs ?? 8000;
 
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
 
      const originalBytes = request.formats.length === 1 && request.formats[0] === 'rawBase64';
      const response = await fetch(FIRECRAWL_V2_URL, {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(originalBytes ? request : toV2Body(request)),
        signal: controller.signal,
      });
 
      if (!originalBytes) clearTimeout(timeoutId);
      let text: string;
      try { text = originalBytes ? await boundedOriginalResponse(response) : await response.text().catch(() => ''); }
      finally { clearTimeout(timeoutId); }
      const parsed = safeJsonParse(text);
      const normalized = parsed ? normalizeScrapePayload(parsed) : null;
      const html = normalized?.html ?? null;
      const markdown = normalized?.markdown ?? null;
      const extract = normalized?.extract ?? null;
      const metadata = normalized?.metadata ?? null;
      const blockedSignals = detectBlockSignals(html, markdown);
 
      const result: FirecrawlScrapeResult = {
        httpStatus: response.status,
        ok: response.ok,
        success: Boolean(response.ok && normalized?.success),
        data: { html, markdown, extract, metadata },
        blocked: blockedSignals.length > 0,
        blockedSignals,
        error: null,
        raw: parsed,
        attempts: attempt,
      };
 
      // Error text normalization (keep short)
      if (!response.ok) {
        const maybeError = normalized?.error ?? null;
        result.error = `Firecrawl HTTP ${response.status}${maybeError ? `: ${asString(maybeError).slice(0, 250)}` : text ? `: ${text.slice(0, 250)}` : ''}`;
      } else if (normalized && !normalized.success) {
        // success=false but HTTP 200
        result.error = `Firecrawl success=false${normalized.error ? `: ${asString(normalized.error).slice(0, 250)}` : ''}`;
      } else if (!normalized) {
        result.error = 'Firecrawl returned non-JSON response';
      }
 
      // If Firecrawl returned useful payload (html/markdown/extract), return it even if success=false.
      if (result.data.html || result.data.markdown || result.data.extract) {
        return result;
      }
 
      // Retry on retryable HTTP statuses only (bounded)
      if (attempt < maxAttempts && isRetryableHttpStatus(response.status)) {
        const backoff = Math.min(backoffMaxMs, backoffBaseMs * Math.pow(2, attempt - 1));
        const jitter = Math.floor(Math.random() * 250);
        await sleep(backoff + jitter);
        continue;
      }
 
      return result;
    } catch (err: any) {
      const isAbort = err?.name === 'AbortError';
      const result: FirecrawlScrapeResult = {
        httpStatus: 0,
        ok: false,
        success: false,
        data: { html: null, markdown: null, extract: null, metadata: null },
        blocked: false,
        blockedSignals: [],
        error: isAbort ? 'Firecrawl request timeout' : (err?.message || String(err)),
        raw: null,
        attempts: attempt,
      };
 
      if (attempt < maxAttempts) {
        const backoff = Math.min(backoffMaxMs, backoffBaseMs * Math.pow(2, attempt - 1));
        const jitter = Math.floor(Math.random() * 250);
        await sleep(backoff + jitter);
        continue;
      }
 
      return result;
    }
  }
 
  // Should be unreachable
  return {
    httpStatus: 0,
    ok: false,
    success: false,
    data: { html: null, markdown: null, extract: null, metadata: null },
    blocked: false,
    blockedSignals: [],
    error: 'Unknown Firecrawl error',
    raw: null,
    attempts: maxAttempts,
  };
}
 
/**
 * The one door every paid Firecrawl scrape goes through (owner-lead rule, 2026-10-15): ask first, record after, and no allowance
 * means no fetch. The allowance is firecrawl_allowance_for_url(url): the allocation of the source the URL's host belongs to (a host
 * no source row names has none). An unreadable allowance is a no. Every scrape that reaches Firecrawl is written to
 * firecrawl_spend_log, failures included, under the URL's source with the caller as its lane. A caller's own check (the
 * firecrawlAllowed hook of archiveFetch) may narrow this, never widen it.
 */
export function scrapeCredits(request: FirecrawlScrapeRequest): number {
  return request.extract || request.formats.some((f) => f === 'extract' || f === 'json') ? 5 : 1;
}

export async function firecrawlScrape(
  request: FirecrawlScrapeRequest,
  options: FirecrawlClientOptions = {}
): Promise<FirecrawlScrapeResult> {
  const gate = await meterAllowance(request.url, options.meterClient);
  if (!gate.allowed) {
    return {
      httpStatus: 0,
      ok: false,
      success: false,
      data: { html: null, markdown: null, extract: null, metadata: null },
      blocked: false,
      blockedSignals: [],
      error: 'firecrawl_allowance_exhausted',
      raw: null,
      attempts: 0,
    };
  }
  let result: FirecrawlScrapeResult | null = null;
  try {
    result = await firecrawlScrapeRaw(request, options);
    return result;
  } finally {
    // Success or failure, a scrape that was sent costs its credits: 1, or 5 with an LLM extract (extract or json format).
    await meterRecord(
      request.url,
      scrapeCredits(request),
      options.caller ?? 'firecrawlScrape',
      result ? `http=${result.httpStatus};attempts=${result.attempts};${result.success ? 'ok' : (result.error ?? 'failed').slice(0, 80)}` : 'threw',
      options.meterClient,
    );
  }
}

type FirecrawlMapOptions = FirecrawlClientOptions & {
    limit?: number;
    search?: string;
    ignoreSitemap?: boolean;
    sitemapOnly?: boolean;
    includeSubdomains?: boolean;
    timeout?: number;
    location?: any;
  };

async function firecrawlMapRaw(
  url: string,
  options: FirecrawlClientOptions & {
    limit?: number;
    search?: string;
    ignoreSitemap?: boolean;
    sitemapOnly?: boolean;
    includeSubdomains?: boolean;
    timeout?: number;
    location?: any;
  } = {}
): Promise<FirecrawlMapResult> {
  const apiKey = getFirecrawlApiKey(options.apiKey);
  const timeoutMs = options.timeoutMs ?? 45000;
  const maxAttempts = Math.max(1, options.maxAttempts ?? 3);
  const backoffBaseMs = options.backoffBaseMs ?? 800;
  const backoffMaxMs = options.backoffMaxMs ?? 8000;
 
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
 
      const response = await fetch(FIRECRAWL_MAP_URL, {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          url,
          limit: options.limit,
          search: options.search,
          sitemap: options.sitemapOnly ? 'only' : options.ignoreSitemap ? 'skip' : undefined,
          includeSubdomains: options.includeSubdomains,
          timeout: options.timeout,
          location: options.location,
        }),
        signal: controller.signal,
      });
 
      clearTimeout(timeoutId);
 
      const text = await response.text().catch(() => '');
      const parsed = safeJsonParse(text);
      // v2 lists links as {url, title, description}; v1 listed strings.
      const links = Array.isArray(parsed?.links)
        ? parsed.links.map((l: any) => typeof l === 'string' ? l : l?.url).filter((l: any) => typeof l === 'string') : [];
 
      const result: FirecrawlMapResult = {
        httpStatus: response.status,
        ok: response.ok,
        success: Boolean(response.ok && parsed?.success),
        links,
        error: null,
        raw: parsed,
        attempts: attempt,
      };
 
      if (!response.ok) {
        result.error = `Firecrawl map HTTP ${response.status}${text ? `: ${text.slice(0, 250)}` : ''}`;
      } else if (!parsed?.success) {
        result.error = `Firecrawl map success=false${parsed?.error ? `: ${asString(parsed.error).slice(0, 250)}` : ''}`;
      }
 
      // Return even if success=false; caller can decide.
      if (result.links.length > 0 || !isRetryableHttpStatus(response.status) || attempt === maxAttempts) {
        return result;
      }
 
      const backoff = Math.min(backoffMaxMs, backoffBaseMs * Math.pow(2, attempt - 1));
      const jitter = Math.floor(Math.random() * 250);
      await sleep(backoff + jitter);
    } catch (err: any) {
      const isAbort = err?.name === 'AbortError';
      const result: FirecrawlMapResult = {
        httpStatus: 0,
        ok: false,
        success: false,
        links: [],
        error: isAbort ? 'Firecrawl map timeout' : (err?.message || String(err)),
        raw: null,
        attempts: attempt,
      };
 
      if (attempt < maxAttempts) {
        const backoff = Math.min(backoffMaxMs, backoffBaseMs * Math.pow(2, attempt - 1));
        const jitter = Math.floor(Math.random() * 250);
        await sleep(backoff + jitter);
        continue;
      }
 
      return result;
    }
  }
 
  return {
    httpStatus: 0,
    ok: false,
    success: false,
    links: [],
    error: 'Unknown Firecrawl map error',
    raw: null,
    attempts: Math.max(1, options.maxAttempts ?? 3),
  };
}

/**
 * The /map endpoint costs credits too, so it goes through the same door as firecrawlScrape: ask the allowance of the URL's source
 * first (none, an unmapped host or an unreadable allowance means no call: error firecrawl_allowance_exhausted), record one credit
 * after every call that was sent.
 */
export async function firecrawlMap(url: string, options: FirecrawlMapOptions = {}): Promise<FirecrawlMapResult> {
  const gate = await meterAllowance(url, options.meterClient);
  if (!gate.allowed) {
    return { httpStatus: 0, ok: false, success: false, links: [], error: 'firecrawl_allowance_exhausted', raw: null, attempts: 0 };
  }
  let result: FirecrawlMapResult | null = null;
  try {
    result = await firecrawlMapRaw(url, options);
    return result;
  } finally {
    await meterRecord(url, 1, options.caller ?? 'firecrawlMap',
      result ? `map;http=${result.httpStatus};attempts=${result.attempts};${result.success ? 'ok' : (result.error ?? 'failed').slice(0, 80)}` : 'map;threw',
      options.meterClient);
  }
}
