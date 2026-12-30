import { describe, expect, it, vi } from 'vitest';
vi.mock('../lib/supabase', () => ({ supabase: {} }));
import { makeSalesCaption, familyCoverage, familyNamesShown, legendFor, mapCaptionShort, ledgerViewsClock, ledgerViewsStamp, mapCaption, mapLegend, SALES_CHART_LEGEND, windowBridge } from './HomePage';

describe('the ledger map legend clock', () => {
  it('says how long ago the views were refreshed, and keeps the exact time for the title', () => {
    const now = Date.parse('2026-10-15T02:10:00Z');
    expect(ledgerViewsClock('2026-10-14T09:10:41.123+00:00', now)).toBe(' · updated 16 h ago');
    expect(ledgerViewsClock('2026-10-15T02:05:00Z', now)).toBe(' · updated 5 min ago');
    expect(ledgerViewsClock('2026-10-12T02:00:00Z', now)).toBe(' · updated 3 d ago');
    expect(ledgerViewsStamp('2026-10-14T09:10:41.123+00:00')).toBe('Views refreshed 2026-10-14 09:10 UTC');
    expect(ledgerViewsStamp(null)).toBeUndefined();
  });
  it('keeps the old wording without a recorded refresh', () => {
    expect(ledgerViewsClock(null)).toBe(' · as of the last refresh of the ledger’s views');
    expect(ledgerViewsClock('not a time')).toBe(' · as of the last refresh of the ledger’s views');
  });
});

describe('the ledger map legend measure', () => {
  it('says what a brand tile measures: dollars, the band, sell-through, the year that trades, the 12-month move', () => {
    const legend = mapLegend('brands');
    expect(legend).toContain('box size = dollars from confirmed sales');
    expect(legend).toContain('of offered sold = share of cars offered at auction that sold');
    expect(legend).toContain('12 mo = sales and dollars in the last 12 months against the 12 before, measured at auction houses held in full both years (today Bring a Trailer, Mecum and Bonhams)');
    expect(legend).toContain('prices not adjusted for inflation');
    expect(legend).not.toMatch(/nominal|area =/);
    expect(legend).toContain('gray: the measured houses hold under half the sales, or too few a year earlier');
    expect(legend).not.toMatch(/low–|’yy/);
    expect(legend).not.toMatch(/median/);
  });
  it('reads a family and a model name the way it reads a brand, and says what other models holds', () => {
    expect(mapLegend('models')).toBe(mapLegend('brands'));
    expect(mapLegend('families')).toContain('box size = dollars from confirmed sales');
    expect(mapLegend('families')).toContain('other models = names not yet keyed to a family, and families with under 3 sales');
    expect(mapLegend('brands')).not.toContain('other models');
  });
  it('says the area counts confirmed sales and the color is their median where the tiles carry no market measures', () => {
    for (const legend of [mapLegend('years'), mapLegend('families', false), mapLegend('brands', false)]) {
      expect(legend).toContain('box size = vehicles with a confirmed sale');
      expect(legend).toContain('color = their median sale price (gray: under 5 sales)');
      expect(legend).toContain('asks, bids and unknown outcomes are not counted');
      expect(legend).not.toMatch(/recorded|asking price/);
    }
    expect(mapLegend('vehicles')).toBe('box size = confirmed sale price · click a box to open the car');
  });
  it('puts the population and the date beside the count, from the refresh receipt', () => {
    const refresh = { refreshedAt: '2026-10-14T09:10:41+00:00', populations: { measure: 'confirmed_sale_v1', public_records: 633581, mapped_sales: 241919 } };
    const now = Date.parse('2026-10-15T02:10:00Z');
    expect(mapCaption('brands', 241000, refresh, now)).toBe('241,919 priced sales mapped · 633,581 public records, all time · updated 16 h ago');
    // 2026-12-03 receipt: mapped_sales counts priced sales in makes with 5+ sales; confirmed_sales is every confirmed
    // sale. The caption names the first for what it is and prints the second only because the receipt carries it.
    const dec = { refreshedAt: '2026-12-03T09:10:00Z', populations: { measure: 'confirmed_sale_v1', public_records: 1098873, mapped_sales: 348907, confirmed_sales: 446886 } };
    expect(mapCaption('brands', 340000, dec, Date.parse('2026-12-03T20:10:00Z'))).toBe('348,907 priced sales mapped of 446,886 confirmed sales · 1,098,873 public records, all time · updated 11 h ago');
    expect(mapCaptionShort('brands', 340000, dec)).toBe('348,907 priced sales mapped');
    expect(mapCaption('models', 27878, refresh, now)).toBe('27,878 vehicles with a confirmed sale, all time · updated 16 h ago');
    expect(mapCaption('vehicles', 37, refresh, now)).toBe('37 confirmed sales, all time · updated 16 h ago');
    expect(mapCaption('vehicles', 200, refresh, now)).toBe('largest 200 confirmed sales, all time · updated 16 h ago');
    // The reader's own cell (treemap_sales cell_count, cell_median): the list ends at 200 and drops repeats, the cell does neither.
    expect(mapCaption('vehicles', 197, refresh, now, '', { count: 937, median: 101200 })).toBe('937 confirmed sales, median $101K, largest 197 shown, all time · updated 16 h ago');
    expect(mapCaption('vehicles', 183, refresh, now, '', { count: 190, median: 30000 })).toBe('190 confirmed sales, median $30K, 183 shown, all time · updated 16 h ago');
    expect(mapCaption('vehicles', 3, refresh, now, '', { count: 3, median: null })).toBe('3 confirmed sales, all time · updated 16 h ago');
    expect(mapCaptionShort('vehicles', 197, refresh, { count: 937, median: 101200 })).toBe('937 sold · 197 shown');
    expect(mapCaptionShort('vehicles', 3, refresh, { count: 3, median: null })).toBe('3 sold');
    expect(mapCaptionShort('vehicles', 37, refresh)).toBe('37 shown');
  });
  it('names no population without a confirmed-sale receipt', () => {
    const old = { refreshedAt: '2026-10-14T05:04:00+00:00', populations: null };
    expect(mapCaption('brands', 386375, old, Date.parse('2026-10-15T02:10:00Z'))).toBe('386,375 vehicles with a confirmed sale, all time · updated 21 h ago');
    const other = { refreshedAt: null, populations: { measure: 'something_else', public_records: 1, mapped_sales: 1 } };
    expect(mapCaption('brands', 5, other)).toBe('5 vehicles with a confirmed sale, all time · as of the last refresh of the ledger\u2019s views');
  });
});

