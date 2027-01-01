/**
 * Vercel Edge Middleware
 *
 * Runs on every matched request BEFORE static file serving.
 *
 * /vehicle/:id        — dynamic vehicle data injection for AI readability,
 *                        OG tags, JSON-LD, and Accept: application/json support
 * /api/v1/vehicle/:id — public vehicle JSON. 404 means the read worked and found no public vehicle; 503 with Retry-After
 *                        means the data store could not be read (never a 404, so an outage cannot pass for a missing record).
 * /, /market, /journal, /llms.txt — readable text for crawlers and AI readers (the app is drawn by JavaScript, so
 *                        without this they see a title and nothing else). Numbers come from market_sources_read()
 *                        through the anon key, each with its own date; if the read fails the page says so and shows no number.
 * /login, /work, /work/setup — static text (noindex) so the sign-in path paints before the app's ~300 KB of code.
 * /jobs, /jobs/:id, /providers/:handle, /org/:id, /sitemap-work.xml — titles, descriptions, OG tags and readable text
 *                        for the open job, provider and organization pages, and their sitemap, from anon readers only
 *                        (src/lib/discoveryFace.ts). No customer identity, payments, contact fields or private names.
 * /cohort/:make/:model/:year — title, canonical (this page, not the homepage) and a readable median when the
 *                        terminal has one, from get_make_model_terminal (anon, read-only).
 */
import {
  cohortFace, displayToken, injectPage, jobFace, jobsBoardFace, organizationFace, parseCohortPath,
  providerFace, sitemapXml, staticFace, workSitemapUrls,
} from './src/lib/discoveryFace';
import MCP_SERVER_CARD from './public/.well-known/mcp.json';
import {
  buildCohortHubFace, parseCohortHubPath, parseYearProfile, yearProfilesQuery,
} from './src/lib/cohortHubs';
import { productFace } from './src/lib/productFaces';
import { buildUseCaseFace } from './src/lib/useCases';
import { trustFace } from './src/lib/trustFaces';
import { isPublicMarketSource } from './src/lib/publicMarketSources';
import { LEGAL_DOCS, legalFace } from './src/lib/legalFaces';
import { parseEvidence } from './src/pages/aboutEvidence';
import { buildCompareFace } from './src/lib/compareFaces';
import { buildVehicleReport, qualifyVehicleReportRow } from './src/lib/vehicleReport';
import { SOLD_CONTEXT, soldAnswer, withSoldAnswer, type SoldAnswer } from './src/lib/vehicleSoldPrice';

export const config = {
  matcher: ['/', '/market', '/journal', '/llms.txt', '/vehicle/:path*', '/api/v1/vehicle/:path*',
    '/jobs', '/jobs/:path*', '/providers/:path*', '/org/:path*', '/sitemap-work.xml', '/login', '/work', '/work/setup',
    '/docs', '/docs/:path*', '/api', '/.well-known/mcp.json', '/cohort', '/cohort/:path*', '/valuation', '/developers', '/mcp-advisor', '/support', '/privacy', '/terms', '/eula', '/data-deletion', '/use', '/use/:path*', '/about', '/methodology', '/grades', '/sources', '/compare', '/compare/:path*', '/alternatives'],
};

// ── Vehicle data config ──────────────────────────────────────────────────────

const SUPABASE_URL = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL || '';
const SUPABASE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || '';

const VEHICLE_SELECT = [
  'id', 'vin', 'year', 'make', 'model', 'trim', 'series', 'body_style',
  'engine_type', 'transmission', 'drivetrain', 'color', 'interior_color',
  'mileage', 'sale_price', 'primary_image_url', 'image_count',
  'city', 'state', 'listing_location', 'status', 'data_quality_score', 'listing_url',
  'nuke_estimate', 'created_at', 'updated_at',
].join(',');

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// ── Helpers ──────────────────────────────────────────────────────────────────

function escapeHtml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/"/g, '&quot;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

// ── Fetch vehicle from PostgREST ─────────────────────────────────────────────

/**
 * What an upstream (PostgREST) read came back with. An empty result is still `ok`: the read worked and found nothing.
 * A failure carries the HTTP status that refused it, or null when no usable answer arrived (network error, timeout, a
 * body PostgREST would not send). A failure must never be reported as "not found".
 */
type Read<T> = { ok: true; value: T } | { ok: false; status: number | null };

/** The answer for a failed upstream read: 503 and never cached, so an outage cannot pass for a missing record. */
function upstreamUnavailable(status: number | null): Response {
  return new Response(JSON.stringify({ error: 'upstream unavailable', upstream_status: status }), {
    status: 503,
    headers: {
      'Content-Type': 'application/json',
      'Retry-After': '30',
      'Cache-Control': 'no-store',
      'Access-Control-Allow-Origin': '*',
    },
  });
}

/** The public vehicle row (value null when no public vehicle has that id), or why the read failed. */
async function fetchVehicle(vehicleId: string, beside = { select: '', filter: '' }): Promise<Read<Record<string, unknown> | null>> {
  const apiUrl = `${SUPABASE_URL}/rest/v1/vehicles?id=eq.${vehicleId}&is_public=eq.true&select=${VEHICLE_SELECT}`
    + (beside.select && `,${beside.select}&${beside.filter}`);
  try {
    const resp = await fetch(apiUrl, { headers: {
      apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, Accept: 'application/json',
    } });
    if (!resp.ok) return { ok: false, status: resp.status };
    const rows = await resp.json();
    if (!Array.isArray(rows)) return { ok: false, status: null };
    const row = rows[0];
    if (!row) return { ok: true, value: null };
    // Only the public typed custody reader supplies qualifiers. Do not query
    // private observations using the service key, or ask for specs on a missing car.
    if (typeof row.listing_url === 'string' && row.listing_url) {
      const specs = await anonRead('rpc/get_vehicle_specs', { method: 'POST', body: JSON.stringify({
        p_vehicle_ids: [vehicleId], p_include_typed_claims: true,
      }) }, 1800);
      return { ok: true, value: qualifyVehicleReportRow(row, specs.ok ? specs.value : null) };
    }
    return { ok: true, value: row.mileage != null || row.engine_type != null ? qualifyVehicleReportRow(row, null) : row };
  } catch {
    return { ok: false, status: null };
  }
}

