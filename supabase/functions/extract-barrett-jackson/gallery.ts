import { storedImageUrls } from "./imageUrl.ts";

type Lookup = (urls: string[], limit: number) => PromiseLike<{
  data: { image_url: string }[] | null;
  error: unknown;
}>;

// Bound the encoded PostgREST filter, including quotes and separators. A
// single unusually long URL keeps its original individual lookup.
function* groups(urls: string[]) {
  let batch: string[] = [], size = 0;
  for (const url of new Set(urls.filter(u => typeof u === "string").flatMap(storedImageUrls))) {
    const bytes = new URLSearchParams({ u: '"' + url + '"' }).toString().length + 3;
    if (bytes > 5800) continue;
    if (size + bytes > 5800) {
      yield batch;
      batch = [];
      size = 0;
    }
    batch.push(url);
    size += bytes;
  }
  if (batch.length) yield batch;
}

/** One vehicle per invocation. A grouped read proves presence only.
 * A missing or truncated answer never authorizes an insert. */
export async function saveGallery(
  images: string[], isNew: boolean, read: Lookup,
  append: (url: string, position: number) => Promise<void>,
  warn: (error: unknown) => void,
) {
  const urls = images.slice(0, 80);
  const known = new Set<string>();
  if (!isNew && urls.length > 1) {
    for (const group of groups(urls)) {
      try {
        const { data, error } = await read(group, 160);
        if (!error && Array.isArray(data)) {
          for (const row of data) known.add(row.image_url);
        }
      } catch { /* Individual checks below remain authoritative. */ }
    }
  }
  for (const [position, url] of urls.entries()) {
    try {
      const spellings = storedImageUrls(url);
      if (spellings.some(s => known.has(s))) continue;
      const { data, error } = await read(spellings, 1);
      if (error || !Array.isArray(data)) throw new Error("Image lookup unavailable");
      if (!data.length) {
        await append(url, position);
        known.add(url);
      }
    } catch (e) {
      warn(e);
    }
  }
}
