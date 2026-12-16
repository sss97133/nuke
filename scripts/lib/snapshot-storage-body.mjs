// Matching reader for scripts: snapshot bodies in the listing-snapshots bucket.
// Plain UTF-8 objects are returned unchanged; gzip objects (metadata.storage_encoding = 'gzip',
// path ending in .gz, or gzip magic bytes) are gunzipped. Mirrors
// supabase/functions/_shared/snapshotStorageBody.ts.
import { gunzipSync } from 'node:zlib';

export function snapshotBodyIsGzip(path, metadata, bytes) {
  if (metadata && metadata.storage_encoding === 'gzip') return true;
  if (typeof path === 'string' && /\.gz$/i.test(path)) return true;
  if (bytes && bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) return true;
  return false;
}

export function decodeSnapshotStorageBuffer(buf, path, metadata) {
  const bytes = Buffer.isBuffer(buf) ? buf : Buffer.from(buf);
  return snapshotBodyIsGzip(path, metadata, bytes) ? gunzipSync(bytes) : bytes;
}

export function decodeSnapshotStorageText(buf, path, metadata) {
  return decodeSnapshotStorageBuffer(buf, path, metadata).toString('utf8');
}

/** Body text of a fetch() Response from Storage, gunzipped when compressed. */
export async function snapshotResponseText(res, path, metadata) {
  return decodeSnapshotStorageText(Buffer.from(await res.arrayBuffer()), path, metadata);
}

/** Body text of a Blob downloaded through supabase-js storage, gunzipped when compressed. */
export async function snapshotBlobText(blob, path, metadata) {
  return decodeSnapshotStorageText(Buffer.from(await blob.arrayBuffer()), path, metadata);
}