/**
 * The same row for a JSON client, with the car's description as the database hands it to a signed-out visitor, and beside it
 * what soldAnswer needs; withSoldAnswer takes that off again.
 */
async function fetchVehicleJson(vehicleId: string): Promise<Read<Record<string, unknown> | null>> {
  const [vehicle, words] = await Promise.all([
    fetchVehicle(vehicleId, SOLD_CONTEXT),
    anonRowsRead(`rpc/vehicle_descriptions_read?p_vehicle_ids={${vehicleId}}`),
  ]);
  if (!vehicle.ok || !vehicle.value) return vehicle;
  if (!words.ok) return words;
  return { ok: true, value: { ...vehicle.value, description: words.value[0]?.description ?? null } };
}



/** What vehicle_price_facts, the page header's reader, answers for a vehicle; null when it did not answer in time. */
async function fetchPriceFacts(vehicleId: string): Promise<unknown> {
  const r = await anonRead('rpc/vehicle_price_facts', { method: 'POST', body: JSON.stringify({ p_vehicle_ids: [vehicleId] }) }, 2500);
  return r.ok ? r.value : null;
}

/** An answer without a price because the reader was silent is kept for half a minute, not five. */
const vehicleCache = (answer: SoldAnswer | null) =>
  answer ? 'public, s-maxage=300, stale-while-revalidate=600' : 'public, s-maxage=30';

type EventRows = Record<string, unknown>[];
type VehicleEventRows = { sold: EventRows; listing: EventRows; trust: unknown };

const SOLD_SELECT = 'id,source_platform,source_url,event_status,ended_at,final_price,currency_code,fx_to_usd,sold_at,price_verification,sale_truth_role';
const LISTING_SELECT = 'id,source_platform,source_url,event_status,buy_now_price,currency_code,started_at,created_at,metadata';
// Named because a second path between the two tables would make an unnamed embed ambiguous, which PostgREST refuses.
const EVENTS_OF_VEHICLE = 'vehicle_events!vehicle_events_vehicle_id_fkey';

/**
 * A public vehicle's event rows in one request: its sold events, and its listing events (the rows the vehicle page
 * reads its current-listing facts from: asking price, platform, posted date). Each part keeps its own filter, order
 * and limit. The two arrive or fail together; on a failed read the page says so for sales and omits the listing.
 */
async function fetchVehicleEvents(vehicleId: string): Promise<Read<VehicleEventRows>> {
  const apiUrl = `${SUPABASE_URL}/rest/v1/vehicles?id=eq.${vehicleId}&is_public=eq.true`
    + `&select=sold:${EVENTS_OF_VEHICLE}(${SOLD_SELECT}),listing:${EVENTS_OF_VEHICLE}(${LISTING_SELECT}),trust:vehicle_sale_price_trust(sale_price,untrusted)`
    + '&sold.event_status=eq.sold&sold.final_price=gt.0&sold.order=sold_at.desc.nullslast&sold.limit=20'
    + '&listing.event_type=eq.listing&listing.order=created_at.desc&listing.limit=5';
  try {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 4000);
    const resp = await fetch(apiUrl, {
      headers: {
        apikey: SUPABASE_KEY,
        Authorization: `Bearer ${SUPABASE_KEY}`,
        Accept: 'application/json',
      },
      signal: ctl.signal,
    });
    clearTimeout(timer);
    if (!resp.ok) return { ok: false, status: resp.status };
    const rows = await resp.json();
    if (!Array.isArray(rows)) return { ok: false, status: null };
    if (rows.length === 0) return { ok: true, value: { sold: [], listing: [], trust: null } };
    const { sold, listing, trust } = (rows[0] ?? {}) as Partial<VehicleEventRows>;
    if (!Array.isArray(sold) || !Array.isArray(listing)) return { ok: false, status: null };
    return { ok: true, value: { sold, listing, trust } };
  } catch {
    return { ok: false, status: null };
  }
}

// ── Public face: readable text for crawlers and AI readers ──────────────────

const INTERNAL_HEADER = 'x-nuke-internal';
// Same order as src/lib/env.ts: the VITE_ value is the one the app itself uses.
const SUPABASE_ANON = (process.env.VITE_SUPABASE_ANON_KEY || process.env.SUPABASE_ANON_KEY || '').trim();
// Held-lot counts refresh daily at 10:27Z and the board snapshot at 10:47Z; a few hours of edge cache is enough.
const FACE_CACHE = 'public, s-maxage=10800, stale-while-revalidate=86400';

type SourceLine = {
  name: string; category: string | null; held: number | null; heldAt: string | null;
  population: number | null; method: string | null; confidence: number | null; populationAt: string | null;
};
type Board = { asOf: string; lines: SourceLine[] } | null;
// Keep diagnostics with the response. Another request in this instance
// may be reading the board for a different page with a longer deadline.
type BoardRead = { board: Board; status: string };

function numOrNull(x: unknown): number | null {
  const n = typeof x === 'number' ? x : typeof x === 'string' ? Number(x) : NaN;
  return Number.isFinite(n) ? n : null;
}
function strOrNull(x: unknown): string | null { return typeof x === 'string' && x ? x : null; }