describe('how much of a brand the family level names', () => {
  it('gives the share of sales in named families and their number, with the clause before the clock', () => {
    const nodes = [
      { name: '911', count: 600, value: 1, familyKey: 'f1' }, { name: 'Boxster', count: 300, value: 1, familyKey: 'f2' },
      { name: 'Other models', count: 100, value: 1, familyKey: 'other' },
    ];
    expect(familyCoverage(nodes)).toBe(' · 90% in 2 model families');
    expect(familyCoverage([{ name: '911', count: 5, value: 1, familyKey: 'f1' }])).toBe(' · 100% in 1 model family');
    expect(familyCoverage([{ name: 'Other models', count: 5, value: 1, familyKey: 'other' }])).toBe(' · 0% in 0 model families');
    expect(familyCoverage([{ name: '911 Carrera', count: 5, value: 1 }])).toBe('');
    expect(familyCoverage(null)).toBe('');
    const refresh = { refreshedAt: '2026-10-14T09:10:00Z', populations: null };
    expect(mapCaption('families', 1000, refresh, Date.parse('2026-10-15T01:10:00Z'), familyCoverage(nodes)))
      .toBe('1,000 vehicles with a confirmed sale, all time · 90% in 2 model families · updated 16 h ago');
  });
});

describe('the bridge from the all-time count to the window', () => {
  it('gives the drilled brand\'s measured sales in the window and the one before, before the clock', () => {
    const lexus = { sold_12m: 628, sold_prior_12m: 408 };
    expect(windowBridge(lexus)).toBe(' · 628 sold in the last 12 months at the measured houses, 408 in the 12 before');
    expect(windowBridge(lexus, 'the last 30 days', 'the month before')).toBe(' · 628 sold in the last 30 days at the measured houses, 408 in the month before');
    expect(windowBridge({ sold_12m: null, sold_prior_12m: 3 })).toBe('');
    expect(windowBridge({ sold_12m: 0, sold_prior_12m: 0 })).toBe('');
    expect(windowBridge(undefined)).toBe('');
    const refresh = { refreshedAt: '2026-10-14T09:10:00Z', populations: null };
    expect(mapCaption('families', 2679, refresh, Date.parse('2026-10-15T01:10:00Z'), windowBridge(lexus)))
      .toBe('2,679 vehicles with a confirmed sale, all time · 628 sold in the last 12 months at the measured houses, 408 in the 12 before · updated 16 h ago');
  });
});

