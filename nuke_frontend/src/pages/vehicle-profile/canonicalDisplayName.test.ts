import { describe, expect, it } from 'vitest';
import { getVehicleTitle } from '../../hooks/vehicleTitle';
import {
  canonicalIdentityTokens,
  canonicalVehicleTitle,
  cleanSourceTitle,
  displayPriceLabel,
  listingLeadName,
  preferSpecificModel,
} from './canonicalDisplayName';

describe('source title boundaries', () => {
  const shelby = { year: 2007, make: 'Shelby', model: 'Mustang', normalized_model: 'Mustang', trim: 'Shelby GT/SC' };
  const listing = { listingTitle: '21k-Mile 2007 Ford Mustang Shelby GT/SC', bodyStyle: 'Coupe',
    description: 'This 2007 Ford Mustang Shelby GT coupe is #4,354 of approximately 5,800 examples built for the model year.' };
  const m3 = { year: 2012, make: 'BMW', model: 'm3 coupe', normalized_model: 'M3' };
  const title = 'Individual Fire Orange, 19k-Mile 2012 BMW M3 Coupe Competition Package';

  it('keeps the name once and gives the make, model and full badged trim separate actions', () => {
    const { primary, differentiators } = canonicalIdentityTokens(shelby, listing);
    expect(primary).toEqual([{ kind: 'year', value: '2007' }, { kind: 'make', value: 'Ford' }, { kind: 'model', value: 'Mustang' }]);
    expect(differentiators).toEqual([{ kind: 'trim', value: 'Shelby GT/SC' }]);
    expect(canonicalVehicleTitle(shelby, listing)).toBe('2007 Ford Mustang Shelby GT/SC');
    expect(getVehicleTitle({ ...shelby, listing_title: listing.listingTitle })).toBe('2007 Ford Mustang Shelby GT/SC');
    expect(shelby.make).toBe('Shelby');
  });

  it('requires an exact known manufacturer, model, year and badged trim', () => {
    const base = '2007 Ford Mustang Shelby GT/SC';
    for (const value of ['2007 Tribute Ford Mustang Shelby GT/SC', '2007 Ford Mustang II Shelby GT/SC',
      '2008 Ford Mustang Shelby GT/SC', '2007 Ford Mustang Shelby GT/SC Clone']) {
      const { primary } = canonicalIdentityTokens(shelby, { listingTitle: value });
      expect(primary.find(t => t.kind === 'make')?.value).not.toBe('Ford');
    }
    expect(canonicalVehicleTitle({ ...shelby, is_replica: true }, { listingTitle: base })).toBe(base + '-Style');
    expect(canonicalVehicleTitle({ year: 1965, make: 'Shelby', model: 'Cobra' },
      { listingTitle: '1965 Shelby Cobra 427' })).toBe('1965 Shelby Cobra 427');
  });

  it('removes a paint and mileage lead only when identity agrees, retaining the specific model', () => {
    const tokens = canonicalIdentityTokens(m3, { listingTitle: title });
    expect(tokens.primary.map(t => t.value)).toEqual(['2012', 'BMW', 'M3 Coupe Competition Package']);
    expect(getVehicleTitle({ ...m3, listing_title: title })).toBe('2012 BMW M3 Coupe Competition Package');
    for (const variant of [title.replace('2012', '2011'), title.replace('M3', 'M30'),
      title.replace('Individual Fire', 'Tribute'), title.replace('Fire', 'Replica'), title.replace('Orange', 'Edition')]) {
      expect(canonicalVehicleTitle(m3, { listingTitle: variant })).toContain(variant.split(',')[0]);
    }
    expect(canonicalVehicleTitle({ ...m3, is_replica: true }, { listingTitle: title })).toContain('Individual Fire Orange');
  });
});

