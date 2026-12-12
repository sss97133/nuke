import { describe, expect, it } from 'vitest';
import { batBaseline, calloutFloor, callouts, fitName, gateMinForHorizon, housesPhrase, measuredHouses, moveFill, moveText, moveTextShort, pct, relativeMove, tileClass, tileName, DEFAULT_MEASURED_HOUSES } from './mapScale';

const brands = [
  { count: 28_480, dated: 20_000, sold_12m: 4_506, sold_prior_12m: 3_817 },
  { count: 30_811, dated: 20_000, sold_12m: 2_000, sold_prior_12m: 2_400 },
  { count: 500, dated: 400, sold_12m: 7, sold_prior_12m: 30 },
  { count: 2_000, dated: 100, sold_12m: 90, sold_prior_12m: 80 },
  { count: 100 },
];
const width = (t: string) => t.length * 0.7;

describe('the map baseline', () => {
  it('is BaT over the brands that carry both years', () => {
    const b = batBaseline(brands)!;
    expect(b.sold).toBe(4_506 + 2_000 + 7 + 90);
    expect(b.prior).toBe(3_817 + 2_400 + 30 + 80);
    expect(b.move).toBeCloseTo(b.sold / b.prior - 1, 9);
  });
  it('is unknown with nothing a year earlier', () => {
    expect(batBaseline([{ count: 1, sold_12m: 5, sold_prior_12m: 0 }])).toBeNull();
    expect(batBaseline(null)).toBeNull();
  });
});

describe('a tile’s move', () => {
  const base = { sold: 100, prior: 80, move: 0.25 };
  it('is relative to BaT: a brand that grew as fast as the venue reads zero', () => {
    const m = relativeMove({ count: 10_000, dated: 8_000, sold_12m: 125, sold_prior_12m: 100 }, base);
    expect(m.kind).toBe('move');
    if (m.kind === 'move') { expect(m.raw).toBeCloseTo(0.25, 9); expect(m.rel).toBeCloseTo(0, 9); }
    const slower = relativeMove({ count: 10_000, dated: 8_000, sold_12m: 110, sold_prior_12m: 100 }, base);
    if (slower.kind === 'move') expect(slower.rel).toBeCloseTo(1.1 / 1.25 - 1, 9);
    // The tile prints the plain change of its own counts (100 -> 110), not the move against the market.
    expect(moveText(slower)).toBe('▲10%');
    expect(moveTextShort(slower)).toBe('▲10%');
  });
  it('says too few under 20 sales in either year, or when BaT holds under half the sales, and shows the count', () => {
    expect(relativeMove(brands[2], base)).toEqual({ kind: 'few', sold: 7, prior: 30, why: 'count' });
    expect(moveText(relativeMove(brands[2], base))).toBe('too few sales');
    expect(relativeMove(brands[3], base, true)).toMatchObject({ kind: 'few', why: 'share' });
    expect(moveText(relativeMove(brands[3], base, true))).toBe('mostly unmeasured houses');
    expect(moveTextShort(relativeMove(brands[2], base))).toBe('few sales');
    expect(moveTextShort(relativeMove(brands[3], base, true))).toBe('unmeasured');
  });
  it('sized by BaT itself, a tile is BaT\'s, so the share of other venues does not gate it', () => {
    expect(relativeMove(brands[3], base).kind).toBe('move');
  });
  it('is no data without BaT counts, or with none in either year, which is not the same as no change', () => {
    expect(relativeMove(brands[4], base)).toEqual({ kind: 'none' });
    expect(relativeMove({ count: 9, sold_12m: 0, sold_prior_12m: 0 }, base)).toEqual({ kind: 'none' });
    expect(moveText({ kind: 'none' })).toBe('');
  });
  it('scales the minimum gate across horizons so shorter windows color meaningfully', () => {
    expect(gateMinForHorizon('1y')).toBe(20);
    expect(gateMinForHorizon('1w')).toBe(2);
    expect(gateMinForHorizon('upcoming')).toBe(4);
    expect(relativeMove({ count: 500, dated: 400, sold_12m: 7, sold_prior_12m: 5 }, base, true, gateMinForHorizon('upcoming')).kind).toBe('move');
  });
});