/** The Sources board, decoded by column name (same contract as SourcesBoard.tsx). Null when the read fails. */
async function fetchBoard(timeout = 4000): Promise<BoardRead> {
  if (!SUPABASE_URL || !SUPABASE_ANON) return { board: null, status: !SUPABASE_URL ? 'no-url' : 'no-anon-key' };
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), timeout);
  try {
    const resp = await fetch(`${SUPABASE_URL}/rest/v1/rpc/market_sources_read`, {
      method: 'POST',
      // A publishable key (sb_publishable_...) is accepted in apikey only; a Bearer token must be a JWT.
      headers: {
        apikey: SUPABASE_ANON, 'Content-Type': 'application/json',
        ...(SUPABASE_ANON.startsWith('eyJ') ? { Authorization: `Bearer ${SUPABASE_ANON}` } : {}),
      },
      body: '{}',
      signal: ctl.signal,
    });
    if (!resp.ok) return { board: null, status: `http-${resp.status}` };
    const v = await resp.json() as { as_of?: unknown; columns?: unknown; rows?: unknown };
    if (typeof v.as_of !== 'string' || !Array.isArray(v.columns) || !Array.isArray(v.rows)) return { board: null, status: 'unexpected-shape' };
    const at = (c: string) => (v.columns as unknown[]).indexOf(c);
    const lines: SourceLine[] = [];
    for (const r of v.rows as unknown[][]) {
      if (!Array.isArray(r)) continue;
      const g = (c: string) => (at(c) >= 0 ? r[at(c)] : null);
      const name = strOrNull(g('name'));
      if (!name) continue;
      // The crawler/AI HTML face is always signed-out. Hide owner-private capture channels even if
      // the RPC still returns them (the reader filter is a separate, unapplied migration).
      if (!isPublicMarketSource({
        species: strOrNull(g('species')),
        category: strOrNull(g('category')),
        source: strOrNull(g('source')),
        name,
      })) continue;
      lines.push({
        name, category: strOrNull(g('category')), held: numOrNull(g('held_lots')), heldAt: strOrNull(g('held_at')),
        population: numOrNull(g('population')), method: strOrNull(g('population_method')),
        confidence: numOrNull(g('population_confidence')), populationAt: strOrNull(g('population_at')),
      });
    }
    lines.sort((a, b) => (b.held ?? 0) - (a.held ?? 0));
    return { board: { asOf: v.as_of, lines }, status: 'ok' };
  } catch {
    return { board: null, status: ctl.signal.aborted ? 'timeout' : 'fetch-error' };
  } finally {
    clearTimeout(timer);
  }
}

// Source coverage is supplementary to the homepage. Serve the HTML
// promptly even when the board is down. Reuse only the public, filtered
// result within a warm instance and leave its original read date intact.
type HomeBoard = { until: number; read: Promise<BoardRead>; settled: boolean };
let homeBoard: HomeBoard | undefined;
function readHomeBoard() {
  const now = Date.now();
  if (homeBoard && now < homeBoard.until) return homeBoard;
  const entry = { until: now + 15_000, read: fetchBoard(800), settled: false };
  homeBoard = entry;
  void entry.read.then(result => {
    entry.settled = true;
    if (result.board) entry.until = now + 300_000;
  });
  return entry;
}

/** A static text file of this deployment, or null. */
async function fetchText(url: string): Promise<string | null> {
  try {
    const resp = await fetch(url, { signal: AbortSignal.timeout(4000) });
    if (!resp.ok || (resp.headers.get('content-type') || '').includes('text/html')) return null;
    return await resp.text();
  } catch {
    return null;
  }
}

async function fetchEvidence(origin: string) {
  try {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 4000);
    const resp = await fetch(new URL('/evidence.md', origin).toString(), { signal: ctl.signal });
    clearTimeout(timer);
    if (!resp.ok) return null;
    return parseEvidence(await resp.text());
  } catch {
    return null;
  }
}

const day = (iso: string | null) => (iso ? iso.slice(0, 10) : 'unknown');
const fmt = (n: number | null) => (n == null ? 'unknown' : n.toLocaleString('en-US'));

/** One line per source: the lots held with the day counted, and the source's own total with method, confidence, day. */
function sourceSentence(l: SourceLine): string {
  const held = `${fmt(l.held)} lots held (counted ${day(l.heldAt)})`;
  const pop = l.population == null
    ? 'source total unknown'
    : `source total ${fmt(l.population)} (${l.method ?? 'method not recorded'}, confidence ${l.confidence ?? 'not recorded'}, ${day(l.populationAt)})`;
  return `${l.name}: ${held}; ${pop}.`;
}

const ABOUT = 'Nuke (nuke.ag) is a data machine: an append-only, bitemporal record of observations about physical assets, ' +
  'with provenance on every row and computed stacks over it. Vehicles are the first entity. Every bid, comment, photo, ' +
  'receipt or title transfer lands once in a log, is keyed to every entity it mentions, and is folded into state, ' +
  'baselines, residuals and predictions that are later graded against what happened.';

type FacePage = { path: string; title: string; heading: string; lead: string; withBoard: boolean };
const FACE: Record<string, FacePage> = {
  '/': {
    path: '/', title: 'Nuke — a data machine for physical assets', heading: 'Nuke',
    lead: ABOUT, withBoard: true,
  },
  '/market': {
    path: '/market', title: 'Nuke Market — every auction house, same measures',
    heading: 'Market: every source on the same measures',
    lead: 'Each market is ranked by the lots Nuke holds for it. Every count carries the day it was measured and, where known, ' +
      'the size of the source it is measured against, with the method and confidence of that size.',
    withBoard: true,
  },
  '/journal': {
    path: '/journal', title: 'Nuke Journal — a shop work-log from the record', heading: 'Journal',
    lead: 'Each date projects a shop work-log from the record: photos, receipts and work on the vehicles in the build. ' +
      'The entries are drawn in the app and are not listed here.',
    withBoard: false,
  },
};

function boardHtml(b: Board): string {
  if (!b) return '<p>The live source counts could not be read at this moment, so none are shown here. Open the page in a browser for the board.</p>';
  const top = b.lines.slice(0, 15);
  return `<h2>Sources, ranked by lots held (read ${escapeHtml(b.asOf)})</h2><ol>${
    top.map((l) => `<li>${escapeHtml(sourceSentence(l))}</li>`).join('')}</ol>` +
    `<p>${b.lines.length} sources are on the board; the first ${top.length} are listed. A count is lots Nuke holds, not the number that exist; ` +
    'where the source total is unknown the line says so.</p>';
}

