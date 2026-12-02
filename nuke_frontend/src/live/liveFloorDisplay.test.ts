import { describe, expect, it } from 'vitest';
import {
  cardPriceText,
  displayVehicleTitle,
  formatCardPrice,
  hasUsableImage,
  humanSourceName,
  sourceLogoUrl,
} from './liveFloorDisplay';

describe('humanSourceName', () => {
  it('maps snake_case and hyphenated slugs to human names', () => {
    expect(humanSourceName('ebay_motors')).toBe('eBay Motors');
    expect(humanSourceName('craigslist')).toBe('Craigslist');
    expect(humanSourceName('rm-sothebys')).toBe("RM Sotheby's");
    expect(humanSourceName('rmsothebys')).toBe("RM Sotheby's");
    expect(humanSourceName('mecum')).toBe('Mecum');
    expect(humanSourceName('bat')).toBe('Bring a Trailer');
    expect(humanSourceName('collecting_cars')).toBe('Collecting Cars');
    expect(humanSourceName('facebook_marketplace')).toBe('Facebook Marketplace');
    expect(humanSourceName('gr_auto_gallery')).toBe('GR Auto Gallery');
  });

  it('humanizes unknown slugs instead of leaving them raw', () => {
    expect(humanSourceName('some_new_venue')).toBe('Some New Venue');
    expect(humanSourceName('')).toBe('');
    expect(humanSourceName(null)).toBe('');
  });
});

describe('sourceLogoUrl', () => {
  it('resolves a hosted mark for the common floor sources', () => {
    expect(sourceLogoUrl('ebay_motors')).toBe('/source-logos/ebay_motors.png');
    expect(sourceLogoUrl('craigslist')).toBe('/source-logos/craigslist.png');
    expect(sourceLogoUrl('rm-sothebys')).toBe('/source-logos/rm-sothebys.png');
    expect(sourceLogoUrl('bat')).toBe('/source-logos/bat.png');
    expect(sourceLogoUrl('mecum')).toBe('/source-logos/mecum.png');
  });

  it('returns null when no mark is on file, so the caller can show the human name', () => {
    expect(sourceLogoUrl('gr_auto_gallery')).toBeNull();
  });
});

describe('cardPriceText', () => {
  it('never renders an em dash, and prefers a live bid then an asking price', () => {
    expect(formatCardPrice(null)).toBe('no price yet');
    expect(formatCardPrice(0)).toBe('no price yet');
    expect(formatCardPrice(23750)).toBe('$23,750');
    expect(cardPriceText({ live_bid_cents: 1250000, asking_price: 9000, sold_price: 8000 })).toBe('BID $12,500');
    expect(cardPriceText({ live_bid_cents: null, asking_price: 23750, sold_price: null })).toBe('$23,750');
    expect(cardPriceText({ sold_price: 18000 })).toBe('$18,000');
    expect(cardPriceText({ sold_price: null, asking_price: null })).toBe('no price yet');
  });
});

describe('displayVehicleTitle', () => {
  it('title-cases names and strips raw marketplace category titles', () => {
    expect(displayVehicleTitle({ year: 1948, make: 'Chevrolet', model: 'Other Pickups' })).toBe('1948 Chevrolet Pickup');
    expect(displayVehicleTitle({ year: 1990, make: 'Jeep', model: 'Wrangler 4x4 YJ' })).toBe('1990 Jeep Wrangler 4x4 YJ');
    expect(displayVehicleTitle({ year: 1955, make: 'Porsche', model: '550 spyder by wendler' })).toBe('1955 Porsche 550 Spyder by Wendler');
    expect(displayVehicleTitle({ year: 1991, make: 'Ford', model: 'ranger' })).toBe('1991 Ford Ranger');
    expect(displayVehicleTitle({ year: 1997, make: 'Toyota', model: 'celica gt' })).toBe('1997 Toyota Celica GT');
    expect(displayVehicleTitle({ year: 1964, make: 'Ford', model: 't-bird coupe' })).toBe('1964 Ford T-Bird Coupe');
    expect(displayVehicleTitle({ year: 2007, make: 'BMW', model: '3-Series' })).toBe('2007 BMW 3-Series');
  });
});

describe('hasUsableImage', () => {
  it('accepts http(s) and site-relative paths and rejects empty values', () => {
    expect(hasUsableImage('https://i.ebayimg.com/images/g/x/s-l1600.jpg')).toBe(true);
    expect(hasUsableImage('/storage/v1/object/public/photos/a.jpg')).toBe(true);
    expect(hasUsableImage('')).toBe(false);
    expect(hasUsableImage(null)).toBe(false);
    expect(hasUsableImage('javascript:alert(1)')).toBe(false);
  });
});
