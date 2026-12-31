import test from 'node:test';
import assert from 'node:assert/strict';
import { gzipSync } from 'node:zlib';
import { decodeSnapshotStorageText, snapshotResponseText, snapshotBlobText } from './snapshot-storage-body.mjs';

const page = '<!doctype html>\n<html><body>' + 'Bring a Trailer lot '.repeat(500) + '</body></html>';

test('uncompressed bodies read back unchanged', () => {
  assert.equal(decodeSnapshotStorageText(Buffer.from(page), 'bat/2026/02/01/a.html'), page);
});

test('gzip bodies are gunzipped by suffix, metadata or magic bytes', () => {
  const gz = gzipSync(Buffer.from(page));
  assert.equal(decodeSnapshotStorageText(gz, 'bat/lot-pages/a.html.gz'), page);
  assert.equal(decodeSnapshotStorageText(gz, 'x.json', { storage_encoding: 'gzip' }), page);
  assert.equal(decodeSnapshotStorageText(gz, 'x.html'), page);
});

test('fetch responses and blobs decode the same way', async () => {
  const gz = gzipSync(Buffer.from(page));
  assert.equal(await snapshotResponseText(new Response(gz), 'bat/lot-pages/a.html.gz'), page);
  assert.equal(await snapshotBlobText(new Blob([Buffer.from(page)]), 'bat/lot-pages/a.html'), page);
});
