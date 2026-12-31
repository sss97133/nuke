import { describe, expect, it } from 'vitest';
import { getVehicleIdentityTokens, vehicleModelName } from './vehicleIdentity';

describe('the name a car is called by', () => {
  it.each([
    // Filed under another car's name.
    ['Mustang GT500 Fastback', 'Cobra', 'Mustang GT500 Fastback'],
    ['Pickup', 'Corvette', 'Pickup'],
    ['X3 xDrive28i', '5 Series', 'X3 xDrive28i'],
    ['135i', '1 Series', '135i'],
    // Part of a word is not the name.
    ['XK', 'XK8', 'XK'],
    // The family says the same name in full.
    ['Blazer', 'K5 Blazer', 'K5 Blazer'],
    ['MX-5', 'MX-5 Miata', 'MX-5 Miata'],
    // The same name keeps the family's spelling and the car's own tail.
    ['corvette', 'Corvette', 'Corvette'],
    ['k10 SWB', 'K10', 'K10 SWB'],
    // Nothing recorded, or only a noun.
    [null, 'Impala', 'Impala'],
    ['truck', 'C10', 'C10'],
    ['Roadster', null, 'Roadster'],
    [null, null, ''],
  ])('reads %s, filed under %s, as "%s"', (recorded, family, name) => {
    expect(vehicleModelName(recorded, family)).toBe(name);
  });

  it('titles a card with the car, not its group', () => {
    const { primary } = getVehicleIdentityTokens({
      year: 1967, make: 'Shelby', model: 'Mustang GT500 Fastback', normalized_model: 'Cobra',
    });
    expect(primary.map(token => token.value)).toEqual(['1967', 'Shelby', 'Mustang GT500 Fastback']);
  });
});
