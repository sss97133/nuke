import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import { expect, it, vi } from 'vitest';
import MarketDay from './MarketDay';
import { decodeMarketDay } from './useMarketDay';

const fixture = vi.hoisted(() => ({ day: null as unknown }));
vi.mock('./useMarketDay', async (load) => ({ ...(await load<typeof import('./useMarketDay')>()), useMarketDay: () => ({ data: fixture.day }) }));
vi.mock('./useMarketPulse', async (load) => ({ ...(await load<typeof import('./useMarketPulse')>()), useMarketPulse: () => ({ data: null }) }));

function page(change: Record<string, unknown>): string {
  fixture.day = decodeMarketDay({ day: '2026-12-31', as_of: '2026-12-31T18:12:00Z', state: 'early', met: 1, unmet: 2, upcoming: 3, upcoming_no_reserve: 4,
    no_reserve_sold: 0, houses: [], days: [['2026-12-30', 43, 39, 'down_slight']], lots: [['2026-12-31T18:09:35Z', 'u'], ['2026-12-31T18:19:00Z', 'o']], ...change });
  return renderToStaticMarkup(<MemoryRouter><MarketDay /></MemoryRouter>);
}
const word = (html: string) => /market-day__word">([^<]*)</.exec(html)?.[1];

it('leads with the last finished day and today\'s count until today has a verdict', () => {
  const html = page({});
  expect(word(html)).toBe('Red.');
  expect(html).toContain('Last finished day');
  expect(html).toContain('Today so far: 1 of 3 lots with a reserve sold, 7 open.');
});

it('leads with today once it has a verdict', () => {
  const html = page({ state: 'up' });
  expect(word(html)).toBe('Green.');
  expect(html).toContain('1 of 3 lots with a reserve sold.');
  expect(html).not.toContain('Last finished day');
});

it('says what is open when there is no finished day to show', () => {
  expect(word(page({ days: [] }))).toBe('7 open now.');
});