function faceBody(page: FacePage, b: Board): string {
  return `<main><h1>${escapeHtml(page.heading)}</h1><p>${escapeHtml(page.lead)}</p>` +
    '<section aria-labelledby="connect-assistant"><h2 id="connect-assistant">Connect your assistant</h2>' +
    '<p>To work through your Nuke account, connect your assistant to <a href="https://nuke.ag/mcp">https://nuke.ag/mcp</a>. ' +
    'Your assistant opens Nuke sign-in: continue with Facebook or your existing account, then approve the requested access. ' +
    'Sign-in and approval happen on Nuke.</p>' +
    '<p><a href="https://nuke.ag/.well-known/mcp.json">Connector details</a> · ' +
    '<a href="https://nuke.ag/.well-known/oauth-authorization-server">Sign-in discovery</a> · ' +
    '<a href="https://nuke.ag/mcp/advisor">Public vehicle research</a></p></section>' +
    `${page.withBoard ? boardHtml(b) : ''}` +
    '<h2>Read it</h2><ul>' +
    '<li><a href="https://github.com/sss97133/nuke">The repository and its generated, dated numbers</a></li>' +
    '<li><a href="https://nuke.ag/llms.txt">llms.txt</a></li>' +
    '<li><a href="https://nuke.ag/mcp">MCP endpoint</a> · <a href="https://nuke.ag/developers">API and developers</a></li>' +
    '<li><a href="https://nuke.ag/market">Market</a> · <a href="https://nuke.ag/journal">Journal</a> · <a href="https://nuke.ag/cohort">Cohorts</a> · <a href="https://nuke.ag/valuation">Recorded sale prices</a> · <a href="https://nuke.ag/mcp-advisor">Asset Advisor MCP</a> · <a href="https://nuke.ag/use">Use cases</a> · <a href="https://nuke.ag/developers">Developers</a> · <a href="https://nuke.ag/about">About</a> · <a href="https://nuke.ag/methodology">Methodology</a> · <a href="https://nuke.ag/grades">Grades</a> · <a href="https://nuke.ag/sources">Sources</a> · <a href="https://nuke.ag/api/docs">API docs</a> · <a href="https://nuke.ag/compare">Compare</a></li></ul></main>';
}

function faceShell(html: string, page: FacePage): string {
  const t = escapeHtml(page.title);
  const d = escapeHtml(page.lead.slice(0, 300));
  const url = `https://nuke.ag${page.path === '/' ? '' : page.path}`;
  html = html.replace(/<title>[^<]*<\/title>/, `<title>${t}</title>`);
  html = html.replace(/<meta name="description" content="[^"]*"\s*\/>/, `<meta name="description" content="${d}" />`);
  html = html.replace(/<meta property="og:title" content="[^"]*"\s*\/>/, `<meta property="og:title" content="${t}" />`);
  html = html.replace(/<meta property="og:description" content="[^"]*"\s*\/>/, `<meta property="og:description" content="${d}" />`);
  html = html.replace(/<meta property="og:url" content="[^"]*"\s*\/>/, `<meta property="og:url" content="${url}" />`);
  html = html.replace(/<meta name="twitter:title" content="[^"]*"\s*\/>/, `<meta name="twitter:title" content="${t}" />`);
  html = html.replace(/<meta name="twitter:description" content="[^"]*"\s*\/>/, `<meta name="twitter:description" content="${d}" />`);
  html = html.replace(/<link rel="canonical" href="[^"]*"\s*\/>/, `<link rel="canonical" href="${url}" />`);
  return html;
}

const EMPTY_ROOT = '<div id="root"></div>';
const HTML_TYPE = 'text/html; charset=utf-8';

// Only the readable text inside #root needs the source counts. Let the browser
// run the opening script and download the app while that same read finishes.
async function publicFace(request: Request, page: FacePage): Promise<Response> {
  const home = page.path === '/' ? readHomeBoard() : null;
  const board = home?.read ?? (page.withBoard ? fetchBoard() : null);
  const html = faceShell(await getBaseHtml(request.url), page);
  const root = html.indexOf(EMPTY_ROOT);
  const content = (read: BoardRead | null) => `<div id="root">${faceBody(page, read?.board ?? null)}</div>`;

  if (home && !home.settled && root > 0 && request.method === 'GET' && request.headers.get('sec-fetch-mode') === 'navigate') {
    const encoder = new TextEncoder();
    let cancelled = false;
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(encoder.encode(html.slice(0, root)));
      },
      async pull(controller) {
        const read = await home.read;
        if (cancelled) return;
        controller.enqueue(encoder.encode(content(read) + html.slice(root + EMPTY_ROOT.length)));
        controller.close();
      },
      // Other visitors may be waiting on the same board.
      cancel() { cancelled = true; },
    });
    return new Response(stream, {
      headers: { 'Content-Type': HTML_TYPE, 'Cache-Control': 'no-store', 'x-nuke-board': 'streaming' },
    });
  }

  const read = await board;
  return new Response(html.replace(EMPTY_ROOT, () => content(read)), {
    headers: {
      'Content-Type': HTML_TYPE,
      'Cache-Control': home && !read?.board ? 'no-store' : FACE_CACHE,
      'x-nuke-board': read?.status ?? 'not-needed',
    },
  });
}

