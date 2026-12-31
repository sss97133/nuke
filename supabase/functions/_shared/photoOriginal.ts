// The photo as it was taken, from its stored file.
//
// derive-image-exif (mode "place") blanks the bytes that name where a photo was taken and keeps them for its owner in
// photo_file_place_cuts (20261231142300). A check that holds a stored file against vehicle_images.file_hash, which stays the
// original's, gets the original here: in memory, never written.

import { projectSecretKey } from "./supabaseKeys.ts";

/** One blanked run of bytes, as the record holds it. */
export interface KeptCut { at: number; was: string }
export interface KeptFile { original_sha256: string; cuts: KeptCut[] }

/** Puts the old bytes back, on `b` itself. */
export function putKeptBack(b: Uint8Array, cuts: KeptCut[]) {
  for (const c of cuts) b.set(Uint8Array.from(atob(c.was), (ch) => ch.charCodeAt(0)), c.at);
}

async function keptFile(cleanSha256: string): Promise<KeptFile | null> {
  const url = Deno.env.get("SUPABASE_URL"), key = projectSecretKey();
  if (!url || !key) return null;
  const res = await fetch(`${url}/rest/v1/photo_file_place_cuts?select=original_sha256,cuts&clean_sha256=eq.${cleanSha256}&limit=1`,
    { headers: { apikey: key, Authorization: `Bearer ${key}` } });
  if (!res.ok) { await res.body?.cancel(); return null; }
  return (await res.json())[0] ?? null;
}

/** The original's bytes, or null when the record does not lead from this stored file to that original. The caller hashes them. */
export async function originalOf(
  stored: Uint8Array, storedSha256: string, originalSha256: string, kept: (cleanSha256: string) => Promise<KeptFile | null> = keptFile,
): Promise<Uint8Array | null> {
  const b = stored.slice();
  let sha = storedSha256;
  for (let step = 0; step < 8 && sha !== originalSha256; step++) {
    const k = await kept(sha);
    if (!k) return null;
    putKeptBack(b, k.cuts);
    sha = k.original_sha256;
  }
  return sha === originalSha256 ? b : null;
}
