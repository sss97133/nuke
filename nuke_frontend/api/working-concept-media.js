import { createHash } from 'node:crypto';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const maxBytes = 16 * 1024 * 1024;
const pngHeader = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

// Use the precise private object selected by the current published revision.
// Re-read its eligibility after fetching and verifying bytes, before responding.
export default async function handler(req, res) {
  res.setHeader('Cache-Control', 'private, no-store, max-age=0');
  res.setHeader('Vercel-CDN-Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    return res.status(405).end();
  }
  const { vehicle_id: vehicle, revision_id: revision, role } = req.query;
  if (typeof vehicle !== 'string' || !uuid.test(vehicle) || typeof revision !== 'string' || !uuid.test(revision) ||
      !['exterior', 'diagram', 'booklet'].includes(role)) return res.status(400).end();

  const host = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
  const key = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!host || !key) return res.status(503).end();
  const serviceHeaders = { apikey: key };
  if (!key.startsWith('sb_secret_')) serviceHeaders.Authorization = 'Bearer ' + key;
  const type = role === 'booklet' ? 'application/pdf' : 'image/png';
  const extension = role === 'booklet' ? 'pdf' : 'png';
  const signal = AbortSignal.timeout(15000);
  async function readSource() {
    const result = await fetch(host + '/rest/v1/rpc/vehicle_working_concept_media_sources', {
      method: 'POST', cache: 'no-store', redirect: 'error', signal,
      headers: { ...serviceHeaders, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_vehicle_id: vehicle, p_revision_id: revision }),
    });
    if (!result.ok) throw new Error('Media reader unavailable');
    return (await result.json()).find(row => row.role === role);
  }
  try {
    const source = await readSource();
    if (!source) return res.status(404).end();
    const path = source.object_name;
    const [owner] = typeof path === 'string' ? path.split('/') : [];
    if (!uuid.test(owner) || path !== owner + '/working-concepts/' + vehicle + '/' + revision + '/' + role + '.' + extension ||
        source.content_type !== type || !Number.isInteger(source.byte_count) || source.byte_count < 1 ||
        source.byte_count > maxBytes || !/^[0-9a-f]{64}$/.test(source.sha256)) return res.status(502).end();

    const blob = await fetch(host + '/storage/v1/object/authenticated/user-documents/' + path, {
      headers: serviceHeaders, cache: 'no-store', redirect: 'error', signal,
    });
    if (!blob.ok || !blob.body) return res.status(blob.status === 404 ? 404 : 502).end();
    const received = [];
    let size = 0;
    const hash = createHash('sha256');
    for await (const chunk of blob.body) {
      size += chunk.byteLength;
      if (size > source.byte_count) return res.status(502).end();
      hash.update(chunk);
      received.push(chunk);
    }
    if (size !== source.byte_count || hash.digest('hex') !== source.sha256) return res.status(502).end();
    const bytes = Buffer.concat(received, size);
    const signature = role === 'booklet' ? Buffer.from('%PDF-') : pngHeader;
    if (!bytes.subarray(0, signature.length).equals(signature)) return res.status(502).end();
    const current = await readSource();
    if (!current || current.sha256 !== source.sha256 || current.object_name !== path) return res.status(404).end();

    res.setHeader('Content-Type', type);
    res.setHeader('Content-Security-Policy', "sandbox; default-src 'none'");
    if (role === 'booklet') res.setHeader('Content-Disposition', 'attachment; filename="working-concept-booklet.pdf"');
    res.status(200);
    // Vercel supports streaming responses above the buffered payload limit.
    await pipeline(Readable.from(received), res);
  } catch {
    if (!res.headersSent) return res.status(503).end();
    res.destroy();
  }
}