function llmsTxt(b: Board): string {
  const lines = [
    '# Nuke', '', `> ${ABOUT}`, '',
    '## Connect a user\'s Nuke account',
    '- Account connector: https://nuke.ag/mcp (Streamable HTTP, OAuth authorization code with S256 PKCE).',
    '- Protected resource metadata: https://nuke.ag/.well-known/oauth-protected-resource/mcp',
    '- Authorization server metadata: https://nuke.ag/.well-known/oauth-authorization-server',
    '- Connector details, including the separate public advisor: https://nuke.ag/.well-known/mcp.json',
    'For a request involving the user\'s account, connect the account connector and start its OAuth sign-in flow. ' +
      'The user can continue with Facebook, Apple, Google, GitHub, or their existing Nuke sign-in, then approve the requested access. ' +
      'Use the registered client callback, state, and PKCE flow; do not construct a sign-in link without those values.',
    'Request only the scopes needed for the user\'s task; sign-in does not grant every tool or access to every vehicle. ' +
      'Keep credentials in the client\'s connection storage. Never ask for a password, browser session, or Supabase service key in chat.',
    'A website link describes this connection; the assistant client must support remote MCP and OAuth to add it. ' +
      'If it cannot add a discovered connector, show its connection settings and use https://nuke.ag/mcp there.',
    '',
    '## Read these first',
    '- [Repository README, with generated and dated numbers](https://github.com/sss97133/nuke)',
    '- [The data machine: nine layers from log to outcome](https://github.com/sss97133/nuke/blob/main/docs/ledger/theory/data-machine.md)',
    '- [Evidence: graded predictions and the stack registry](https://nuke.ag/evidence.md)',
    '', '## Use it',
    '- [MCP Asset Advisor (read-only, cited)](https://nuke.ag/mcp/advisor)',
    '- [How to connect the Asset Advisor in Claude, ChatGPT, or Cursor](https://nuke.ag/mcp-advisor)',
    '- [MCP server card](https://nuke.ag/.well-known/mcp.json)',
    '- [MCP full connector](https://nuke.ag/mcp)',
    '- [Vehicle API: GET /api/v1/vehicle/{id}](https://nuke.ag/api/v1/vehicle)',
    '- [Developers](https://nuke.ag/developers)',
    '- [API docs](https://nuke.ag/api/docs)',
    '- [Methodology](https://nuke.ag/methodology)',
    '- [About](https://nuke.ag/about)',
    '- [Grades](https://nuke.ag/grades)',
    '- [Sources](https://nuke.ag/sources)',
    '- [Compare](https://nuke.ag/compare)',
    '- [Sitemap](https://nuke.ag/sitemap.xml)',
    '', '## Nuke Asset Advisor',
    'Install in any MCP client as a Streamable HTTP server at `https://nuke.ag/mcp/advisor`.',
    'Tools: find_asset, get_asset, get_comps, value_asset, evaluate_listing, budget_options.',
    "No credential needed. The six advisor tools answer visitors from public records only (no private vehicles or owner data, nothing written, no photo analysis); evaluate_listing reads Bring a Trailer listings only for now.",
    'Every answer is an evidence envelope: cite source_name, source_url, and event_time; never invent missing fields — say not recorded.',
    'event_time is the real-world sale/auction clock; ingested_at is when Nuke learned the row — do not conflate them.',
    '', '## Sources and their coverage',
  ];
  if (b) {
    lines.push(`Read ${b.asOf}. A count is lots Nuke holds; the source total is what exists, with its method.`, '');
    for (const l of b.lines.slice(0, 15)) lines.push(`- ${sourceSentence(l)}`);
  } else {
    lines.push('The live counts could not be read when this file was produced, so none are listed.');
  }
  lines.push('', '## Notes',
    '- Every number on the site carries a date. A bare number without one is a bug; report it.',
    '- Pages are drawn by JavaScript; this file and the HTML text on each page are the readable summary.');
  return lines.join('\n') + '\n';
}

// ── Open job, provider and organization pages ──────────────────────────────

const WORK_CACHE = 'public, s-maxage=300, stale-while-revalidate=3600';
const SITEMAP_CACHE = 'public, s-maxage=21600, stale-while-revalidate=86400';
const HANDLE_RE = /^[A-Za-z0-9_.-]{1,64}$/;

function anonHeaders(): Record<string, string> {
  return { apikey: SUPABASE_ANON, 'Content-Type': 'application/json',
    ...(SUPABASE_ANON.startsWith('eyJ') ? { Authorization: `Bearer ${SUPABASE_ANON}` } : {}) };
}

/** One anon PostgREST call: the decoded JSON, or how it failed (the refusing status; null when nothing usable came back in time). */
async function anonRead(path: string, init: RequestInit, ms: number): Promise<Read<unknown>> {
  if (!SUPABASE_URL || !SUPABASE_ANON) return { ok: false, status: null };
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), ms);
  try {
    const resp = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, { ...init, headers: anonHeaders(), signal: ctl.signal });
    if (!resp.ok) return { ok: false, status: resp.status };
    return { ok: true, value: await resp.json() };
  } catch { return { ok: false, status: null }; } finally { clearTimeout(timer); }
}

/** An anon reader call that says why it failed. */
async function anonRpcRead(fn: string, args: Record<string, unknown>, ms = 4000): Promise<Read<Record<string, unknown>>> {
  const r = await anonRead(`rpc/${fn}`, { method: 'POST', body: JSON.stringify(args) }, ms);
  if (!r.ok) return r;
  const v = r.value;
  return v && typeof v === 'object' && !Array.isArray(v) ? { ok: true, value: v as Record<string, unknown> } : { ok: false, status: null };
}

/** An anon PostgREST read of rows the row policies already open, saying why it failed. No rows is still ok. */
async function anonRowsRead(path: string, ms = 4000): Promise<Read<Record<string, unknown>[]>> {
  const r = await anonRead(path, {}, ms);
  if (!r.ok) return r;
  return Array.isArray(r.value) ? { ok: true, value: r.value as Record<string, unknown>[] } : { ok: false, status: null };
}

/** An anon reader call; null when it refuses, fails or takes too long (the page then keeps the plain app shell). */
async function anonRpc(fn: string, args: Record<string, unknown>, ms = 4000): Promise<Record<string, unknown> | null> {
  const r = await anonRpcRead(fn, args, ms);
  return r.ok ? r.value : null;
}

// Only the two public HTML reports use this anonymous, year-grain read.
// Share the pending JSON in this worker, never a vehicle record or a settled
// result. A new registration, visibility change or retry must see a new read.
const pendingYears = new Map<string, ReturnType<typeof anonRpc>>();
function readPublicYear(make: string, model: string, year: number) {
  const args = { p_make: make, p_model: model, p_year: year, p_grain: 'year' };
  const key = JSON.stringify(args);
  const pending = pendingYears.get(key);
  if (pending) return pending;
  const read = anonRpc('get_make_model_terminal', args);
  // Bound bookkeeping even on a burst of distinct crawler URLs.
  if (pendingYears.size >= 64) return read;
  const shared = read.finally(() => { pendingYears.delete(key); });
  pendingYears.set(key, shared);
  return shared;
}

/** An anon PostgREST read of rows the row policies already open; null on any failure. */
async function anonRows(path: string, ms = 4000): Promise<Record<string, unknown>[] | null> {
  const r = await anonRowsRead(path, ms);
  return r.ok ? r.value : null;
}

async function openJobIds(): Promise<Read<{ ids: string[]; asOf: string | null }>> {
  const ids: string[] = [];
  let after: string | null = null;
  let asOf: string | null = null;
  for (let page = 0; page < 10; page++) {
    const got = await anonRpcRead('open_requirements_read', { p_after: after, p_limit: 100, p_kind: null });
    if (!got.ok) return page === 0 ? got : { ok: true, value: { ids, asOf } };
    const r = got.value;
    asOf = asOf ?? (typeof r.as_of === 'string' ? r.as_of : null);
    for (const row of Array.isArray(r.rows) ? r.rows : []) {
      const id = (row as Record<string, unknown>)?.work_order_id;
      if (typeof id === 'string' && UUID_RE.test(id)) ids.push(id);
    }
    after = typeof r.next_after === 'string' ? r.next_after : null;
    if (!after) break;
  }
  return { ok: true, value: { ids, asOf } };
}

