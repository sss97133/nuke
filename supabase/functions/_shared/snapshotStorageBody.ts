/**
 * One reader for snapshot bodies kept in the listing-snapshots bucket.
 *
 * Bodies are stored either as plain UTF-8 text (the historical form) or gzip-compressed
 * (metadata.storage_encoding = 'gzip', path ending in .gz; eBay browse pages already do this,
 * and BaT lot pages from extract-bat-core 4.7.0 on). Every storage-body reader goes through
 * this helper so a compressed object reads back as the original page text and an
 * uncompressed object reads back unchanged.
 */

export function snapshotBodyIsGzip(
  path: string | null | undefined,
  metadata?: Record<string, unknown> | null,
  bytes?: Uint8Array | null,
): boolean {
  if (metadata && (metadata as any).storage_encoding === "gzip") return true;
  if (typeof path === "string" && /\.gz$/i.test(path)) return true;
  // Last resort when the caller has neither metadata nor a .gz suffix: the gzip magic bytes.
  if (bytes && bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) return true;
  return false;
}

export async function gunzipBytes(bytes: Uint8Array): Promise<Uint8Array> {
  const stream = new Blob([bytes as BlobPart]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

export async function gzipBytes(bytes: Uint8Array): Promise<Uint8Array> {
  const stream = new Blob([bytes as BlobPart]).stream().pipeThrough(new CompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

/** The stored bytes of a snapshot body, decompressed when the object is gzip. */
export async function decodeSnapshotStorageBytes(
  input: ArrayBuffer | Uint8Array | Blob,
  path?: string | null,
  metadata?: Record<string, unknown> | null,
): Promise<Uint8Array> {
  const bytes = input instanceof Blob
    ? new Uint8Array(await input.arrayBuffer())
    : input instanceof Uint8Array ? input : new Uint8Array(input);
  return snapshotBodyIsGzip(path, metadata, bytes) ? await gunzipBytes(bytes) : bytes;
}

/** The stored body of a snapshot as text, gunzipped when compressed. */
export async function decodeSnapshotStorageText(
  input: ArrayBuffer | Uint8Array | Blob,
  path?: string | null,
  metadata?: Record<string, unknown> | null,
): Promise<string> {
  return new TextDecoder("utf-8").decode(await decodeSnapshotStorageBytes(input, path, metadata));
}

/** Download a listing-snapshots object and return its body text (gunzipped when compressed), or null. */
export async function downloadSnapshotStorageText(
  supabase: any,
  path: string,
  metadata?: Record<string, unknown> | null,
  bucket = "listing-snapshots",
): Promise<string | null> {
  const { data, error } = await supabase.storage.from(bucket).download(path);
  if (error || !data) return null;
  return await decodeSnapshotStorageText(data, path, metadata);
}