describe('a brand measured over the stable houses (treemap_brand_market, read 2026-10-19)', () => {
  // The measured houses are the ones held in full in both windows (v_market_house_coverage.qualified_measured):
  // Bring a Trailer, Mecum and Bonhams. `count` is every house's confirmed sales; `dated` is the measured houses'.
  const houses = ['Bring a Trailer', 'Mecum', 'Bonhams'];
  const base = { sold: 60_000, prior: 52_000, move: 60_000 / 52_000 - 1 };
  const chevrolet = { count: 51_134, dated: 36_207, sold_12m: 7_115, sold_prior_12m: 6_153 };
  const harley = { count: 2_026, dated: 1_923, sold_12m: 532, sold_prior_12m: 378 };
  const tesla = { count: 916, dated: 163, sold_12m: 33, sold_prior_12m: 33 };
  it('reads Chevrolet and Harley-Davidson as a move, with the houses it was measured at', () => {
    const c = relativeMove(chevrolet, base, true, 20, houses);
    expect(c.kind).toBe('move');
    if (c.kind === 'move') { expect(c.raw).toBeCloseTo(7_115 / 6_153 - 1, 9); expect(c.houses).toEqual(houses); }
    const h = relativeMove(harley, base, true, 20, houses);
    expect(h).toMatchObject({ kind: 'move', sold: 532, prior: 378, houses });
  });
  it('keeps Tesla "mostly unmeasured houses": 728 of its 916 sales are at Cars & Bids, which has no by-year census', () => {
    const t = relativeMove(tesla, base, true, 20, houses);
    expect(t).toMatchObject({ kind: 'few', why: 'share', sold: 33, prior: 33, houses });
    expect(moveText(t)).toBe('mostly unmeasured houses');
  });
  it('never lends the measured houses\' move to a brand sold only at live-auction houses', () => {
    // 600 confirmed sales, 25 of them at measured houses, which happen to clear the count gate both years.
    const live = { count: 600, dated: 25, sold_12m: 25, sold_prior_12m: 22 };
    expect(relativeMove(live, base, true, 20, houses)).toMatchObject({ kind: 'few', why: 'share' });
    expect(relativeMove({ count: 600, dated: 0, sold_12m: 0, sold_prior_12m: 0 }, base, true, 20, houses)).toEqual({ kind: 'none' });
    expect(relativeMove({ count: 600 }, base, true, 20, houses)).toEqual({ kind: 'none' });
  });
  it('names the houses from the refresh receipt, or the 2026-10-18 three when the receipt is absent', () => {
    expect(measuredHouses(['Bring a Trailer', 'Mecum', 'Bonhams', 'Cars & Bids'])).toEqual(['Bring a Trailer', 'Mecum', 'Bonhams', 'Cars & Bids']);
    expect(measuredHouses(null)).toBe(DEFAULT_MEASURED_HOUSES);
    expect(measuredHouses([])).toBe(DEFAULT_MEASURED_HOUSES);
    expect(housesPhrase(['Bring a Trailer', 'Mecum', 'Bonhams'])).toBe('Bring a Trailer, Mecum and Bonhams');
    expect(housesPhrase(['Bring a Trailer'])).toBe('Bring a Trailer');
    expect(relativeMove(chevrolet, base, true).kind === 'move' && 'houses' in relativeMove(chevrolet, base, true)).toBe(false);
  });
});

describe('the color scale', () => {
  it('lands on the stops, mixes between them, and clamps at ±50%', () => {
    expect(moveFill(0)).toBe('var(--map-4)');
    expect(moveFill(0.5)).toBe('var(--map-7)');
    expect(moveFill(-0.5)).toBe('var(--map-1)');
    expect(moveFill(1.86)).toBe('var(--map-7)');
    expect(moveFill(-0.9)).toBe('var(--map-1)');
    expect(moveFill(1 / 12)).toBe('color-mix(in oklch, var(--map-4) 50%, var(--map-5))');
  });
});

