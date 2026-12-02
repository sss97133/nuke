import { describe, expect, it } from 'vitest';
import {
  canonicalVehicleTitle,
  cleanSourceTitle,
  displayPriceLabel,
  listingLeadName,
  preferSpecificModel,
} from './canonicalDisplayName';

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
