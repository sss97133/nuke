import { describe, expect, it } from 'vitest';
import { captureRule, captureText, nextSaleText, sinceText, windowText, type HouseCaptureRow } from './HouseCaptureStrip';

const row = (over: Partial<HouseCaptureRow>): HouseCaptureRow => ({
  house: 'Mecum', capture_basis: 'sold', series: 20, series_passing: 17, expected_12m: 9000, captured_12m: 8500, capture_12m: 0.944,
  expected_prior_12m: 9500, captured_prior_12m: 7600, capture_prior_12m: 0.8, sold_24h: 3, newest_sale_at: '2026-12-05T20:00:00Z', as_of: null, ...over,
});

describe('the house capture strip', () => {
  it('distinguishes coverage of the catalog from coverage of reported sales', () => {
    expect(captureText(row({}))).toBe('80% → 94% of reported sales');
    expect(captureText(row({ capture_basis: 'held' }))).toBe('80% → 94% of listed lots');
    expect(captureRule(row({ capture_basis: 'held' }))).toContain('monthly roster');
    expect(captureRule(row({}))).toContain('17 of 20 series qualify');
    expect(captureRule(row({ series_settling: 2 }))).toContain('2 still settling');
  });
  it('never promotes an unknown basis or missing value to a measurement', () => {
    expect(captureText(row({ capture_basis: null }))).toBe('coverage unknown');
    expect(captureRule(row({ capture_basis: 'other' }))).toMatch(/Excluded/);
    expect(windowText(0, 0, null)).toBe('Unavailable');
    expect(windowText(null, 99, null)).toBe('Unavailable');
    expect(windowText(0, 99, 0)).toBe('0 of 99 · 0%');
    expect(windowText(8500, 9000, 0.944)).toBe('8,500 of 9,000 · 94%');
    expect(windowText(15, 20, null)).toBe('15 of 20');
  });
  it('says how long since the newest close', () => {
    const now = Date.parse('2026-12-10T12:00:00Z');
    expect(sinceText('2026-12-10T10:00:00Z', now)).toBe('2 h ago');
    expect(sinceText('2026-12-05T20:00:00Z', now)).toBe('4 d ago');
    expect(sinceText(null, now)).toBe('none in 45 d');
  });
  it('names the next sale on the house roster, so a quiet house reads as its calendar (Bonhams 2026-12-10: none since 10-30, next 2027-02-05)', () => {
    expect(nextSaleText({ next_sale_on: '2027-02-05' })).toBe('next Feb 5');
    expect(nextSaleText({ next_sale_on: null })).toBeNull();
  });
});