describe('a tile’s name', () => {
  it('sorts tiles into size classes', () => {
    expect(tileClass(440, 259)).toBe('XL');
    expect(tileClass(120, 90)).toBe('L');
    expect(tileClass(70, 40)).toBe('M');
    expect(tileClass(40, 30)).toBe('S');
  });
  it('is as large as the tile allows, at most 28 px, and whole', () => {
    expect(fitName('FERRARI', 440, 259, width)).toBe(28);
    const size = fitName('PORSCHE', 120, 90, width)!;
    expect(size).toBe(Math.floor(0.17 * Math.sqrt(120 * 90)));
    expect(size * width('PORSCHE')).toBeLessThanOrEqual(120 - 12);
  });
  it('is left out rather than cut when it would go under its class minimum', () => {
    expect(fitName('MERCEDES-BENZ', 120, 90, width)).toBeNull();
    expect(fitName('ROLLS-ROYCE', 70, 40, width)).toBeNull();
    expect(fitName('KIA', 70, 40, width)).toBe(11);
    expect(fitName('KIA', 30, 30, width)).toBeNull();
  });
});

describe('a tile’s printed name', () => {
  it('falls back to the short name before going silent', () => {
    expect(tileName('Mercedes-Benz', 120, 90, width)).toMatchObject({ text: 'Mercedes' });
    expect(tileName('Porsche', 120, 90, width)).toMatchObject({ text: 'Porsche' });
    expect(tileName('Duesenberg', 60, 50, width)).toBeNull();
  });
});

describe('a move printed', () => {
  it('has no arrow when it rounds to zero', () => {
    expect(pct(0.004)).toBe('0%');
    expect(pct(-0.004)).toBe('0%');
    expect(pct(0.05)).toBe('▲5%');
    expect(pct(-0.1)).toBe('▼10%');
  });
});

