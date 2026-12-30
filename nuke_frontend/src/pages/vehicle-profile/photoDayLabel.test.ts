import { describe, expect, it } from 'vitest';
import { photoDayLabel } from './BarcodeTimeline';

describe('photoDayLabel', () => {
  it('says a day is analysed once the photo reader has seen every photo it reads', () => {
    expect(photoDayLabel('Photo Session (391 photos)', { photos: 391, seen: 391 })).toBe('Photo Session (391 photos, analysed)');
    expect(photoDayLabel('Photo Session (1391 photos)', { photos: 1390, seen: 1390 })).toBe('Photo Session (1,391 photos, analysed)');
  });
  it('counts what is analysed out of the photos the day shows, and says nothing when none is or the reader is silent', () => {
    expect(photoDayLabel('Photo Session (10 photos)', { photos: 9, seen: 4 })).toBe('Photo Session (4 of 10 photos analysed)');
    expect(photoDayLabel('Photo Session (10 photos)', { photos: 10, seen: 0 })).toBe('Photo Session (10 photos)');
    expect(photoDayLabel('Photo Session (10 photos)', undefined)).toBe('Photo Session (10 photos)');
  });
  it('leaves every other label alone', () => {
    expect(photoDayLabel('Repair', { photos: 3, seen: 3 })).toBe('Repair');
    expect(photoDayLabel('Listing Photos (3 photos)', { photos: 3, seen: 3 })).toBe('Listing Photos (3 photos)');
  });
});
