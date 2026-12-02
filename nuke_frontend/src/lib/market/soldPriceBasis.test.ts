import { expect, it } from 'vitest';
import { formatSoldPrice, soldBasisLabel } from './soldPriceBasis';

it('labels known price bases and leaves weak or unknown bases blank', () => {
  expect(soldBasisLabel('hammer')).toBe('hammer');
  expect(soldBasisLabel('premium')).toBe('w/ premium');
  expect(soldBasisLabel('gross')).toBe('gross');
  expect(soldBasisLabel('status')).toBeNull();
  expect(soldBasisLabel('synthetic-recorded-sale')).toBeNull();
  expect(soldBasisLabel(null)).toBeNull();
});

it('formats money with an optional known basis suffix', () => {
  expect(formatSoldPrice(24000, 'hammer')).toBe('$24,000 hammer');
  expect(formatSoldPrice(24000, 'synthetic-recorded-sale')).toBe('$24,000');
  expect(formatSoldPrice(24000, null)).toBe('$24,000');
});
