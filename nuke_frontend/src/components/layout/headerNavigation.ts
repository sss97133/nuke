const market = { label: 'Market', to: '/?tab=market' };
const feed = { label: 'Feed', to: '/?tab=feed' };
const garage = { label: 'Garage', to: '/?tab=garage' };
export const MORE_LINKS = [
  { label: 'Journal', to: '/journal' },
  { label: 'Stacks', to: '/stacks' },
];
export const NAV_LINKS = [market, feed, { label: 'Search', to: '/search' }, garage, ...MORE_LINKS];
export const DISCOVERY_LINKS = [{ label: 'Discover', to: '/' }, market, { label: 'Map', to: '/map' }, feed, garage];
// Signed-in only: the work console (signature queue and the viewer's jobs).
export const SIGNED_IN_NAV_LINKS = [{ label: 'Work', to: '/work' }, { label: 'Messages', to: '/messages' }];
