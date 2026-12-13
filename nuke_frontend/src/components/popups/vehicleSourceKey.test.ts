import { describe, expect, it } from 'vitest';
import { vehicleSourceKey } from './vehicleSourceKey';

describe('vehicleSourceKey', () => {
  it('opens an eBay car on its venue, not on how the row arrived', () => {
    expect(vehicleSourceKey('ebay-motors', 'manual_entry', null)).toBe('ebay-motors');
  });
  it('skips platform values that name no venue and uses the discovery source', () => {
    expect(vehicleSourceKey('unknown', 'ecr_collection_text', null)).toBe('ecr_collection_text');
    expect(vehicleSourceKey('correct_vehicle_sale_provenance', 'mecum', null)).toBe('mecum');
  });
  it('shows no link when nothing names a source', () => {
    expect(vehicleSourceKey(null, 'manual_entry', '')).toBeNull();
    expect(vehicleSourceKey('', undefined, 'unknown')).toBeNull();
  });
  it('falls back to the old key while platform_source is not loaded', () => {
    expect(vehicleSourceKey(null, 'bat', 'bat_import')).toBe('bat');
  });
});
