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
