// URL ownership and hash comparability are separate. A stored import can
// retain its BaT source_url while file_hash describes the original bytes.
// Only this extractor's external links use the text-decoded download hash.
type GalleryRow = {
  source?: string | null;
  is_external?: boolean | null;
  image_url?: string | null;
  storage_path?: string | null;
  is_duplicate?: boolean | null;
  file_hash?: string | null;
};

export function indexBatGallery<T extends GalleryRow>(rows: T[], keyFromRow: (row: T) => string) {
  const byKey = new Map<string, T>();
  const existingFileHashes = new Set<string>();
  for (const row of rows) {
    const key = keyFromRow(row);
    if (!key) continue;

    // A held copy prevents reinsertion. A live row wins provenance updates.
    if (!byKey.has(key) || (byKey.get(key)?.is_duplicate && !row.is_duplicate)) byKey.set(key, row);

    const hash = row.file_hash?.trim();
    if (hash && /^[a-f0-9]{64}$/i.test(hash) &&
        row.source === "bat_import" && row.is_external === true && !row.storage_path &&
        /^https?:\/\/(?:[a-z0-9-]+\.)*bringatrailer\.com\/wp-content\/uploads\//i.test(row.image_url ?? "")) {
      existingFileHashes.add(hash.toLowerCase());
    }
  }
  return { byKey, existingFileHashes };
}
