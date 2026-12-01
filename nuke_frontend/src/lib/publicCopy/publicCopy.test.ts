import { describe, expect, it } from 'vitest';
import { isInternalCopy, publicFact, publicIdentity, publicMakeLabel, publicSourceName, publicText, publicTimeLeft } from './index';

describe('public copy layer', () => {
  it('gives one identity string per car', () => {
    expect(publicIdentity({ year: 1970, make: 'Porsche', model: '911T', trim: 'Targa' })).toBe('1970 Porsche 911T Targa');
    expect(publicIdentity({ year: 2008, make: 'MERCEDES-BENZ', model: 'SL500' })).toBe('2008 Mercedes-Benz SL500');
    expect(publicIdentity({ year: 2012, make: 'BMW', model: 'M3' })).toBe('2012 BMW M3');
    expect(publicIdentity({ year: 1947, make: 'MERCURY', model: 'Other' })).toBe('1947 Mercury');
    expect(publicIdentity({ year: 1947, make: 'Mercury', model: 'Other', listing_title: '1947 Mercury Eight Sedan' })).toBe('1947 Mercury Eight Sedan');
    expect(publicIdentity(null)).toBe('Vehicle');
  });

  it('title-cases shouted makes but keeps acronyms', () => {
    expect(publicMakeLabel('LAND ROVER')).toBe('Land Rover');
    expect(publicMakeLabel('ALFA ROMEO')).toBe('Alfa Romeo');
    expect(publicMakeLabel('MG')).toBe('MG');
    expect(publicMakeLabel('McLaren')).toBe('McLaren');
  });

  it('cites every number to one source, or shows none', () => {
    const fact = publicFact({ label: 'Current bid', amount: 45000, platform: 'bat', sourceUrl: 'https://bringatrailer.com/listing/x/' });
    expect(fact?.text).toBe('$45,000');
    expect(fact?.source.name).toBe('Bring a Trailer');
    expect(fact?.citation).toBe('Current bid on Bring a Trailer');
    expect(publicFact({ label: 'Current bid', amount: 16050, currency: 'GBP', sourceUrl: 'https://collectingcars.com/for-sale/x' })?.text).toBe('£16,050');
    expect(publicFact({ label: 'Current bid', amount: 45000 })).toBeNull();
    expect(publicFact({ label: 'Current bid', amount: 0, platform: 'bat' })).toBeNull();
    expect(publicFact({ label: 'Current bid', amount: null, platform: 'bat' })).toBeNull();
  });

  it('names sources, never slugs', () => {
    expect(publicSourceName('cars_and_bids')).toBe('Cars & Bids');
    expect(publicSourceName(null, 'https://www.mecum.com/lots/1/')).toBe('Mecum');
    expect(publicSourceName('mystery_platform')).toBe('the source listing');
  });

  it('keeps machine wording away from visitors', () => {
    for (const t of ['Inventory reader reports an error', 'Discovery failed to parse listings', '0 bids · 0 snapshots',
      'Reader: vehicle_labor_appraisal · vehicle_labor_appraisal/20261125073000.1', 'Queued for extraction', 'No receipts in window',
      'Source: vehicle_listing_state']) expect(isInternalCopy(t)).toBe(true);
    for (const t of ['1970 Porsche 911T Targa', '2020 Land Rover Discovery Sport', 'Current bid $45,000', 'Sold on Bring a Trailer', 'No reserve'])
      expect(publicText(t)).toBe(t);
  });

  it('says how much time is left', () => {
    const now = Date.parse('2026-12-01T12:00:00Z');
    expect(publicTimeLeft('2026-12-03T16:00:00Z', now)).toBe('2d 4h left');
    expect(publicTimeLeft('2026-12-01T15:12:00Z', now)).toBe('3h 12m left');
    expect(publicTimeLeft('2026-12-01T12:08:00Z', now)).toBe('8m left');
    expect(publicTimeLeft('2026-12-01T11:00:00Z', now)).toBe('Ended');
    expect(publicTimeLeft(null, now)).toBeNull();
  });
});