describe('listing words before a matching identity', () => {
  it.each([
    ['Twin-Plug 3.8L-Powered', 1977, 'Porsche', '911S Coupe G50 by ROCS Auto'],
    ['Original-Owner', 1995, 'Porsche', '911 Carrera Cabriolet'],
    ['M42-Powered', 1994, 'BMW', '318i Touring Design Edition'],
    ['24k-Kilometer', 2014, 'Toyota', 'FJ Cruiser Trail Teams Ultimate Edition'],
    ['26-Years-Owned', 1991, 'Acura', 'NSX'],
    ['Single-Family-Owned', 1986, 'Cadillac', 'Fleetwood Brougham'],
    ['30-Years-Family-Owned', 1982, 'DeLorean', 'DMC-12 5-Speed Project'],
    ['One-Owner', 2008, 'Alfa Romeo', '8C Competizione'],
    ['318 Six Pack–Powered', 1968, 'Dodge', 'Coronet Coupe'],
    ['Modified', 2007, 'BMW', '335i Sport Sedan'],
    ['Supercharged, 48k-Mile', 1997, 'Jeep', 'Wrangler Sahara 4.0'],
    ['727-Mile', 2016, 'Dodge', 'Challenger SRT Hellcat'],
  ] as const)('keeps %s in the source, outside the make control', (lead, year, make, model) => {
    const name = `${year} ${make} ${model}`;
    const listingTitle = `${lead} ${name}`;
    const identity = { year, make: make.toLowerCase(), model };
    const tokens = canonicalIdentityTokens(identity, { listingTitle });
    expect(tokens.primary.map(t => t.value)).toEqual([String(year), make, model]);
    expect(tokens.listedAs).toBe(listingTitle);
    expect(getVehicleTitle({ ...identity, listing_title: listingTitle })).toBe(name);
  });

  it('keeps the complete model even if only its start was recorded', () => {
    const identity = { year: 2016, make: 'Dodge', model: 'Challenger' };
    const listingTitle = '727-Mile 2016 Dodge Challenger SRT Hellcat';
    expect(canonicalVehicleTitle(identity, { listingTitle })).toBe('2016 Dodge Challenger SRT Hellcat');
    expect(canonicalVehicleTitle(identity, { batListingTitle: listingTitle })).toBe('2016 Dodge Challenger SRT Hellcat');
  });

  it.each([
    ['Anthracite Metallic', 'PTS Anthracite Metallic'],
    ['Ultraviolet', 'Ultraviolet'],
    ['12k-Mile British Racing Green', 'Two-tone British Racing Green'],
  ])('moves %s only when it matches the recorded paint', (lead, color) => {
    const listingTitle = lead + ' 1983 Porsche 911SC Coupe';
    const car = { year: 1983, make: 'Porsche', model: '911SC Coupe' };
    const tokens = canonicalIdentityTokens(car, { listingTitle, color });
    expect(tokens.primary.map(t => t.value)).toEqual(['1983', 'Porsche', '911SC Coupe']);
    expect(tokens.listedAs).toBe(listingTitle);
    expect(getVehicleTitle({ ...car, color, listing_title: listingTitle })).toBe('1983 Porsche 911SC Coupe');
    expect(canonicalIdentityTokens(car, { listingTitle, color: 'Silver' }).listedAs).toBeUndefined();
  });

  it('matches a longer registered marque only with the same model', () => {
    const listingTitle = 'Fuel-Injected, 350-Powered 1963 International Harvester Scout 80';
    const car = { year: 1963, make: 'International', model: 'Scout 80' };
    const tokens = canonicalIdentityTokens(car, { listingTitle });
    expect(tokens.primary.map(t => t.value)).toEqual(['1963', 'International', 'Scout 80']);
    expect(tokens.listedAs).toBe(listingTitle);
    for (const other of [listingTitle.replace('Harvester', 'Motors'), listingTitle.replace('80', '800')]) {
      expect(canonicalIdentityTokens(car, { listingTitle: other }).listedAs).toBeUndefined();
    }
  });

  it('keeps a person or builder in the listing when the opening names the car separately', () => {
    const car = { year: 1983, make: 'Land Rover', model: '110 V8 5-Speed' };
    const listingTitle = 'Example Works 1983 Land Rover 110 V8 5-Speed';
    const description = 'This 1983 Land Rover 110 was rebuilt by Example Works in 2021.';
    const result = canonicalIdentityTokens(car, { listingTitle, description });
    expect(result.primary.map(t => t.value)).toEqual(['1983', 'Land Rover', '110 V8']);
    expect(result.listedAs).toBe(listingTitle);
    expect(getVehicleTitle({ ...car, listing_title: listingTitle, description })).toBe('1983 Land Rover 110 V8');
    const vehicle = { ...car, id: 'a', listing_title: listingTitle };
    const read = { vehicle_id: 'a', description: { text: description } };
    expect(getVehicleTitle(vehicle, read)).toBe('1983 Land Rover 110 V8');
    expect(getVehicleTitle(vehicle, { ...read, vehicle_id: 'b' })).toBe(getVehicleTitle(vehicle));
    for (const other of [undefined, 'Example Works', description.replace('1983', '1984'),
      description.replace('110 ', ''), description.replace('rebuilt by', 'photographed by'),
      description.replace('110', '1100'), description.replace('Works', 'Workshop')]) {
      expect(canonicalIdentityTokens(car, { listingTitle, description: other }).listedAs).toBeUndefined();
    }
    const former = { listingTitle: 'Ex–Example Owner 1983 Land Rover 110 V8 5-Speed',
      description: 'This 1983 Land Rover 110 is a two-door. It was acquired by Example Owner in 1990.' };
    expect(canonicalIdentityTokens(car, former).listedAs).toBe(former.listingTitle);
  });

  it('matches a recorded 4 by 4 punctuation difference only when the listing spells it out', () => {
    const car = { year: 1969, make: 'International', model: "Scout 800A 4'4 4-Speed" };
    const listingTitle = '345ci-Powered 1969 International Harvester Scout 800A 4×4 4-Speed';
    expect(canonicalVehicleTitle(car, { listingTitle })).toBe('1969 International Scout 800A 4×4');
    expect(canonicalIdentityTokens(car, { listingTitle: listingTitle.replace('4×4', '4×2') }).listedAs).toBeUndefined();
  });

  it('does not silently replace a recorded manufacturer with a different one', () => {
    const listingTitle = 'Original-Owner 2012 Ford Mustang SMS 302 White Label Coupe 6-Speed';
    const identity = { year: 2012, make: 'Saleen', model: 'Mustang SMS 302 White Label Coupe 6-Speed' };
    const result = canonicalIdentityTokens(identity, { listingTitle });
    expect(result.primary.find(t => t.kind === 'make')?.value).toBe('Saleen');
    expect(result.listedAs).toBeUndefined();
  });

  it('leaves uncertain names, nonmatching vehicles and replica markers alone', () => {
    const car = { year: 1977, make: 'Porsche', model: '911S' };
    for (const title of [
      'Replica-Powered 1977 Porsche 911S', 'Original-Owner 1977 Porsche 911S Replica',
      'Tribute 1977 Porsche 911S', 'Engine for 1977 Porsche 911S', 'Modified 1977 Porsche 911SC',
      'Modified 1976 Porsche 911S', 'Modified 1977 Volkswagen 911S', 'Mystery Paint 1977 Porsche 911S',
      '1976 and Modified 1977 Porsche 911S', '1995-Powered 1977 Porsche 911S',
    ]) {
      const result = canonicalIdentityTokens(car, { listingTitle: title });
      expect(result.listedAs, title).toBeUndefined();
      expect(canonicalVehicleTitle(car, { listingTitle: title }), title).toContain(title.split(' ')[0]);
    }
    const match = 'Original-Owner 1977 Porsche 911S';
    for (const change of [{ is_replica: true }, { year: null }, { model: '' }, { make: '' }]) {
      expect(canonicalIdentityTokens({ ...car, ...change }, { listingTitle: match }).listedAs).toBeUndefined();
    }
  });
});

