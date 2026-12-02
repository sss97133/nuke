import type { VercelRequest, VercelResponse } from '@vercel/node';
import {
  acceptEncodingHeader,
  buildStaticSitemap,
  countPublicVehicles,
  countYearCohorts,
  encodeSitemap,
  indexXmlOrFallback,
  restEnvFromProcess,
  SITEMAP_CACHE,
  SITEMAP_FALLBACK_CACHE,
  withBudget,
} from '../../src/lib/sitemaps.js';

// GET /sitemap.xml — sitemap index of static, work, vehicle, and cohort urlsets.
// Deployed from nuke_frontend/api/; identity rewrites in vercel.json keep these
// off the mailbox /api/:path+ catch-all.
// Vercel compiles these files with Node16 module resolution, so local imports
// must use an explicit .js extension (the .ts source is resolved at build).

export const config = { maxDuration: 30 };

function sendXml(res: VercelResponse, xml: string, acceptEncoding: unknown, fallback = false) {
  const encoded = encodeSitemap(xml, acceptEncodingHeader(acceptEncoding), fallback ? SITEMAP_FALLBACK_CACHE : SITEMAP_CACHE);
  res.status(200);
  for (const [k, v] of Object.entries(encoded.headers)) res.setHeader(k, v);
  return res.send(encoded.body);
}

export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'GET') return res.status(405).json({ error: 'Method not allowed' });

  const today = new Date().toISOString().slice(0, 10);
  try {
    const env = restEnvFromProcess();
    if (!env) return sendXml(res, indexXmlOrFallback(null, null, today).xml, req.headers['accept-encoding'], true);
    const counted = await withBudget(Promise.all([countPublicVehicles(env), countYearCohorts(env)]));
    if (!counted) return sendXml(res, indexXmlOrFallback(null, null, today).xml, req.headers['accept-encoding'], true);
    const [vehicles, cohorts] = counted;
    const { xml, fallback } = indexXmlOrFallback(vehicles, cohorts, today);
    return sendXml(res, xml, req.headers['accept-encoding'], fallback);
  } catch {
    // A valid static urlset, not a 500: crawlers must not see a failed sitemap.
    return sendXml(res, buildStaticSitemap(), req.headers['accept-encoding'], true);
  }
}
