import { describe, expect, it } from 'vitest';
import { combineShareMovers, paceFactor, type ShareMovers } from './FamilyMovers';
import { relativeMove } from './mapScale';

const movers = (bat: number, porsche: number): ShareMovers => ({
  as_of: null, min_sales: 1, families: 0, eligible: 0, significant: 0,
  bat: { sold_12m: bat, sold_prior_12m: 0, usd_12m: 0, usd_prior_12m: 0 },
  brand_moves: { Porsche: { sold_12m: porsche, sold_prior_12m: 0, usd_12m: 0, usd_prior_12m: 0 } },
  gaining: [], losing: [],
});

describe('custom base is read at its pace', () => {
  it('scales 5 years to one week', () => {
    expect(paceFactor('1w', '5y')).toBeCloseTo(7 / 1825);
    expect(paceFactor('1y', '1y')).toBe(1);
  });

  it('1W against 5Y does not read every make as -100% (owner screenshot 2026-12-10: Porsche 23,519 -> 63)', () => {
    const combined = combineShareMovers(movers(840, 63), movers(235_397, 23_519), '1w', '5y');
    const p = combined.brand_moves!.Porsche;
    expect(p.sold_prior_12m).toBe(Math.round(23_519 * 7 / 1825)); // 90 a week at the 5-year pace
    const move = relativeMove({ count: p.sold_12m + p.sold_prior_12m, sold_12m: p.sold_12m, sold_prior_12m: p.sold_prior_12m }, null, false, 2);
    expect(move.kind).toBe('move');
    if (move.kind === 'move') expect(move.raw).toBeGreaterThan(-0.5);
    expect(combined.bat.sold_prior_12m).toBe(235_397); // raw: the relativity strip paces it
  });
});
