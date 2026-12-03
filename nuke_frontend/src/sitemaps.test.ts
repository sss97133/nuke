import { gunzipSync } from 'node:zlib';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { SITE, sitemapIndexXml, sitemapXml } from './lib/discoveryFace';
import {
  STATIC_SITEMAP_URLS,
  SITEMAP_CHUNK,
  buildSitemapIndex,
  buildStaticSitemap,
  buildUrlset,
  chunkCount,
  encodeSitemap,
  SITEMAP_CACHE,
  SITEMAP_FALLBACK_CACHE,
  indexLocs,
  indexXmlOrFallback,
  withBudget,
  parseChunkParam,
  parseContentRangeTotal,
  publicVehicleUrls,
  vehicleBucketCount,
} from './lib/sitemaps';
import { vi } from 'vitest';

const here = path.dirname(fileURLToPath(import.meta.url));

describe('sitemap helpers', () => {
  it('chunks at 50,000 URLs', () => {
    expect(SITEMAP_CHUNK).toBe(50_000);
    expect(chunkCount(0)).toBe(0);
    expect(chunkCount(1)).toBe(1);
    expect(chunkCount(50_000)).toBe(1);
    expect(chunkCount(50_001)).toBe(2);
    expect(chunkCount(879_876)).toBe(18);
  });

  it('parses chunk path parameters', () => {
    expect(parseChunkParam('0')).toBe(0);
    expect(parseChunkParam('17')).toBe(17);
    expect(parseChunkParam('00')).toBe(0);
    expect(parseChunkParam('-1')).toBeNull();
    expect(parseChunkParam('1.5')).toBeNull();
    expect(parseChunkParam('abc')).toBeNull();
    expect(parseChunkParam(undefined)).toBeNull();
  });

  it('reads a PostgREST Content-Range total', () => {
    expect(parseContentRangeTotal('0-0/879876')).toBe(879876);
    expect(parseContentRangeTotal('0-999/110')).toBe(110);
    expect(parseContentRangeTotal('0-0/*')).toBeNull();
    expect(parseContentRangeTotal(null)).toBeNull();
  });

  it('the static sitemap keeps prerendered public pages and drops the broken /api URL', () => {
    const locs = STATIC_SITEMAP_URLS.map((u) => u.loc);
    expect(locs).toContain(`${SITE}/`);
    expect(locs).toContain(`${SITE}/market`);
    expect(locs).toContain(`${SITE}/journal`);
    expect(locs).toContain(`${SITE}/cohort`);
    expect(locs).toContain(`${SITE}/valuation`);
    expect(locs).toContain(`${SITE}/mcp-advisor`);
    expect(locs).toContain(`${SITE}/use`);
    expect(locs).toContain(`${SITE}/use/dealers`);
    expect(locs).toContain(`${SITE}/use/shops`);
    expect(locs).toContain(`${SITE}/use/auction-houses`);
    expect(locs).toContain(`${SITE}/developers`);
    expect(locs).toContain(`${SITE}/about`);
    expect(locs).toContain(`${SITE}/methodology`);
    expect(locs).toContain(`${SITE}/grades`);
    expect(locs).toContain(`${SITE}/sources`);
    expect(locs).toContain(`${SITE}/api/docs`);
    expect(locs).toContain(`${SITE}/compare`);
    expect(locs).toContain(`${SITE}/compare/nuke-vs-hagerty`);
    expect(locs).toContain(`${SITE}/compare/nuke-vs-classic-com`);
    expect(locs).toContain(`${SITE}/compare/nuke-vs-bat-results`);
    expect(locs).toContain(`${SITE}/alternatives`);
    expect(locs).not.toContain(`${SITE}/api`);
    expect(locs).not.toContain(`${SITE}/search`);
    expect(locs).not.toContain(`${SITE}/market/dashboard`);
    const xml = buildStaticSitemap();
    expect(xml).toContain('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">');
    expect(xml).not.toContain('/api</loc>');
  });

  it('the index lists static, work, vehicle and cohort sitemaps', () => {
    const xml = buildSitemapIndex(879_876, 110, '2026-11-23');
    expect(xml.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n<sitemapindex ')).toBe(true);
    expect(xml).toContain(`${SITE}/sitemap-static.xml`);
    expect(xml).toContain(`${SITE}/sitemap-work.xml`);
    expect(xml).toContain(`${SITE}/sitemap-vehicles/0.xml`);
    expect(xml).toContain(`${SITE}/sitemap-vehicles/1.xml`);
    expect(xml).toContain(`${SITE}/sitemap-vehicles/63.xml`);
    expect(xml).not.toContain(`${SITE}/sitemap-vehicles/64.xml`);
    expect(xml).toContain(`${SITE}/sitemap-cohorts/0.xml`);
    expect(xml).not.toContain(`${SITE}/sitemap-cohorts/1.xml`);
    expect(indexLocs(0, 0, '2026-11-23').map((u) => u.loc)).toEqual([
      `${SITE}/sitemap-static.xml`,
      `${SITE}/sitemap-work.xml`,
    ]);
    expect(sitemapIndexXml([])).toContain('</sitemapindex>');
  });

  it('gzips a large urlset when the client accepts gzip', () => {
    const xml = buildUrlset(Array.from({ length: 3 }, (_, i) => ({ loc: `${SITE}/vehicle/${i}` })));
    const raw = encodeSitemap(xml, undefined);
    expect(typeof raw.body).toBe('string');
    const gz = encodeSitemap(xml, 'gzip, deflate');
    expect(Buffer.isBuffer(gz.body)).toBe(true);
    expect(gz.headers['Content-Encoding']).toBe('gzip');
    expect(gunzipSync(gz.body as Buffer).toString('utf8')).toBe(xml);
    expect(sitemapXml([])).toContain('<urlset');
  });

  it('uses a short cache on fallback so a stale 2-entry index is not kept for a day', () => {
    const live = encodeSitemap(buildStaticSitemap(), undefined, SITEMAP_CACHE);
    const fb = encodeSitemap(buildStaticSitemap(), undefined, SITEMAP_FALLBACK_CACHE);
    expect(live.headers['Cache-Control']).toContain('s-maxage=86400');
    expect(fb.headers['Cache-Control']).toContain('s-maxage=60');
    expect(fb.headers['Cache-Control']).not.toContain('s-maxage=86400');
  });
});

describe('robots.txt', () => {
  const robots = readFileSync(path.resolve(here, '../public/robots.txt'), 'utf8');

  it('points at the sitemap index and allows the public vehicle API and docs', () => {
    expect(robots).toContain('Sitemap: https://nuke.ag/sitemap.xml');
    expect(robots).not.toContain('sitemap-work.xml');
    expect(robots).toMatch(/Allow:\s+\/api\/docs/);
    expect(robots).toMatch(/Allow:\s+\/api\/v1\/vehicle\//);
    expect(robots).toMatch(/Allow:\s+\/llms\.txt/);
    expect(robots).toMatch(/Disallow:\s+\/api\//);
    expect(robots).toMatch(/Disallow:\s+\/admin\//);
  });

  it('keeps admin pages out of the static sitemap', () => {
    const locs = STATIC_SITEMAP_URLS.map((u) => u.loc);
    expect(locs.some((loc) => loc.includes('/admin'))).toBe(false);
  });

  it('does not prerender /admin routes in edge middleware', () => {
    const middleware = readFileSync(new URL('../middleware.ts', import.meta.url), 'utf8');
    const matcher = middleware.match(/export const config = \{[\s\S]*?matcher:\s*\[([\s\S]*?)\]/);
    expect(matcher).toBeTruthy();
    expect(matcher![1]).not.toMatch(/\/admin/);
  });

  it('explicitly allows major AI crawlers', () => {
    for (const bot of [
      'GPTBot', 'OAI-SearchBot', 'ChatGPT-User', 'PerplexityBot',
      'ClaudeBot', 'Claude-SearchBot', 'Google-Extended', 'Applebot',
    ]) {
      expect(robots).toContain(`User-agent: ${bot}`);
    }
    const gpt = robots.slice(robots.indexOf('User-agent: GPTBot'));
    expect(gpt).toMatch(/Allow:\s+\//);
    expect(gpt).toMatch(/Disallow:\s+\/api\//);
    expect(gpt).toMatch(/Allow:\s+\/api\/docs/);
  });
});

describe('index fallback', () => {
  it('returns the live index when both counts succeed', () => {
    const { xml, fallback } = indexXmlOrFallback(
      { ok: true, value: 50_001 },
      { ok: true, value: 110 },
      '2026-11-30',
    );
    expect(fallback).toBe(false);
    expect(xml).toContain('sitemap-vehicles/63.xml');
    expect(xml).toContain('sitemap-cohorts/0.xml');
    expect(xml).toContain('</sitemapindex>');
  });

  it('falls back to a valid index of static and work urlsets when a count is missing', () => {
    const missing = indexXmlOrFallback(null, null, '2026-11-30');
    const unread = indexXmlOrFallback({ ok: false, status: 503 }, { ok: true, value: 10 }, '2026-11-30');
    for (const got of [missing, unread]) {
      expect(got.fallback).toBe(true);
      expect(got.xml.startsWith('<?xml version="1.0" encoding="UTF-8"?>')).toBe(true);
      expect(got.xml).toContain('<sitemapindex ');
      expect(got.xml).toContain('https://nuke.ag/sitemap-static.xml');
      expect(got.xml).toContain('https://nuke.ag/sitemap-work.xml');
      expect(got.xml).not.toContain('sitemap-vehicles/');
      expect(got.xml).not.toContain('sitemap-cohorts/');
    }
  });
});

describe('withBudget', () => {
  it('returns the value when the promise settles in time', async () => {
    await expect(withBudget(Promise.resolve(7), 200)).resolves.toBe(7);
  });

  it('returns null when the promise exceeds the budget, so the index can fall back', async () => {
    await expect(withBudget(new Promise(() => undefined), 20)).resolves.toBeNull();
  });
});

describe('publicVehicleUrls', () => {
  const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  const sliceRow = (slice: number, n: number) => ({
    slice,
    ids: Array.from({ length: n }, (_, i) => `${slice.toString(16).padStart(2, '0')}000000-0000-4000-8000-${String(i).padStart(12, '0')}`),
    lastmods: Array.from({ length: n }, () => '2026-12-02'),
  });
  it('serves a bucket from its four stored slices in one read', async () => {
    const urls: string[] = [];
    vi.stubGlobal('fetch', async (url: string) => {
      urls.push(url);
      return { ok: true, status: 200, json: async () => [4, 5, 6, 7].map((s) => sliceRow(s, 3)) };
    });
    const got = await publicVehicleUrls({ url: 'http://x', key: 'k' } as never, 1);
    vi.unstubAllGlobals();
    expect(urls).toHaveLength(1);
    expect(urls[0]).toContain('vehicle_sitemap_slices?slice=gte.4&slice=lt.8');
    expect(got.ok && got.value).toHaveLength(12);
    expect(got.ok && got.value[0]).toEqual({ loc: 'https://nuke.ag/vehicle/04000000-0000-4000-8000-000000000000', lastmod: '2026-12-02' });
  });
  it('walks a slice the job has not built by id cursor with no offset', async () => {
    const calls: { url: string; range: string }[] = [];
    const all = Array.from({ length: 2_500 }, (_, i) => ({ id: uuid(i + 1), updated_at: '2026-12-01T00:00:00Z' }));
    vi.stubGlobal('fetch', async (url: string, init: { headers: Record<string, string> }) => {
      const range = init.headers.Range;
      calls.push({ url, range });
      if (url.includes('vehicle_sitemap_slices')) return { ok: true, status: 200, json: async () => [1, 2, 3].map((s) => sliceRow(s, 1)) };
      const [from, to] = range.split('-').map(Number);
      const m = /id=gt\.([0-9a-f-]+)/.exec(url);
      const rows = m ? all.filter((r) => r.id > m[1]) : all;
      return { ok: true, status: 200, json: async () => rows.slice(from, to + 1) };
    });
    const got = await publicVehicleUrls({ url: 'http://x', key: 'k' } as never, 0);
    vi.unstubAllGlobals();
    expect(got.ok && got.value).toHaveLength(2_503);
    const walk = calls.filter((c) => c.url.includes('/vehicles?'));
    expect(walk.map((c) => c.range)).toEqual(['0-999', '0-999', '0-999']);
    expect(walk[0].url).toContain('id=gte.00000000-0000-0000-0000-000000000000');
    expect(walk[0].url).toContain('id=lt.01000000-0000-0000-0000-000000000000');
    expect(walk[1].url).toContain(`id=gt.${uuid(1000)}`);
  });
  it('walks every slice when the stored read fails, and the last slice has no upper bound', async () => {
    expect(vehicleBucketCount(0)).toBe(0);
    expect(vehicleBucketCount(1)).toBe(64);
    const urls: string[] = [];
    vi.stubGlobal('fetch', async (url: string) => {
      urls.push(url);
      if (url.includes('vehicle_sitemap_slices')) return { ok: false, status: 404, json: async () => ({}) };
      return { ok: true, status: 200, json: async () => [] };
    });
    const got = await publicVehicleUrls({ url: 'http://x', key: 'k' } as never, 63);
    vi.unstubAllGlobals();
    expect(got.ok).toBe(true);
    const walk = urls.filter((u) => u.includes('/vehicles?'));
    expect(walk).toHaveLength(4);
    expect(walk[0]).toContain('id=gte.fc000000-');
    expect(walk[3]).toContain('id=gte.ff000000-');
    expect(walk[3]).not.toContain('id=lt.');
  });
});
