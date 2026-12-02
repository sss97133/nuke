/** Public market venue species a signed-out visitor may see. Same allowlist as WEB-04's Sources board. */
export const PUBLIC_MARKET_SPECIES = [
  'timed_auction', 'block_house', 'dealer', 'classifieds', 'auth_walled_marketplace',
  'aggregator', 'private_seller', 'media_forum_video',
] as const;

const PUBLIC_MARKET_SPECIES_SET = new Set<string>(PUBLIC_MARKET_SPECIES);

const PUBLIC_MARKET_CATEGORIES = new Set(['auction', 'marketplace', 'dealer', 'seller_cohort']);

/** Known private capture-channel names and slugs, used only when a row has no species. */
const PRIVATE_SOURCE_KEYS = new Set([
  'imessage', 'applephotos', 'applephotosphoto', 'iphoto', 'claudeextension',
  'k5owneremailprovenance', 'ownerinput', 'ownersprivatedata', 'manualuserupload',
  'userinput', 'emailorderreceipt', 'emailreceipt', 'desktoparchive', 'ownerprivate',
]);

const normKey = (s: string) => s.toLowerCase().replace(/[^a-z0-9]/g, '');

export function isPublicMarketSource(row: {
  species?: string | null;
  category?: string | null;
  source?: string | null;
  name?: string | null;
}): boolean {
  if (row.species) return PUBLIC_MARKET_SPECIES_SET.has(row.species);
  const sourceKey = row.source ? normKey(row.source) : '';
  const nameKey = row.name ? normKey(row.name) : '';
  if ((sourceKey && PRIVATE_SOURCE_KEYS.has(sourceKey)) || (nameKey && PRIVATE_SOURCE_KEYS.has(nameKey))) {
    return false;
  }
  return !!row.category && PUBLIC_MARKET_CATEGORIES.has(row.category);
}
