import { expect, it } from 'vitest';
import { isPublicMarketSource } from './publicMarketSources';

it('keeps public venue species and drops owner_private', () => {
  expect(isPublicMarketSource({ species: 'timed_auction', name: 'Bring a Trailer', source: 'bat' })).toBe(true);
  expect(isPublicMarketSource({ species: 'private_seller', name: 'Sellers with one BaT lot', source: 'bat-sellers-1' })).toBe(true);
  expect(isPublicMarketSource({ species: 'media_forum_video', name: 'Rennlist Forums', source: 'rennlist' })).toBe(true);
  expect(isPublicMarketSource({ species: 'owner_private', name: 'iMessage', source: 'imessage' })).toBe(false);
  expect(isPublicMarketSource({ species: 'owner_private', name: 'Apple Photos / Photo', source: 'iphoto' })).toBe(false);
  expect(isPublicMarketSource({ species: 'owner_private', name: 'Claude Extension', source: 'claude-extension' })).toBe(false);
  expect(isPublicMarketSource({ species: 'owner_private', name: 'K5 Owner Email Provenance', source: 'k5-owner-email' })).toBe(false);
});

it('without species, keeps auction houses and drops known private capture names', () => {
  expect(isPublicMarketSource({ category: 'auction', name: 'Mecum Auctions', source: 'mecum' })).toBe(true);
  expect(isPublicMarketSource({ category: 'owner', name: 'iMessage', source: 'imessage' })).toBe(false);
  expect(isPublicMarketSource({ category: 'marketplace', name: 'iMessage', source: 'imessage' })).toBe(false);
  expect(isPublicMarketSource({ name: 'K5 Owner Email Provenance', source: 'k5-owner-email-provenance' })).toBe(false);
});
