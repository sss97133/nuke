// Public sitemap index and 50k-URL vehicle / cohort chunks, served by nuke_frontend/api/sitemaps/.
// PostgREST max_rows is 1,000, so each chunk is read as successive Range pages. Queries always
// filter is_public and deleted_at, including when the service role key is used.
//
// This module is loaded by Vercel Node functions, which compile with Node16 module resolution
// and cannot import local files without an explicit .js extension, and cannot depend on the
// Edge middleware graph in discoveryFace.ts. XML helpers and paths live here so a function
// boot cannot fail on a missing specifier.
import { gzipSync } from 'node:zlib';

export const SITE = 'https://nuke.ag';

export type SitemapUrl = { loc: string; lastmod?: string | null };

function escapeXml(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

export function sitemapXml(urls: SitemapUrl[]): string {
  return '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' +
    urls.map((u) => `  <url><loc>${escapeXml(u.loc)}</loc>${u.lastmod ? `<lastmod>${escapeXml(u.lastmod)}</lastmod>` : ''}</url>`).join('\n') +
    '\n</urlset>\n';
}

export function sitemapIndexXml(sitemaps: SitemapUrl[]): string {
  return '<?xml version="1.0" encoding="UTF-8"?>\n<sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' +
    sitemaps.map((u) => `  <sitemap><loc>${escapeXml(u.loc)}</loc>${u.lastmod ? `<lastmod>${escapeXml(u.lastmod)}</lastmod>` : ''}</sitemap>`).join('\n') +
    '\n</sitemapindex>\n';
}

export function cohortMakePath(make: string): string {
  return `/cohort/${encodeURIComponent(make.trim().toLowerCase())}`;
}

export function cohortModelPath(make: string, model: string): string {
  return `/cohort/${encodeURIComponent(make.trim().toLowerCase())}/${encodeURIComponent(model.trim().toLowerCase())}`;
}

/** Stable, lowercase canonical path for a year-make-model page (same as cohortReport.cohortPath). */
export function cohortPath(make: string, model: string, year: number): string {
  return `${cohortModelPath(make, model)}/${year}`;
}

export type YearProfile = {
  make: string;
  model: string;
  year: number;
  updated_at: string | null;
};

export function parseYearProfile(row: unknown): YearProfile | null {
  if (!row || typeof row !== 'object' || Array.isArray(row)) return null;
  const r = row as Record<string, unknown>;
  const make = typeof r.canonical_make === 'string' && r.canonical_make.trim() ? r.canonical_make.trim() : '';
  const model = typeof r.canonical_model === 'string' && r.canonical_model.trim() ? r.canonical_model.trim() : '';
  const year = typeof r.year === 'number' && Number.isFinite(r.year)
    ? r.year
    : (typeof r.year === 'string' && /^\d{4}$/.test(r.year) ? Number(r.year) : null);
  if (!make || !model || year == null || !Number.isInteger(year) || year < 1885 || year > 2100) return null;
  const updated = typeof r.updated_at === 'string' ? r.updated_at.slice(0, 10) : null;
  return { make, model, year, updated_at: updated };
}

export const SITEMAP_CHUNK = 50_000;
export const SITEMAP_PAGE = 1_000;
export const SITEMAP_RANGE_CONCURRENCY = 20;
export const SITEMAP_CACHE = 'public, s-maxage=86400, stale-while-revalidate=86400';
export const SITEMAP_UNAVAILABLE = 'no-store';
export const SITEMAP_FALLBACK_CACHE = 'public, s-maxage=60, stale-while-revalidate=30';

export type RestEnv = { url: string; key: string };

export type Read<T> = { ok: true; value: T } | { ok: false; status: number | null };

export const STATIC_SITEMAP_URLS: SitemapUrl[] = [
  { loc: `${SITE}/` },
  { loc: `${SITE}/market` },
  { loc: `${SITE}/journal` },
  { loc: `${SITE}/jobs` },
  { loc: `${SITE}/cohort` },
  { loc: `${SITE}/valuation` },
  { loc: `${SITE}/mcp-advisor` },
  { loc: `${SITE}/use` },
  { loc: `${SITE}/use/dealers` },
  { loc: `${SITE}/use/shops` },
  { loc: `${SITE}/use/auction-houses` },
  { loc: `${SITE}/about` },
  { loc: `${SITE}/methodology` },
  { loc: `${SITE}/grades` },
  { loc: `${SITE}/sources` },
  { loc: `${SITE}/developers` },
  { loc: `${SITE}/api/docs` },
  { loc: `${SITE}/compare` },
  { loc: `${SITE}/compare/nuke-vs-hagerty` },
  { loc: `${SITE}/compare/nuke-vs-classic-com` },
  { loc: `${SITE}/compare/nuke-vs-bat-results` },
  { loc: `${SITE}/alternatives` },
  { loc: `${SITE}/privacy` },
  { loc: `${SITE}/terms` },
];

export function chunkCount(total: number, size = SITEMAP_CHUNK): number {
  if (!Number.isFinite(total) || total <= 0) return 0;
  return Math.ceil(total / size);
}

export function parseChunkParam(raw: string | string[] | undefined): number | null {
  const s = Array.isArray(raw) ? raw[0] : raw;
  if (!s || !/^\d+$/.test(s)) return null;
  const n = Number(s);
  return Number.isInteger(n) && n >= 0 && n < 1000 ? n : null;
}

export function parseContentRangeTotal(header: string | null): number | null {
  if (!header) return null;
  const m = /\/(\d+)\s*$/.exec(header);
  return m ? Number(m[1]) : null;
}

const dayOf = (iso: string | null | undefined) => (iso ? iso.slice(0, 10) : null);

function restHeaders(env: RestEnv, extra?: Record<string, string>): Record<string, string> {
  return {
    apikey: env.key,
    Authorization: `Bearer ${env.key}`,
    Accept: 'application/json',
    ...extra,
  };
}

export async function restExactCount(env: RestEnv, pathAndQuery: string): Promise<Read<number>> {
  const url = `${env.url}/rest/v1/${pathAndQuery}`;
  try {
    const resp = await fetch(url, {
      headers: restHeaders(env, { Prefer: 'count=exact', Range: '0-0' }),
    });
    if (!resp.ok && resp.status !== 206) return { ok: false, status: resp.status };
    const total = parseContentRangeTotal(resp.headers.get('content-range'));
    if (total == null) return { ok: false, status: null };
    return { ok: true, value: total };
  } catch {
    return { ok: false, status: null };
  }
}

async function restRange<T>(env: RestEnv, pathAndQuery: string, from: number, to: number): Promise<Read<T[]>> {
  const url = `${env.url}/rest/v1/${pathAndQuery}`;
  try {
    const resp = await fetch(url, {
      headers: restHeaders(env, { Range: `${from}-${to}`, Prefer: 'count=none' }),
    });
    if (resp.status === 416) return { ok: true, value: [] };
    if (!resp.ok && resp.status !== 206) return { ok: false, status: resp.status };
    const rows = await resp.json();
    if (!Array.isArray(rows)) return { ok: false, status: null };
    return { ok: true, value: rows as T[] };
  } catch {
    return { ok: false, status: null };
  }
}


export function acceptEncodingHeader(value: unknown): string | undefined {
  if (Array.isArray(value)) return value.filter((v): v is string => typeof v === 'string').join(',');
  return typeof value === 'string' ? value : undefined;
}

async function collectChunk<T, U>(
  env: RestEnv,
  pathAndQuery: string,
  chunk: number,
  mapRow: (row: T) => U | null,
): Promise<Read<U[]>> {
  const start = chunk * SITEMAP_CHUNK;
  const pages: { from: number; to: number }[] = [];
  for (let offset = start; offset < start + SITEMAP_CHUNK; offset += SITEMAP_PAGE) {
    pages.push({ from: offset, to: Math.min(offset + SITEMAP_PAGE - 1, start + SITEMAP_CHUNK - 1) });
  }
  const urls: U[] = [];
  for (let i = 0; i < pages.length; i += SITEMAP_RANGE_CONCURRENCY) {
    const batch = pages.slice(i, i + SITEMAP_RANGE_CONCURRENCY);
    const results = await Promise.all(batch.map((p) => restRange<T>(env, pathAndQuery, p.from, p.to)));
    for (let j = 0; j < results.length; j++) {
      // Vercel's Node16 compile does not narrow `Read<T[]>` after `!got.ok` when T is generic
      // (or when the value was indexed), so `got.status` was a TS2339 and the chunk functions
      // were dropped from the build output ("Requested function was not found").
      const got = results[j];
      if (!got || got.ok === false) return got && got.ok === false ? got : { ok: false, status: null };
      for (const row of got.value) {
        const mapped = mapRow(row);
        if (mapped) urls.push(mapped);
      }
      const page = batch[j];
      if (page && got.value.length < page.to - page.from + 1) return { ok: true, value: urls };
    }
  }
  return { ok: true, value: urls };
}

const PUBLIC_VEHICLES =
  'vehicles?is_public=eq.true&deleted_at=is.null&select=id,updated_at&order=id.asc';

const YEAR_COHORTS =
  'make_model_profiles?grain=eq.year&year=not.is.null&select=canonical_make,canonical_model,year,updated_at&order=canonical_make.asc,canonical_model.asc,year.asc';

// The index only needs to know whether vehicles exist (the bucket list is fixed), so this is a
// one-row read, not count=exact over every public vehicle (a count(*) there exceeds 9 s).
export async function countPublicVehicles(env: RestEnv): Promise<Read<number>> {
  const got = await restRange<VehicleRow>(env, PUBLIC_VEHICLES, 0, 0);
  return got.ok === false ? got : { ok: true, value: got.value.length };
}

export function countYearCohorts(env: RestEnv): Promise<Read<number>> {
  return restExactCount(env, YEAR_COHORTS);
}

type VehicleRow = { id?: unknown; updated_at?: unknown };
type CohortRow = { canonical_make?: unknown; canonical_model?: unknown; year?: unknown; updated_at?: unknown };

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Public-vehicle sitemaps are fixed slices of the uuid space (top 6 bits), not row positions. */
export const VEHICLE_SITEMAP_BUCKETS = 64;

export function vehicleBucketCount(total: number): number {
  return Number.isFinite(total) && total > 0 ? VEHICLE_SITEMAP_BUCKETS : 0;
}

/** A bucket is VEHICLE_SLICES_PER_BUCKET of the 256 slices (the uuid's first byte) vehicle_sitemap_slices holds. */
export const VEHICLE_SLICES_PER_BUCKET = 256 / VEHICLE_SITEMAP_BUCKETS;

function sliceBound(slice: number): string {
  return `${slice.toString(16).padStart(2, '0')}000000-0000-0000-0000-000000000000`;
}

type SliceRow = { slice?: unknown; ids?: unknown; lastmods?: unknown };

// Reads one bucket of public vehicles from vehicle_sitemap_slices: one row per slice, rebuilt about once a day by
// the vehicle-sitemap-slices job (20261203081347). The live keyset walk below cost a heap read per vehicle, and every
// production deploy empties the CDN cache, so crawlers re-ran it after each of 60 deploys: 7,200 walk pages and
// 38 GB of disk reads between 2026-12-02 20:05Z and 2026-12-03 07:40Z. A slice the job has not built yet (or a
// failed read of the table) is walked live, as before.
export async function publicVehicleUrls(env: RestEnv, bucket: number): Promise<Read<SitemapUrl[]>> {
  if (!Number.isInteger(bucket) || bucket < 0 || bucket >= VEHICLE_SITEMAP_BUCKETS) return { ok: true, value: [] };
  const first = bucket * VEHICLE_SLICES_PER_BUCKET;
  const stored = await restRange<SliceRow>(
    env,
    `vehicle_sitemap_slices?slice=gte.${first}&slice=lt.${first + VEHICLE_SLICES_PER_BUCKET}&select=slice,ids,lastmods&order=slice.asc`,
    0,
    VEHICLE_SLICES_PER_BUCKET - 1,
  );
  const bySlice = new Map<number, SliceRow>();
  if (stored.ok) for (const row of stored.value) if (typeof row.slice === 'number') bySlice.set(row.slice, row);
  const urls: SitemapUrl[] = [];
  for (let slice = first; slice < first + VEHICLE_SLICES_PER_BUCKET && urls.length < SITEMAP_CHUNK; slice++) {
    const row = bySlice.get(slice);
    if (row && Array.isArray(row.ids) && Array.isArray(row.lastmods) && row.ids.length === row.lastmods.length) {
      row.ids.forEach((id, i) => {
        if (urls.length >= SITEMAP_CHUNK || typeof id !== 'string' || !UUID_RE.test(id)) return;
        const day = row.lastmods && Array.isArray(row.lastmods) ? row.lastmods[i] : null;
        urls.push({ loc: `${SITE}/vehicle/${id}`, lastmod: dayOf(typeof day === 'string' ? day : null) });
      });
      continue;
    }
    const upper = slice + 1 < 256 ? sliceBound(slice + 1) : null;
    const walked = await walkPublicVehicles(env, sliceBound(slice), upper, SITEMAP_CHUNK - urls.length);
    if (walked.ok === false) return walked;
    urls.push(...walked.value);
  }
  return { ok: true, value: urls };
}

// Walks public vehicles in [lower, upper) by keyset (id > last id), never by Range offset. The old read issued 50
// pages per 50,000-row chunk, each with OFFSET up to the chunk start, so one crawl held 7+ PostgREST backends for
// 25-58 s walking the vehicles index (a single offset of 600k alone exceeds 9 s). Every page starts at an index
// seek and costs about SITEMAP_PAGE rows.
async function walkPublicVehicles(env: RestEnv, lower: string, upper: string | null, cap: number): Promise<Read<SitemapUrl[]>> {
  const filter = `vehicles?is_public=eq.true&deleted_at=is.null&select=id,updated_at&order=id.asc${upper ? `&id=lt.${upper}` : ''}`;
  let cursor = `&id=gte.${lower}`;
  const urls: SitemapUrl[] = [];
  while (urls.length < cap) {
    const room = Math.min(SITEMAP_PAGE, cap - urls.length);
    const got = await restRange<VehicleRow>(env, `${filter}${cursor}`, 0, room - 1);
    if (got.ok === false) return got;
    let last: string | null = null;
    for (const row of got.value) {
      if (typeof row.id !== 'string' || !UUID_RE.test(row.id)) continue;
      last = row.id;
      urls.push({ loc: `${SITE}/vehicle/${row.id}`, lastmod: dayOf(typeof row.updated_at === 'string' ? row.updated_at : null) });
    }
    if (got.value.length < room || !last) break;
    cursor = `&id=gt.${last}`;
  }
  return { ok: true, value: urls };
}

export function yearCohortUrls(env: RestEnv, chunk: number): Promise<Read<SitemapUrl[]>> {
  return collectChunk<CohortRow, SitemapUrl>(env, YEAR_COHORTS, chunk, (row) => {
    const make = typeof row.canonical_make === 'string' ? row.canonical_make : '';
    const model = typeof row.canonical_model === 'string' ? row.canonical_model : '';
    const year = typeof row.year === 'number' ? row.year : Number(row.year);
    if (!make || !model || !Number.isInteger(year)) return null;
    return {
      loc: `${SITE}${cohortPath(make, model, year)}`,
      lastmod: dayOf(typeof row.updated_at === 'string' ? row.updated_at : null),
    };
  });
}

export async function allYearProfiles(env: RestEnv): Promise<Read<YearProfile[]>> {
  const rows: YearProfile[] = [];
  for (let offset = 0; ; offset += SITEMAP_PAGE) {
    const got = await restRange<CohortRow>(env, YEAR_COHORTS, offset, offset + SITEMAP_PAGE - 1);
    if (got.ok === false) return got;
    for (const row of got.value) {
      const parsed = parseYearProfile(row);
      if (parsed) rows.push(parsed);
    }
    if (got.value.length < SITEMAP_PAGE) break;
  }
  return { ok: true, value: rows };
}

export function directorySitemapUrls(rows: YearProfile[]): SitemapUrl[] {
  // Built here so the cohorts function does not import the Edge middleware graph.
  const locs: SitemapUrl[] = [{ loc: `${SITE}/cohort` }];
  const seenMake = new Set<string>();
  const seenModel = new Set<string>();
  const makeLast = new Map<string, string>();
  const modelLast = new Map<string, string>();
  for (const row of rows) {
    const makePath = `${SITE}${cohortMakePath(row.make)}`;
    const modelPath = `${SITE}${cohortModelPath(row.make, row.model)}`;
    if (row.updated_at) {
      const prevM = makeLast.get(makePath);
      if (!prevM || row.updated_at > prevM) makeLast.set(makePath, row.updated_at);
      const prevD = modelLast.get(modelPath);
      if (!prevD || row.updated_at > prevD) modelLast.set(modelPath, row.updated_at);
    }
    if (!seenMake.has(makePath)) {
      seenMake.add(makePath);
      locs.push({ loc: makePath, lastmod: makeLast.get(makePath) ?? null });
    }
    if (!seenModel.has(modelPath)) {
      seenModel.add(modelPath);
      locs.push({ loc: modelPath, lastmod: modelLast.get(modelPath) ?? null });
    }
  }
  return locs.map((u) => {
    if (u.loc === `${SITE}/cohort`) return u;
    const last = makeLast.get(u.loc) ?? modelLast.get(u.loc) ?? u.lastmod;
    return { loc: u.loc, lastmod: last ?? null };
  });
}

export function indexLocs(vehicleTotal: number, cohortTotal: number, today: string): SitemapUrl[] {
  const locs: SitemapUrl[] = [
    { loc: `${SITE}/sitemap-static.xml`, lastmod: today },
    { loc: `${SITE}/sitemap-work.xml`, lastmod: today },
  ];
  const vehicles = vehicleBucketCount(vehicleTotal);
  for (let i = 0; i < vehicles; i++) locs.push({ loc: `${SITE}/sitemap-vehicles/${i}.xml`, lastmod: today });
  const cohorts = chunkCount(cohortTotal);
  for (let i = 0; i < cohorts; i++) locs.push({ loc: `${SITE}/sitemap-cohorts/${i}.xml`, lastmod: today });
  return locs;
}

export function buildSitemapIndex(vehicleTotal: number, cohortTotal: number, today: string): string {
  return sitemapIndexXml(indexLocs(vehicleTotal, cohortTotal, today));
}

export function buildUrlset(urls: SitemapUrl[]): string {
  return sitemapXml(urls);
}

export function buildStaticSitemap(): string {
  return sitemapXml(STATIC_SITEMAP_URLS);
}

/** A valid sitemap document when live vehicle/cohort counts cannot be read: the static and work urlsets only. */
export function buildFallbackIndex(today: string): string {
  return buildSitemapIndex(0, 0, today);
}

/** Prefer the live index; if counts or env are missing, a valid index of static + work urlsets. Never empty, never an error payload. */
export function indexXmlOrFallback(
  vehicles: Read<number> | null,
  cohorts: Read<number> | null,
  today: string,
): { xml: string; fallback: boolean } {
  if (vehicles?.ok && cohorts?.ok) {
    return { xml: buildSitemapIndex(vehicles.value, cohorts.value, today), fallback: false };
  }
  return { xml: buildFallbackIndex(today), fallback: true };
}

export const INDEX_COUNT_BUDGET_MS = 25_000;

/** Resolve `null` if `promise` does not settle in `ms`, so the index can fall back before a platform timeout. */
export function withBudget<T>(promise: Promise<T>, ms: number = INDEX_COUNT_BUDGET_MS): Promise<T | null> {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(null), ms);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      () => {
        clearTimeout(timer);
        resolve(null);
      },
    );
  });
}

