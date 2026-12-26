import { describe, expect, it, vi } from 'vitest';

vi.mock('../lib/supabase', () => ({ supabase: { rpc: vi.fn() } }));

import { groupCountLine, groupCoverageLine } from './ModelGroup';

describe('model group page lines', () => {
  it('states what the record count is made of', () => {
    expect(groupCountLine({ sold: 12345, for_sale: 678, public_records: 50000 })).toBe('12,345 sold · 678 for sale · 50,000 public');
  });

  it('sums coverage across makes so the gap is a number', () => {
    const row = { names: 10, records_read: 1000, on_platform: 800, excluded: 100, no_year: 20, out_of_years: 30, unresolved: 50, by_decode_only: 5 };
    expect(groupCoverageLine([{ brand: 'Chevrolet', ...row }, { brand: 'GMC', ...row }])).toBe(
      'Read 2,000 records under 20 names: 1,600 placed by name and year, 10 more by VIN decode, 200 excluded by rule, '
      + '60 outside the years, 40 with no year, 100 not placed.',
    );
    expect(groupCoverageLine([])).toBeNull();
  });
});
