// @vitest-environment jsdom
import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it } from 'vitest';
import { FeedStatsStrip, type FeedStatsStripProps } from './FeedStatsStrip';

const stats = {
  total_vehicles: 1243418, total_value: 92000000, for_sale_count: 15532, active_auctions: 18,
  avg_price: 13289, vehicles_added_today: 872, sales_count_today: 2, sales_volume_today: 40000,
  total_as_of: '2026-12-28T07:10:04Z',
};
const filteredStats = { count: 50, totalValue: 260000, forSaleCount: 48, liveCount: 3 };
function labels(props: FeedStatsStripProps) {
  const host = document.createElement('div');
  host.innerHTML = renderToStaticMarkup(<FeedStatsStrip {...props} />);
  return [...host.querySelectorAll('button')].map(b => b.textContent);
}
it('separates the page size from the dated public total after following a filter', () => {
  const rows = labels({ stats, filteredStats, hasActiveFilters: true });
  expect(rows).toContain('LOADED50');
  expect(rows).toContain('ALL RECORDS1,243,418 public records, as of 2026-12-28 07:10Z');
  expect(rows).toContain('LOADED FOR SALE48');
  expect(rows).toContain('LOADED LIVE3');
  expect(rows).toContain('TODAY · ALL+872');
  expect(rows.join('')).not.toContain('50 /');
});
it('keeps estimates labelled and a numerical coincidence does not switch the scope', () => {
  const rows = labels({ stats: { ...stats, total_vehicles: 50, total_is_estimate: true }, filteredStats, hasActiveFilters: true });
  expect(rows).toContain('LOADED50');
  expect(rows).toContain('ALL RECORDSabout 50 (estimate)');
  expect(rows).toContain('LOADED FOR SALE48');
});
it('does not invent zero loaded rows or sales before the feed responds', () => {
  const rows = labels({ stats, hasActiveFilters: true });
  expect(rows.join('')).not.toMatch(/LOADED|FOR SALE/);
  expect(rows.join('')).toContain('ALL RECORDS1,243,418');
});
