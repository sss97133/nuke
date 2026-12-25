import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it } from 'vitest';
import { FailedReads } from './UserHeader';

describe('FailedReads', () => {
  it('says which records could not load', () => {
    expect(renderToStaticMarkup(<FailedReads failed={['listings']} />))
      .toBe('<p role="status" class="up-header__meta">Listing records could not load. Totals are unknown.</p>');
    expect(renderToStaticMarkup(<FailedReads failed={['listings', 'auction_wins']} />))
      .toContain('Listing and auction-win records could not load.');
  });
  it('shows nothing when every read worked', () => {
    expect(renderToStaticMarkup(<FailedReads failed={[]} />)).toBe('');
    expect(renderToStaticMarkup(<FailedReads />)).toBe('');
  });
});