const porsche911t = {
  year: 1970, make: 'Porsche', model: '911T Targa 5-Speed', normalized_model: '911', series: null, trim: null,
};
const porscheRs = {
  year: 1995, make: 'Porsche', model: '911 Carrera RS', normalized_model: '911', series: null, trim: null,
};
const corvette = {
  year: 1994, make: 'Chevrolet', model: 'Corvette Coupe', normalized_model: 'Corvette', series: 'Corvette & Convertible', trim: null,
};
const lincoln = {
  year: 1958, make: 'Continental', model: 'Mark III Convertible', normalized_model: 'Mark II', series: null, trim: null,
};

describe('canonicalVehicleTitle', () => {
  it('keeps 911T Targa from the listing instead of the normalized 911', () => {
    const title = canonicalVehicleTitle(porsche911t, {
      listingTitle: '1970 Porsche 911T Targa 5-Speed',
      description: 'This 1970 Porsche 911T Targa was refurbished in 2020 and imported to the US from Belgium.',
    });
    expect(title).toContain('911T');
    expect(title).toContain('Targa');
    expect(title).toMatch(/^1970 Porsche 911T Targa/);
    expect(title).not.toBe('1970 Porsche 911');
  });

  it('keeps Carrera RS when only the BaT title and description name it', () => {
    const title = canonicalVehicleTitle(porscheRs, {
      listingTitle: null,
      batListingTitle: '1995 Porsche 911 Carrera RS',
      description: 'This 1995 Porsche 911 Carrera RS is one of approximately 1,014 examples produced for the 1995 and 1996 model years.',
    });
    expect(title).toBe('1995 Porsche 911 Carrera RS');
  });

  it('titles the Corvette a Coupe and drops an invented Convertible series', () => {
    const title = canonicalVehicleTitle(corvette, {
      listingTitle: '28k-Mile 1994 Chevrolet Corvette Coupe',
      bodyStyle: 'Coupe',
      description: 'This 1994 Chevrolet Corvette coupe has been driven 28k miles and was ordered with over $2k in options.',
    });
    expect(title).toBe('1994 Chevrolet Corvette Coupe');
    expect(title).not.toMatch(/Convertible/i);
    expect(title).not.toMatch(/Corvette Corvette/i);
  });

  it('does not title a Mark III listing as Mark II', () => {
    const title = canonicalVehicleTitle(lincoln, {
      listingTitle: '1958 Lincoln Continental Mark III Convertible',
      bodyStyle: 'Convertible',
      description: 'This 1958 Lincoln Continental Mark III convertible is one of 3,048 examples produced for the model year.',
    });
    expect(title).toMatch(/Mark III/i);
    expect(title).not.toMatch(/Mark II(?!I)/i);
    expect(title).toContain('Convertible');
  });

  it('still names the car from the recorded model when the listing is missing', () => {
    expect(canonicalVehicleTitle(porsche911t)).toMatch(/911T Targa/);
    expect(canonicalVehicleTitle(lincoln)).toMatch(/Mark III/);
    expect(canonicalVehicleTitle(corvette)).toBe('1994 Chevrolet Corvette Coupe');
  });

  it('leaves a clean recorded name alone', () => {
    expect(canonicalVehicleTitle({ year: 1966, make: 'Ford', model: 'Mustang Coupe', trim: 'Hertz' }))
      .toBe('1966 Ford Mustang Coupe Hertz');
  });
});