/** Public organizations in pages of 1,000 (PostgREST returns at most that many rows per request); a failure only if the first page fails. */
async function publicOrganizations(): Promise<Read<Record<string, unknown>[]>> {
  const out: Record<string, unknown>[] = [];
  for (let offset = 0; offset < 20000; offset += 1000) {
    const got = await anonRowsRead(`organizations?is_public=eq.true&select=id,updated_at&order=id.asc&limit=1000&offset=${offset}`, 6000);
    if (!got.ok) return offset === 0 ? got : { ok: true, value: out };
    out.push(...got.value);
    if (got.value.length < 1000) break;
  }
  return { ok: true, value: out };
}

async function workSitemap(): Promise<Response> {
  const [jobs, providers, orgs] = await Promise.all([
    openJobIds(),
    anonRpcRead('discovery_providers_read', { p_limit: 5000 }),
    publicOrganizations(),
  ]);
  // Nothing readable at all is an outage, not an empty site: a sitemap with no pages in it would be kept by the edge for hours.
  // (When some readers answer, the sitemap is still served and x-nuke-sitemap says which did not.)
  if (!jobs.ok && !providers.ok && !orgs.ok) return upstreamUnavailable(jobs.status ?? providers.status ?? orgs.status);
  const status = `jobs=${jobs.ok ? 'ok' : 'unread'};providers=${providers.ok ? 'ok' : 'unread'};organizations=${orgs.ok ? 'ok' : 'unread'}`;
  const urls = workSitemapUrls(jobs.ok ? jobs.value.ids : [], providers.ok ? providers.value : null,
    (orgs.ok ? orgs.value : []).filter(o => typeof o.id === 'string' && UUID_RE.test(o.id as string)), jobs.ok ? jobs.value.asOf : null);
  return new Response(sitemapXml(urls), {
    headers: { 'Content-Type': 'application/xml; charset=utf-8', 'Cache-Control': SITEMAP_CACHE, 'x-nuke-sitemap': status },
  });
}