export function restEnvFromProcess(env: Record<string, string | undefined> = process.env): RestEnv | null {
  const url = (env.SUPABASE_URL || env.VITE_SUPABASE_URL || '').trim();
  // Service role lists reliably; the query still requires is_public and a null deleted_at.
  const key = (env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_PUBLISHABLE_KEY || env.VITE_SUPABASE_ANON_KEY || '').trim();
  if (!url || !key) return null;
  return { url, key };
}

export function encodeSitemap(
  xml: string,
  acceptEncoding: string | undefined,
  cacheControl: string = SITEMAP_CACHE,
): {
  body: Buffer | string;
  headers: Record<string, string>;
} {
  const headers: Record<string, string> = {
    'Content-Type': 'application/xml; charset=utf-8',
    'Cache-Control': cacheControl,
    'Access-Control-Allow-Origin': '*',
    Vary: 'Accept-Encoding',
  };
  const wantsGzip = (acceptEncoding || '').toLowerCase().includes('gzip');
  const large = Buffer.byteLength(xml, 'utf8') > 1_000_000;
  if (wantsGzip || large) {
    return { body: gzipSync(Buffer.from(xml, 'utf8')), headers: { ...headers, 'Content-Encoding': 'gzip' } };
  }
  return { body: xml, headers };
}
