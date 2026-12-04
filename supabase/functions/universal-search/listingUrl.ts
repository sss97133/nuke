// listingUrl.ts — the listing-URL forms a pasted link can be stored under on vehicles.listing_url.
//
// public.canonical_listing_url (SQL) is the stored form: lower case, no query or fragment, https, no www,
// no trailing slash. A pasted link is tried as typed, without its trailing slash, and in that canonical form,
// so a listing Nuke already holds resolves to its vehicle instead of being sent to extraction.

export function canonicalListingUrl(raw: string): string | null {
  let u = raw.trim();
  if (!u) return null;
  if (!/^https?:\/\//i.test(u)) u = 'https://' + u.replace(/^\/+/, '');
  u = u.split('#')[0].split('?')[0].toLowerCase();
  u = u.replace(/^https?:\/\/(www\.)?/, 'https://').replace(/\/+$/, '');
  return u === 'https:' || u === 'https://' ? null : u;
}

export function listingUrlKeys(raw: string): string[] {
  const typed = raw.trim();
  if (!typed) return [];
  const keys = [typed, typed.replace(/\/+$/, ''), canonicalListingUrl(typed)];
  return [...new Set(keys.filter((k): k is string => !!k))];
}