/** The page for an open job, provider or organization route, or null to fall through to the plain app shell. */
async function workPage(pathname: string, requestUrl: string): Promise<Response | null> {
  const path = pathname.length > 1 ? pathname.replace(/\/$/, '') : pathname;
  // The app shell is fetched alongside the readers (it does not depend on them); unused when the route falls through.
  const shaped = path === '/jobs' || /^\/jobs\/[0-9a-f-]{36}$/i.test(path) || /^\/org\/[0-9a-f-]{36}$/i.test(path)
    || (/^\/providers\/[^/]+$/.test(path) && !path.startsWith('/providers/actor'));
  if (!shaped) return null;
  const shell = getBaseHtml(requestUrl).catch(() => null);
  let page = null;
  if (path === '/jobs') {
    page = jobsBoardFace(await anonRpc('open_requirements_read', { p_after: null, p_limit: 25, p_kind: null }));
  } else if (/^\/jobs\/[^/]+$/.test(path)) {
    const id = path.slice('/jobs/'.length);
    if (!UUID_RE.test(id)) return null;
    const [jp, res] = await Promise.all([anonRpc('work_order_job_path_read', { p_work_order_id: id }), anonRpc('work_order_resources_read', { p_work_order_id: id })]);
    if (!jp) return null;
    const vid = typeof jp.vehicle_id === 'string' && UUID_RE.test(jp.vehicle_id) ? jp.vehicle_id : null;
    const veh = vid ? await anonRows(`vehicles?id=eq.${vid}&is_public=eq.true&select=primary_image_url`, 2500) : null;
    const img = veh?.[0]?.primary_image_url;
    // The preview image is used only when the image row policies show that photo to anyone (not held, not sensitive).
    const shown = typeof img === 'string' && /^https:\/\//.test(img)
      ? await anonRows(`vehicle_images?vehicle_id=eq.${vid}&image_url=eq.${encodeURIComponent(img)}&select=id&limit=1`, 2500) : null;
    page = jobFace(id, jp, res, shown && shown.length > 0 ? img as string : null);
  } else if (/^\/providers\/[^/]+$/.test(path) && !path.startsWith('/providers/actor')) {
    const handle = decodeURIComponent(path.slice('/providers/'.length));
    if (!HANDLE_RE.test(handle)) return null;
    const rows = await anonRows(`profiles?username=eq.${encodeURIComponent(handle)}&is_public=eq.true&select=id&limit=1`, 2500);
    const uid = rows?.[0]?.id;
    if (typeof uid !== 'string' || !UUID_RE.test(uid)) return null;
    const profile = await anonRpc('provider_profile_read', { p_user_id: uid, p_actor_id: null }, 6000);
    if (!profile) return null;
    page = providerFace(handle, profile);
  } else if (/^\/org\/[^/]+$/.test(path)) {
    const id = path.slice('/org/'.length);
    if (!UUID_RE.test(id)) return null;
    const [rows, supply] = await Promise.all([
      anonRows(`organizations?id=eq.${id}&is_public=eq.true&select=id,business_name,name,city,state,business_type&limit=1`, 2500),
      anonRpc('organization_supply_read', { p_organization_id: id }, 2500),
    ]);
    if (!rows?.[0]) return null;
    page = organizationFace(id, rows[0], supply);
  }
  if (!page) return null;
  const html = await shell;
  if (!html) return null;
  return new Response(injectPage(html, page), { headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': WORK_CACHE } });
}

// ── Fetch base HTML ──────────────────────────────────────────────────────────

async function getBaseHtml(requestUrl: string): Promise<string> {
  const rootUrl = new URL('/', requestUrl).toString();
  const base = await fetch(rootUrl, { headers: { [INTERNAL_HEADER]: '1' } });
  return base.text();
}

// ── Inject vehicle data into HTML ────────────────────────────────────────────

function injectVehicleData(
  html: string,
  v: Record<string, unknown>,
  sales: Record<string, unknown>[] | null,
  terminal: unknown,
  listing: Record<string, unknown>[] | null = null,
  images: Record<string, unknown>[] | null = null,
  answer: SoldAnswer | null = null,
): string {
  const page = buildVehicleReport(v, sales, terminal, listing, images, answer);
  if (!page) return html;
  html = injectPage(html, page);
  const vehicleDataScript = `<script type="application/json" id="vehicle-data">${JSON.stringify(v).replace(/</g, '\\u003c')}</script>`;
  const apiMeta = `<meta name="nuke:api" content="https://nuke.ag/api/v1/vehicle/${v.id}" />`;
  return html.replace('</head>', `${apiMeta}\n${vehicleDataScript}\n</head>`);
}

// ── Main middleware ──────────────────────────────────────────────────────────

export default async function middleware(request: Request): Promise<Response | undefined> {
  const url = new URL(request.url);

  // The base-HTML fetch below calls this deployment's own root; let it through to the static shell.
  if (request.headers.get(INTERNAL_HEADER)) return undefined;

  // ── MCP server card (agent discovery) ──
  if (url.pathname === '/.well-known/mcp.json') {
    return new Response(JSON.stringify(MCP_SERVER_CARD, null, 2) + '\n', {
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'public, max-age=300',
        'Access-Control-Allow-Origin': '*',
      },
    });
  }

  // ── Real 404s for unknown agent/docs paths (do not SPA-fallback as 200 HTML) ──
  if (url.pathname === '/docs' || url.pathname.startsWith('/docs/')) {
    return new Response(JSON.stringify({ error: 'not_found', path: url.pathname }), {
      status: 404,
      headers: { 'Content-Type': 'application/json; charset=utf-8', 'Access-Control-Allow-Origin': '*' },
    });
  }
  if (url.pathname === '/api' || url.pathname === '/api/') {
    return new Response(JSON.stringify({
      error: 'not_found',
      path: url.pathname,
      hint: 'Use /api/v1/vehicle/{id}, /mcp/advisor, or https://nuke.ag/llms.txt',
    }), {
      status: 404,
      headers: { 'Content-Type': 'application/json; charset=utf-8', 'Access-Control-Allow-Origin': '*' },
    });
  }

  // ── /llms.txt and the readable public pages ──
  if (url.pathname === '/llms.txt') {
    const read = await fetchBoard();
    return new Response(llmsTxt(read.board), {
      headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': FACE_CACHE, 'Access-Control-Allow-Origin': '*', 'x-nuke-board': read.status },
    });
  }
  const face = FACE[url.pathname.length > 1 ? url.pathname.replace(/\/$/, '') : url.pathname];
  if (face) return publicFace(request, face);

  const product = productFace(url.pathname) ?? buildUseCaseFace(url.pathname);
  if (product) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const html = await getBaseHtml(request.url);
    if (!html) return undefined;
    return new Response(injectPage(html, product), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  const legalPath = url.pathname.length > 1 ? url.pathname.replace(/\/$/, '') : url.pathname;
  const legalDoc = LEGAL_DOCS[legalPath];
  if (legalDoc) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const [html, markdown] = await Promise.all([getBaseHtml(request.url), fetchText(new URL(legalDoc.file, request.url).toString())]);
    const page = markdown ? legalFace(legalPath, markdown) : null;
    if (!html || !page) return undefined;
    return new Response(injectPage(html, page), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  const trustPath = url.pathname.length > 1 ? url.pathname.replace(/\/$/, '') : url.pathname;
  if (trustPath === '/methodology' || trustPath === '/about' || trustPath === '/grades' || trustPath === '/sources') {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const origin = new URL(request.url).origin;
    const [html, evidence, read] = await Promise.all([
      getBaseHtml(request.url),
      trustPath === '/about' || trustPath === '/grades' ? fetchEvidence(origin) : Promise.resolve(null),
      trustPath === '/sources' ? fetchBoard() : Promise.resolve(null),
    ]);
    if (!html) return undefined;
    const page = trustFace(trustPath, { evidence, board: read?.board ?? null });
    if (!page) return undefined;
    return new Response(injectPage(html, page), {
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': FACE_CACHE,
        ...(read ? { 'x-nuke-board': read.status } : {}),
      },
    });
  }

  const compare = buildCompareFace(url.pathname);
  if (compare) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const html = await getBaseHtml(request.url);
    if (!html) return undefined;
    return new Response(injectPage(html, compare), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  // ── Sign-in and work console: static text painted before the app's code arrives ──
  const fixed = staticFace(url.pathname);
  if (fixed) {
    return new Response(injectPage(await getBaseHtml(request.url), fixed), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  // ── /cohort/:make/:model/:year ──
  const cohort = parseCohortPath(url.pathname);
  if (cohort) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const [html, terminal] = await Promise.all([
      getBaseHtml(request.url),
      readPublicYear(displayToken(cohort.make), displayToken(cohort.model), cohort.year),
    ]);
    if (!html) return undefined;
    return new Response(injectPage(html, cohortFace(cohort.make, cohort.model, cohort.year, terminal)), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  const cohortHub = parseCohortHubPath(url.pathname);
  if (cohortHub) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    const query = cohortHub.kind === 'index'
      ? yearProfilesQuery()
      : cohortHub.kind === 'make'
        ? yearProfilesQuery(cohortHub.make)
        : yearProfilesQuery(cohortHub.make, cohortHub.model);
    const [html, read] = await Promise.all([getBaseHtml(request.url), anonRowsRead(query)]);
    if (!html || !read.ok) return undefined;
    const rows = read.value.map(parseYearProfile).filter((r): r is NonNullable<typeof r> => r != null);
    return new Response(injectPage(html, buildCohortHubFace(cohortHub, rows)), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': FACE_CACHE },
    });
  }

  // ── Open job, provider and organization pages, and their sitemap ──
  if (url.pathname === '/sitemap-work.xml') return workSitemap();
  if (/^\/(jobs|providers|org)(\/|$)/.test(url.pathname)) {
    const accept = request.headers.get('Accept') || '';
    if (accept && !accept.includes('text/html') && !accept.includes('*/*')) return undefined;
    return (await workPage(url.pathname, request.url)) ?? undefined;
  }

  // ── /api/v1/vehicle/:id (REST API) ──
  const apiMatch = url.pathname.match(/^\/api\/v1\/vehicle\/([^/]+)/);
  if (apiMatch) {
    const apiVehicleId = apiMatch[1];
    if (!UUID_RE.test(apiVehicleId)) {
      return new Response(
        JSON.stringify({
          error: 'Invalid vehicle ID',
          message: 'Vehicle ID must be a valid UUID. Example: /api/v1/vehicle/14123fbf-7eb6-4dd6-b0ca-bbc83db06a28',
        }),
        { status: 400, headers: { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*' } },
      );
    }
    if (!SUPABASE_URL || !SUPABASE_KEY) {
      return new Response(JSON.stringify({ error: 'Server misconfigured' }), {
        status: 500, headers: { 'Content-Type': 'application/json' },
      });
    }
    const [read, facts] = await Promise.all([fetchVehicleJson(apiVehicleId), fetchPriceFacts(apiVehicleId)]);
    if (!read.ok) return upstreamUnavailable(read.status);
    const vehicle = read.value;
    if (!vehicle) {
      return new Response(
        JSON.stringify({ error: 'Vehicle not found', message: 'Vehicle does not exist or is not public.' }),
        { status: 404, headers: { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*' } },
      );
    }
    const answer = soldAnswer(vehicle, facts, vehicle.trust, vehicle.sold);
    return new Response(
      JSON.stringify({
        data: withSoldAnswer(vehicle, answer),
        meta: {
          url: `https://nuke.ag/vehicle/${vehicle.id}`,
          api_url: `https://nuke.ag/api/v1/vehicle/${vehicle.id}`,
          mcp_endpoint: 'https://nuke.ag/mcp/advisor',
          mcp_tool: 'get_asset',
          mcp_hint: 'Cited asset reads: https://nuke.ag/mcp/advisor. Full connector remains at https://nuke.ag/mcp.',
        },
      }),
      {
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': vehicleCache(answer),
          'Access-Control-Allow-Origin': '*',
          'Access-Control-Allow-Methods': 'GET, OPTIONS',
        },
      },
    );
  }

  // ── /api/v1/vehicle/ (API docs, no ID) ──
  if (url.pathname === '/api/v1/vehicle' || url.pathname === '/api/v1/vehicle/') {
    return new Response(
      JSON.stringify({
        name: 'Nuke Vehicle API',
        version: '1.0',
        usage: {
          get_vehicle: {
            method: 'GET',
            path: '/api/v1/vehicle/{id}',
            description: 'Returns public vehicle data by UUID.',
            example: 'https://nuke.ag/api/v1/vehicle/14123fbf-7eb6-4dd6-b0ca-bbc83db06a28',
            fields: { sale_price: 'US dollars: the sold amount the vehicle page shows. Null when no sale is proven, when the amount is not trusted or when it could not be read. A sale abroad is converted, so this is not the amount in the currency of that sale.' },
          },
        },
        mcp: {
          endpoint: 'https://nuke.ag/mcp',
          description: 'Model Context Protocol endpoint. Six public vehicle lookups need no sign-in; my_garage, add_my_car, add_car_fact and add_car_photos work on the signed-in person\'s own cars.',
        },
        docs: 'https://nuke.ag/developers',
      }),
      {
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'public, s-maxage=3600',
          'Access-Control-Allow-Origin': '*',
        },
      },
    );
  }

  // ── /vehicle/:id (dynamic vehicle data) ──
  const vehicleMatch = url.pathname.match(/^\/vehicle\/([^/]+)/);
  if (!vehicleMatch) return undefined;

  const vehicleId = vehicleMatch[1];
  if (!UUID_RE.test(vehicleId)) return undefined; // fall through to SPA

  // Check if we can fetch from Supabase
  if (!SUPABASE_URL || !SUPABASE_KEY) return undefined;

  const accept = request.headers.get('Accept') || '';
  const wantsJson = accept.includes('application/json') && !accept.includes('text/html');
  const read = await (wantsJson ? fetchVehicleJson(vehicleId) : fetchVehicle(vehicleId));
  // A JSON client is told the data store is down; a page request falls through to the app shell, which reads for itself.
  if (!read.ok) return wantsJson ? upstreamUnavailable(read.status) : undefined;
  const vehicle = read.value;
  if (!vehicle) return undefined;

  // ── Accept: application/json → return raw JSON ──
  if (wantsJson) {
    const answer = soldAnswer(vehicle, await fetchPriceFacts(vehicleId), vehicle.trust, vehicle.sold);
    return new Response(
      JSON.stringify({
        data: withSoldAnswer(vehicle, answer),
        meta: {
          url: `https://nuke.ag/vehicle/${vehicle.id}`,
          api_url: `https://nuke.ag/api/v1/vehicle/${vehicle.id}`,
          mcp_endpoint: 'https://nuke.ag/mcp/advisor',
          mcp_tool: 'get_asset',
        },
      }),
      {
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': vehicleCache(answer),
          'Access-Control-Allow-Origin': '*',
        },
      },
    );
  }

  // ── HTML response with injected vehicle data ──
  const year = typeof vehicle.year === 'number' ? vehicle.year : Number(vehicle.year);
  const make = typeof vehicle.make === 'string' ? vehicle.make : '';
  const model = typeof vehicle.model === 'string' ? vehicle.model : '';
  const [html, facts, eventsRead, imageRows, terminal] = await Promise.all([
    getBaseHtml(request.url),
    fetchPriceFacts(vehicleId),
    fetchVehicleEvents(String(vehicle.id)),
    // Gallery photos are read as anon on purpose: only photos the image
    // policies show to anyone are rendered. The primary photo comes from the
    // vehicles row itself, as it already did for the page's preview image.
    anonRows(`vehicle_images?vehicle_id=eq.${vehicleId}&select=image_url,position&order=position.asc&limit=12`, 2500),
    vehicle.year != null && Number.isFinite(year) && make && model
      ? readPublicYear(make, model, year)
      : Promise.resolve(null),
  ]);
  const events = eventsRead.ok ? eventsRead.value : null;
  const answer = soldAnswer(vehicle, facts, events?.trust, events?.sold);
  const pageHtml = injectVehicleData(
    html,
    withSoldAnswer(vehicle, answer),
    // Without the reader's answer no sold event can be checked against it, so none is shown.
    eventsRead.ok && answer ? eventsRead.value.sold : null,
    terminal,
    eventsRead.ok ? eventsRead.value.listing : null,
    imageRows,
    answer,
  );

  return new Response(pageHtml, {
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': vehicleCache(answer),
    },
  });
}