describe('listingLeadName and cleanSourceTitle', () => {
  it.each([
    ['This 1969 Ford F-100 custom pickup underwent a restoration and is powered by a 302ci V8.', '1969 Ford F-100 custom pickup'],
    ['This 1953 Ford F-100 pickup represents the 70th Anniversary of the F-100. It was restored.', '1953 Ford F-100 pickup'],
    ['This 1970 Chevrolet C10 fleetside pickup in original condition is powered by a V8.', '1970 Chevrolet C10 fleetside pickup'],
    ['This 1965 Chevrolet C10 custom pickup underwent a ground-up, frame-off build.', '1965 Chevrolet C10 custom pickup'],
    ['This 1979 Pontiac Firebird 10th Anniversary is powered by a V8.', '1979 Pontiac Firebird 10th Anniversary'],
  ])('keeps auction prose out of the name in %s', (description, expected) => {
    expect(listingLeadName(description)).toBe(expected);
  });

  it('keeps the recorded model when a nickname interrupts the lead sentence', () => {
    const description = "This 1949 Dodge Power Wagon, known as 'Engine Forty-Nine,' underwent a frame-off restoration.";
    expect(canonicalVehicleTitle({ year: 1949, make: 'Dodge', model: 'Power Wagon Fire Truck' }, { description }))
      .toBe('1949 Dodge Power Wagon Fire Truck');
  });

  it('reads the identity from a BaT opening sentence and strips mileage from a title', () => {
    expect(listingLeadName('This 1994 Chevrolet Corvette coupe has been driven 28k miles.'))
      .toBe('1994 Chevrolet Corvette coupe');
    expect(cleanSourceTitle('28k-Mile 1994 Chevrolet Corvette Coupe | Bring a Trailer'))
      .toBe('1994 Chevrolet Corvette Coupe');
  });
});

