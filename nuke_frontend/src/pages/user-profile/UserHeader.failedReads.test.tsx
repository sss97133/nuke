import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const ctx = vi.hoisted(() => ({ value: {} as any }));
vi.mock('./UserProfileContext', () => ({ useUserProfile: () => ctx.value }));
import UserHeader from './UserHeader';
import UserReputationWidget from './UserReputationWidget';

const page = (reads_failed: string[] | undefined, stats: Record<string, number> = {}) => {
  ctx.value = {
    profile: { id: 'p1', username: 'member', verification_status: 'pending' }, isOwnProfile: false, isExternalIdentity: true,
    stats: { total_listings: 0, total_bids: 4, total_comments: 0, total_auction_wins: 0, ...stats },
    comprehensiveData: { listings: [], bids: [], comments: [], auction_wins: [], reads_failed },
  };
};
const also = (more: Record<string, unknown>) => Object.assign(ctx.value.comprehensiveData, more);
const scores = () => Object.fromEntries([...renderToStaticMarkup(<UserReputationWidget />)
  .matchAll(/score-row__label">([^<]+)<.*?score-row__value[^>]*>([^<]+)</g)].map(m => [m[1], m[2]]));

describe('a member page whose reads failed', () => {
  beforeEach(() => page([]));

  it('says so in the header, once, naming each list', () => {
    page(['listings']);
    expect(renderToStaticMarkup(<UserHeader />)).toContain('<p role="status" class="up-header__meta">Listing records could not load. Totals are unknown.</p>');
    page(['listings', 'auction_wins']);
    expect(renderToStaticMarkup(<UserHeader />)).toContain('Listing and auction-win records could not load.');
  });

  it('says nothing when every read worked', () => {
    for (const failed of [[], undefined]) { page(failed); expect(renderToStaticMarkup(<UserHeader />)).not.toContain('could not load'); }
  });

  it('says a slow read is loading, not zero, and leaves scores built on it unknown', () => {
    also({ reads_pending: ['comments'] });
    expect(renderToStaticMarkup(<UserHeader />)).toContain('COMMENTS</span>LOADING');
    expect(scores()).toMatchObject({ Contributions: '--', 'Auction Success': '0' });
  });

  it("names the member's own house and marks a list cut at the page limit", () => {
    page([], { total_listings: 100, total_comments: 100 });
    also({ platform: 'cars_and_bids', reads_capped: ['listings'] });
    const html = renderToStaticMarkup(<UserHeader />);
    expect(html).toContain('CARS &amp; BIDS LISTING RECORDS</span>100+<');
    expect(html).toContain('COMMENTS</span>100<');
    expect(html).not.toMatch(/bat /i);
  });

  it('gives no success rate when wins outnumber captured bids', () => {
    page([], { total_auction_wins: 9 });
    expect(scores()).toMatchObject({ 'Auction Success': '--' });
  });

  it('leaves a score built on a failed read unknown', () => {
    expect(scores()).toMatchObject({ 'Auction Success': '0', Contributions: '4' });
    page(['listings', 'auction_wins']);
    expect(scores()).toMatchObject({ 'Auction Success': '--', Contributions: '--' });
    expect(renderToStaticMarkup(<UserReputationWidget />)).not.toContain('data-auction-success-rate');
  });
});
