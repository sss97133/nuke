import type { VercelRequest, VercelResponse } from '@vercel/node';
import { discoveryRequests, publicBoard, type Pool } from '../src/lib/discoveryBoard.js';

// Overlapping misses for the same anonymous projection in one worker
// share the upstream read. Never retain a completed result or an error.
const reading = new Map<Pool, Promise<ReturnType<typeof publicBoard>>>();

async function loadBoard(pool: Pool, host: string, key: string) {
  const { rpc, body } = discoveryRequests[pool];
  const read = await fetch(host + '/rest/v1/rpc/' + rpc, {
    method: 'POST', headers: { apikey: key, 'Content-Type': 'application/json' },
    body: JSON.stringify(body), signal: AbortSignal.timeout(12_000), redirect: 'error',
  });
  if (!read.ok) throw Error('HTTP ' + read.status);
  return publicBoard(pool, await read.json(), Date.now());
}

// Fixed public reads for the whole site. No viewer headers, locations,
// observations, history, notes or arbitrary RPC parameters pass through.
export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    return res.status(405).end();
  }
  const { pool } = req.query;
  if ((pool !== 'auctions' && pool !== 'classifieds' && pool !== 'projects' && pool !== 'offers' && pool !== 'leads') ||
      Object.keys(req.query).length !== 1) {
    return res.status(400).end();
  }
  const host = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
  const key = process.env.SUPABASE_PUBLISHABLE_KEY || process.env.VITE_SUPABASE_ANON_KEY;
  if (!host || !key) return res.status(503).end();

  try {
    let active = reading.get(pool);
    if (!active) {
      active = loadBoard(pool, host, key).finally(() => reading.delete(pool));
      reading.set(pool, active);
    }
    const data = await active;
    // On an upstream interruption the CDN can keep a recent successful
    // read. It keeps its original clock. The client still expires each
    // offer, its price sample and the auction board against wall time.
    res.setHeader('Cache-Control', pool === 'projects' || pool === 'leads'
      ? 'public, max-age=0, s-maxage=600, stale-while-revalidate=180, stale-if-error=600'
      : 'public, max-age=0, s-maxage=90, stale-while-revalidate=60, stale-if-error=1200');
    return res.status(200).json(data);
  } catch (error) {
    console.error('Discovery read failed', pool, error instanceof Error ? error.name : 'unknown');
    return res.status(502).end();
  }
}
