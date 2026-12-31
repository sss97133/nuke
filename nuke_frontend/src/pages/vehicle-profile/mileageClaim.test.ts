import { expect, it } from 'vitest';
import { mileageInWords } from './mileageClaim';

const evidence = (...rows: [field: string, value: string, source: string][]) => {
  const map: any = {};
  for (const [field_name, field_value, source_type] of rows) {
    (map[field_name] ??= { sources: [] }).sources.push({ field_name, field_value, source_type });
  }
  return map;
};

it('writes out what the listing says about its own figure', () => {
  const read = (claim: string) => mileageInWords(evidence(['mileage', '21000', 'bat'], ['mileage_claim', claim, 'bat']), 21000);
  expect(read('shown, TMU')).toBe('21,000 mi shown, true mileage unknown');
  expect(read('TMU')).toBe('21,000 mi, true mileage unknown');
  expect(read('shown')).toBe('21,000 mi shown');
  expect(read('verified by title')).toBeNull();
});
it('the stronger of two accounts of one figure stands', () => {
  expect(mileageInWords(evidence(['mileage', '21,000', 'bat'], ['mileage_claim', 'shown', 'bat'], ['mileage_claim', 'shown, TMU', 'bat']), 21000))
    .toBe('21,000 mi shown, true mileage unknown');
});
it('a claim about another figure, or from a source that gave none, is not put beside this one', () => {
  expect(mileageInWords(evidence(['mileage', '21000', 'bat'], ['mileage_claim', 'shown, TMU', 'bat']), 48000)).toBeNull();
  expect(mileageInWords(evidence(['mileage', '21000', 'cars-and-bids'], ['mileage_claim', 'shown, TMU', 'bat']), 21000)).toBeNull();
  expect(mileageInWords(evidence(['mileage', '21000', 'bat']), 21000)).toBeNull();
  expect(mileageInWords({}, null)).toBeNull();
});
