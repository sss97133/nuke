import { describe, expect, it } from 'vitest';
import { publicVehicleRow, redactContact } from './redactContact';

describe('redactContact', () => {
  it.each([
    ['Call (702) 555-0142 today', 'Call [contact through Nuke] today'],
    ['702.555.0143', '[contact through Nuke]'],
    ['7025550144', '[contact through Nuke]'],
    ['mail a.b+c@d-e.invalid now', 'mail [contact through Nuke] now'],
    ['VIN 1G1YY22G965104378, 45,000 miles, $12,500', 'VIN 1G1YY22G965104378, 45,000 miles, $12,500'],
  ])('%s', (given, expected) => expect(redactContact(given)).toBe(expected));
});

describe('publicVehicleRow', () => {
  it('changes the description only', () => {
    expect(publicVehicleRow({ vin: '7025550148', description: 'ring 702-555-0142' }))
      .toEqual({ vin: '7025550148', description: 'ring [contact through Nuke]' });
  });
  it('leaves a row without a description as it is', () => {
    const row = { vin: '7025550148', description: null };
    expect(publicVehicleRow(row)).toBe(row);
  });
});
