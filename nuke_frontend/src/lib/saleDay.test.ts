import { expect, it } from 'vitest';
import { saleDayOf, saleDayText } from './saleDay';

const rules = [
  { source_platform: 'mecum', time_zone: 'UTC', day_clock: '05:00:00' },
  { source_platform: 'mecum', time_zone: 'UTC', day_clock: '06:00:00' },
  { source_platform: 'rm-sothebys', time_zone: 'UTC', day_clock: '12:00:00' },
];
it('reads the day in the house zone, summer and winter, and leaves a real time alone', () => {
  expect(saleDayOf(rules, 'mecum', '2027-01-08T06:00:00Z')).toBe('2027-01-08');
  expect(saleDayOf(rules, 'mecum', '2027-05-15T05:00:00Z')).toBe('2027-05-15');
  expect(saleDayOf(rules, 'mecum', '2027-01-06T05:00:00Z')).toBe('2027-01-06');
  expect(saleDayOf(rules, 'mecum', '2027-01-08T03:30:00Z')).toBeNull();
  expect(saleDayOf(rules, 'rm-sothebys', '2027-01-29T12:00:00Z')).toBe('2027-01-29');
  expect(saleDayOf(rules, 'bat', '2027-01-29T12:00:00Z')).toBeNull();
  expect(saleDayOf([], 'mecum', '2027-01-08T06:00:00Z')).toBeNull();
  expect(saleDayOf(rules, 'mecum', null)).toBeNull();
  expect(saleDayText('2027-01-08')).toBe('Sells Jan 8');
});
