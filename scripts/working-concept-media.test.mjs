import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { once } from 'node:events';
import test from 'node:test';
import handler from '../nuke_frontend/api/working-concept-media.js';

test('the concept byte route serves verified published files and rechecks their visibility', async t => {
  const vehicle = '10000000-0000-4000-8000-000000000001';
  const revision = '20000000-0000-4000-8000-000000000002';
  const owner = '30000000-0000-4000-8000-000000000003';
  const pdf = Buffer.alloc(5 * 1024 * 1024);
  pdf.write('%PDF-1.7');
  const source = { role: 'booklet', object_name: owner + '/working-concepts/' + vehicle + '/' + revision + '/booklet.pdf',
    sha256: createHash('sha256').update(pdf).digest('hex'), byte_count: pdf.length, content_type: 'application/pdf' };
  let reads = 0, downloads = 0, nextSources, nextBytes;
  async function listen(callback) {
    const server = createServer(callback);
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(() => server.close());
    return 'http://127.0.0.1:' + server.address().port;
  }
  const upstream = await listen(async (req, res) => {
    assert.equal(req.headers.apikey, 'test-server-key');
    if (req.url === '/rest/v1/rpc/vehicle_working_concept_media_sources') {
      reads++;
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      assert.deepEqual(JSON.parse(Buffer.concat(chunks)), { p_vehicle_id: vehicle, p_revision_id: revision });
      res.end(JSON.stringify(nextSources(reads)));
    } else {
      downloads++;
      assert.equal(req.url, '/storage/v1/object/authenticated/user-documents/' + source.object_name);
      res.end(nextBytes);
    }
  });
  const service = await listen((req, res) => {
    req.query = Object.fromEntries(new URL(req.url, 'http://localhost').searchParams);
    res.status = code => { res.statusCode = code; return res; };
    void handler(req, res);
  });
  const oldUrl = process.env.SUPABASE_URL, oldKey = process.env.SUPABASE_SECRET_KEY;
  process.env.SUPABASE_URL = upstream;
  process.env.SUPABASE_SECRET_KEY = 'test-server-key';
  t.after(() => {
    for (const [name, previous] of [['SUPABASE_URL', oldUrl], ['SUPABASE_SECRET_KEY', oldKey]]) {
      if (previous === undefined) delete process.env[name];
      else process.env[name] = previous;
    }
  });
  async function get(sources, bytes = pdf) {
    reads = 0; downloads = 0; nextSources = sources; nextBytes = bytes;
    return fetch(service + '?vehicle_id=' + vehicle + '&revision_id=' + revision + '&role=booklet');
  }
  const ok = await get(() => [source]);
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('content-type'), 'application/pdf');
  assert.match(ok.headers.get('cache-control'), /no-store/);
  assert.match(ok.headers.get('content-disposition'), /attachment/);
  assert.deepEqual(Buffer.from(await ok.arrayBuffer()), pdf);
  assert.equal(reads, 2);
  assert.equal(downloads, 1);

  assert.equal((await get(() => [])).status, 404); assert.equal(downloads, 0);
  assert.equal((await get(i => i === 1 ? [source] : [])).status, 404);
  assert.equal((await get(() => [{ ...source, object_name: owner + '/private-file.pdf' }])).status, 502);
  assert.equal(downloads, 0);
  assert.equal((await get(() => [{ ...source, sha256: 'a'.repeat(64) }])).status, 502);
  assert.equal((await get(() => [source], Buffer.from('short'))).status, 502);
  const html = Buffer.from('<html></html>');
  assert.equal((await get(() => [{ ...source, byte_count: html.length, sha256: createHash('sha256').update(html).digest('hex') }], html)).status, 502);
});