describe('the map\'s callouts', () => {
  const base = { sold: 1000, prior: 1000, move: 0 };
  const node = (name: string, sold: number, prior: number, usd_12m: number) => ({ name, count: sold * 4, dated: sold * 4, sold_12m: sold, sold_prior_12m: prior, usd_12m });
  const tile = (n: ReturnType<typeof node>) => relativeMove(n, base, true, 20);
  it('names the largest gain and drop and the most dollars, by the plain change each tile prints', () => {
    const c = callouts([node('Porsche', 4506, 4290, 462e6), node('Ferrari', 856, 588, 231e6), node('BMW', 2786, 3100, 82e6),
      node('Lotus', 30, 20, 2e6)], tile);
    expect(c.map((x) => `${x.kind} ${x.name} ${x.prior}→${x.sold} ${pct(x.change)}`)).toEqual(['gain Ferrari 588→856 ▲46%', 'loss BMW 3100→2786 ▼10%', 'largest Porsche 4290→4506 ▲5%']);
  });
  it('prints the same % as the tile, whatever the market did', () => {
    const market = { sold: 49_703, prior: 46_849, move: 49_703 / 46_849 - 1 };
    const nodes = [node('Chevrolet', 6_607, 6_663, 366e6), node('Ferrari', 1_065, 678, 572e6), node('Nissan', 324, 478, 13e6)];
    const move = (n: ReturnType<typeof node>) => relativeMove(n, market, true, 20);
    for (const c of callouts(nodes, move)) {
      expect(pct(c.change)).toBe(moveText(move(nodes.find((n) => n.name === c.name)!)));
    }
    expect(callouts(nodes, move).map((c) => `${c.kind} ${c.name} ${pct(c.change)}`)).toEqual(['gain Ferrari ▲57%', 'loss Nissan ▼32%']);
  });
  it('never calls a rise a drop: with no tile below zero the drop is left out (2026-12-03, one month: "Biggest drop Porsche ▲1%")', () => {
    const c = callouts([node('Porsche', 405, 402, 34e6), node('Ferrari', 120, 101, 23e6)], (n) => relativeMove(n, { sold: 3775, prior: 3901, move: 3775 / 3901 - 1 }, true, 5), 5);
    expect(c.find((x) => x.kind === 'loss')).toBeUndefined();
    expect(c.every((x) => x.kind !== 'gain' || x.change > 0)).toBe(true);
    // A change that prints 0% is neither a gain nor a drop.
    expect(callouts([node('Kia', 1001, 1000, 1e6)], tile).filter((x) => x.kind !== 'largest')).toEqual([]);
  });
  it('picks only among tiles with the printed floor in both windows: five times the color gate', () => {
    expect(calloutFloor(20)).toBe(100);
    expect(calloutFloor(5)).toBe(25);
    // 2026-12-03: at a floor of 20, BSA 23 -> 88 and Austin 54 -> 34 led the callouts.
    const c = callouts([node('Porsche', 4000, 4000, 510e6), node('BSA', 88, 23, 1e6), node('Austin', 34, 54, 1e6), node('Nissan', 324, 478, 13e6)], tile);
    expect(c.map((x) => `${x.kind} ${x.name}`)).toEqual(['loss Nissan', 'largest Porsche']);
  });
  it('hatches a tile whose house coverage changed and never lets it lead (2026-12-09: Harley-Davidson ▲71% was one Mecum sale held at 19.5% the year before)', () => {
    const harley = { name: 'Harley-Davidson', count: 3000, dated: 3000, sold_12m: 340, sold_prior_12m: 320, usd_12m: 9e6,
      raw_sold_12m: 622, raw_sold_prior_12m: 364, coverage_changed: true };
    const m = relativeMove(harley, base, true, 20);
    expect(m).toMatchObject({ kind: 'few', why: 'coverage', rawSold: 622, rawPrior: 364 });
    expect(moveText(m)).toBe('coverage changed');
    expect(moveTextShort(m)).toBe('coverage');
    expect(callouts([harley, node('Nissan', 329, 474, 13e6)], tile).map((x) => `${x.kind} ${x.name}`)).toEqual(['loss Nissan']);
    // Hatched, not blank, when every like-for-like sale is gone.
    expect(relativeMove({ ...harley, sold_12m: 0, sold_prior_12m: 0 }, base, true, 20).kind).toBe('few');
    // Unchanged coverage reads the like-for-like counts as before.
    expect(relativeMove({ ...harley, coverage_changed: false }, base, true, 20)).toMatchObject({ kind: 'move', sold: 340, prior: 320 });
  });

  it('says "not settled" when the only shortfall is a sale still landing its lots (Mecum Kansas City 2026, closed 2026-12-05: 350 of 504 held)', () => {
    const base = { sold: 1000, prior: 1000, move: 0 };
    const chevy = { count: 900, dated: 800, sold_12m: 300, sold_prior_12m: 310, raw_sold_12m: 420, raw_sold_prior_12m: 430, coverage_changed: true, not_settled: true };
    const m = relativeMove(chevy, base, true, 20);
    expect(m).toMatchObject({ kind: 'few', why: 'settling', rawSold: 420, rawPrior: 430 });
    expect(moveText(m)).toBe('not settled');
    expect(moveTextShort(m)).toBe('settling');
    // Once it lands the reader stops leaving it out, and the move is colored again.
    expect(relativeMove({ ...chevy, coverage_changed: false, not_settled: false }, base, true, 20)).toMatchObject({ kind: 'move' });
  });
  it('skips a tile the map hatches, since it prints no %', () => {
    const unmeasured = { name: 'Tesla', count: 916, dated: 163, sold_12m: 330, sold_prior_12m: 130, usd_12m: 50e6 };
    expect(callouts([unmeasured, node('Porsche', 4000, 4000, 510e6)], (n) => relativeMove(n, base, true, 20)).map((x) => x.name)).toEqual(['Porsche']);
  });
});