describe('what a family level shows', () => {
  it('says when it shows the largest names of a family', () => {
    expect(familyNamesShown(200, 1355)).toBe(' · largest 200 of 1,355 names');
    expect(familyNamesShown(49, 49)).toBe('');
    expect(familyNamesShown(0, 10)).toBe('');
    expect(familyNamesShown(200, undefined)).toBe('');
  });
});

describe('the caption on a phone', () => {
  it('keeps the count and drops the sentence', () => {
    const refresh = { refreshedAt: '2026-10-14T09:10:00Z', populations: { measure: 'confirmed_sale_v1', mapped_sales: 241959, public_records: 633678 } };
    expect(mapCaptionShort('brands', 5, refresh)).toBe('241,959 priced sales mapped');
    expect(mapCaptionShort('families', 27510, refresh)).toBe('27,510 sold, all time');
    expect(mapCaptionShort('vehicles', 200, refresh)).toBe('200 shown');
  });
});

describe('the legend under the map', () => {
  it('describes the sales chart when a family shows it, and the tiles otherwise', () => {
    expect(legendFor('models', true)).toBe(SALES_CHART_LEGEND);
    expect(SALES_CHART_LEGEND).toContain('one dot = one confirmed sale with a date');
    expect(SALES_CHART_LEGEND).not.toMatch(/area =|nominal|percentile/);
    expect(legendFor('models', false)).toBe(mapLegend('models'));
    expect(legendFor('brands', false, false)).toBe(mapLegend('brands', false));
  });
});

describe('the make drill counts priced sales and keeps the larger sold population distinct', () => {
  const refresh = { refreshedAt: '2026-01-02T03:00:00Z', populations: null };
  const now = Date.parse('2026-01-03T03:00:00Z');
  const families = [{ count: 8, sold_any: 12 }, { count: 2, sold_any: 3 }];

  it('uses the family read at both widths and preserves the wider caption', () => {
    expect(makeSalesCaption(families, 10, true, refresh, '', now)).toBe('10 priced sales');
    expect(makeSalesCaption(families, 10, false, refresh, ' · window', now))
      .toBe('10 priced sales of 15 marked sold, all time · window · updated 24 h ago');
  });

  it('keeps the posted amount count without inventing a sold total from incomplete evidence', () => {
    for (const sold_any of [null, undefined, -1, 1, 4.5, Number.MAX_SAFE_INTEGER]) {
      expect(makeSalesCaption([families[0], { count: 2, sold_any }], 10, false, refresh, '', now))
        .toBe('10 priced sales, all time · updated 24 h ago');
    }
    expect(makeSalesCaption([{ count: 0, sold_any: 6 }], 0, false, refresh, '', now))
      .toContain('0 priced sales of 6 marked sold');
  });

  it('does not borrow a denominator when the displayed group differs', () => {
    expect(makeSalesCaption(families, 8, false, refresh, '', now))
      .toBe('8 priced sales, all time · updated 24 h ago');
    expect(makeSalesCaption([{ count: 1.1, sold_any: 2 }, { count: 8.9, sold_any: 12 }], 10, false, refresh, '', now))
      .toBe('10 priced sales, all time · updated 24 h ago');
  });
});