describe('preferSpecificModel', () => {
  it('keeps the trim the normalizer dropped, and the recorded side of a Mark conflict', () => {
    expect(preferSpecificModel('911T Targa 5-Speed', '911')).toContain('911T');
    expect(preferSpecificModel('Mark III Convertible', 'Mark II')).toMatch(/Mark III/);
  });
});

describe('displayPriceLabel', () => {
  it('labels a high bid Reserve not met when the auction ended that way', () => {
    expect(displayPriceLabel('High bid', { auctionOutcome: 'reserve_not_met', reserveStatus: 'reserve_not_met' }))
      .toBe('Reserve not met');
    expect(displayPriceLabel('Last recorded sale', { auctionOutcome: 'sold', reserveStatus: 'reserve_met' }))
      .toBe('Last recorded sale');
    expect(displayPriceLabel('Current bid', { auctionOutcome: 'reserve_not_met', saleStatus: 'auction_live' }))
      .toBe('Current bid');
  });
});

describe('one model with a separately recorded trim', () => {
  it.each([
    [1991, 'Honda', 'Prelude', 'Prelude 2.0 Si', '2.0Si', 'Single-Family-Owned ', 'Prelude', '2.0 Si'],
    [2020, 'Land Rover', 'Range Rover', 'Range Rover SVAutobiography LWB', 'SV Autobiography LWB',
      '12k-Mile British Racing Green ', 'Range Rover', 'SVAutobiography LWB'],
    [2026, 'Cadillac', 'CT5', 'CT5-V Blackwing 6-Speed', 'V-Blackwing', '', 'CT5-V', 'Blackwing'],
  ] as const)('shows the %s listing once with both actions', (year, make, normalized_model, model, trim, prefix, badge, variant) => {
    const identity = Object.freeze({ year, make, normalized_model, model, trim });
    const listingTitle = prefix + [year, make, model].join(' ');
    const listing = { listingTitle, color: 'British Racing Green' };
    const tokens = canonicalIdentityTokens(identity, listing);
    expect(tokens.primary.map(t => t.value)).toEqual([String(year), make, badge]);
    expect(tokens.differentiators).toEqual([{ kind: 'trim', value: variant }]);
    expect(tokens.listedAs).toBe(listingTitle);
    const heading = [year, make, badge, variant].join(' ');
    expect(canonicalVehicleTitle(identity, listing)).toBe(heading);
    expect(getVehicleTitle({ ...identity, listing_title: listingTitle, color: listing.color })).toBe(heading);
  });

  it('requires agreement on the entire model, keeps significant punctuation and leaves other trims alone', () => {
    const car = { year: 1991, make: 'Honda', model: 'Prelude 2.0 Si', normalized_model: 'Prelude', trim: '2.0Si' };
    const exact = '1991 Honda Prelude 2.0 Si';
    const modelAction = (identity: typeof car & { series?: string; is_replica?: boolean }, listingTitle: string, batListingTitle?: string) =>
      canonicalIdentityTokens(identity, { listingTitle, batListingTitle }).primary.find(t => t.kind === 'model')?.value;
    for (const patch of [{ trim: '20Si' }, { trim: '2.0S' }, { trim: '2.0 Si' }, { normalized_model: 'Pre' },
      { normalized_model: '' }, { model: 'Prelude' }, { series: 'Si' }, { is_replica: true }]) {
      expect(modelAction({ ...car, ...patch }, exact)).toBe('Prelude 2.0 Si');
    }
    expect(modelAction(car, '1990 Honda Prelude 2.0 Si')).not.toBe('Prelude');
    expect(modelAction(car, exact + ' Coupe')).toBe('Prelude 2.0 Si Coupe');
    expect(modelAction(car, exact, '1991 Honda Prelude 2.0 S')).toBe('Prelude 2.0 Si');
    expect(canonicalIdentityTokens(car).listedAs).toBeUndefined();
    const pickup = { year: 1978, make: 'Ford', model: 'F-150', normalized_model: 'F', trim: '150' };
    expect(canonicalVehicleTitle(pickup, { listingTitle: '1978 Ford F-150' })).toBe('1978 Ford F-150');
  });
});
