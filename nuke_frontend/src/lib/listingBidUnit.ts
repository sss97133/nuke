// A vehicle can reappear with another listing currency. Use only its current public URL.
// XXX keeps an unspecified unit out of dollar totals and price estimates.
export function listingBidUnit(units: unknown, listing: unknown): string {
  if (typeof listing !== 'string' || units == null || typeof units !== 'object' || Array.isArray(units)) return 'XXX';
  const key = listing.replace(/\/+$/, '');
  if (!key || !Object.prototype.hasOwnProperty.call(units, key)) return 'XXX';
  const code = (units as Record<string, unknown>)[key];
  return typeof code === 'string' && /^[A-Z]{3}$/.test(code) ? code : 'XXX';
}
