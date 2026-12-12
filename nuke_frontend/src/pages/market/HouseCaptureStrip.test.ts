import { describe, expect, it } from 'vitest';
import { captureRule, captureText, nextSaleText, sinceText, type HouseCaptureRow } from './HouseCaptureStrip';

const row = (over: Partial<HouseCaptureRow>): HouseCaptureRow => ({
  house: 'Mecum', capture_basis: 'sold', series: 20, series_passing: 17, expected_12m: 9000, captured_12m: 8500, capture_12m: 0.944,
  expected_prior_12m: 9500, captured_prior_12m: 7600, capture_prior_12m: 0.8, sold_24h: 3, newest_sale_at: '2026-12-05T20:00:00Z', as_of: null, ...over,
});

describe('the house capture strip', () => {
  it('prints the share held in each window, before then now', () => {
    expect(captureText(row({}))).toBe('80% → 94% held');
  });
  it('says a house without a dated roster is not measured, never a guessed share', () => {
    expect(captureText(row({ house: 'Bonhams', capture_basis: null, capture_12m: null, capture_prior_12m: null }))).toBe('capture not measured');
    expect(captureRule(row({ house: 'Bonhams', capture_basis: null }))).toMatch(/left out of the color/);
  });
  it('carries its rule and counts on the title', () => {
    expect(captureRule(row({}))).toBe('Mecum: sold lots we hold as sales / sold lots the house states, per auction. 12 months before: 7,600 of 9,500; last 12 months: 8,500 of 9,000. 17 of 20 sale series held at 80%+ in both windows count in the color.');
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
    expect(captureRule(row({ house: 'Bonhams', next_sale_on: '2027-02-05', next_sale: 'La Vente de Paris' }))).toMatch(/Next sale on its roster: La Vente de Paris, 2027-02-05\.$/);
  });
  it('says how many series are not settled yet', () => {
    expect(captureRule(row({ series_settling: 2 }))).toMatch(/2 sale series not settled yet \(closed in the last 30 days, lots still landing\)\./);
  });
});
