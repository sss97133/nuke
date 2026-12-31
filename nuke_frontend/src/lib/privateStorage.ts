import { supabase } from './supabase';

// Files in the private document buckets open through a short-lived signed URL. A stored public URL to them stops
// working once the buckets are private (deal-documents and user-documents, 2026-10-15); signing needs the viewer's
// storage policy (the file's owner, or an active admin). Any other URL, or a failed signing, passes through unchanged.
export const PRIVATE_DOCUMENT_BUCKETS = ['deal-documents', 'user-documents'] as const;
const STORAGE_URL_RE = /\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/?#]+)\/([^?#]+)/;

export function privateStoragePath(url: string): { bucket: string; path: string } | null {
  const m = url.match(STORAGE_URL_RE);
  if (!m || !(PRIVATE_DOCUMENT_BUCKETS as readonly string[]).includes(m[1])) return null;
  return { bucket: m[1], path: decodeURIComponent(m[2]) };
}

type PageSize = { width: number; height: number; resize: 'contain'; quality: number };

async function signed({ bucket, path }: { bucket: string; path: string }, ttlSeconds: number, transform?: PageSize): Promise<string | null> {
  try {
    const { data, error } = await supabase.storage.from(bucket).createSignedUrl(path, ttlSeconds, transform ? { transform } : undefined);
    return (!error && data?.signedUrl) || null;
  } catch {
    return null;
  }
}

export async function signPrivateStorageUrl(url: string, ttlSeconds = 3600, transform?: PageSize): Promise<string> {
  const target = privateStoragePath(url);
  return (target && await signed(target, ttlSeconds, transform)) || url;
}

/** Opens a file of a private bucket in its own tab; false when the store refuses this viewer. The tab opens within the click, before
 *  the address is signed, because a browser stops one that opens later. */
export async function openPrivatePaper(target: { bucket: string; path: string }): Promise<boolean> {
  const tab = window.open('about:blank', '_blank');
  if (tab) tab.opener = null;
  const address = await signed(target, 600);
  if (!address) { tab?.close(); return false; }
  if (tab) tab.location.replace(address); else window.location.assign(address);
  return true;
}
