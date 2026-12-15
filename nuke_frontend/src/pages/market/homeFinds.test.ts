import { describe, expect, it, vi } from 'vitest';
import { clip, cues, noteUrl, pagesFrom, readingList } from './findNotebook';
import { arrange, descriptionFor, hour, profileFromKey, readAuctions, readClassified, readClassifieds, readLot, related } from './homeFinds';
import type { AskRow } from './useAskBoard';
import type { LiveAuction } from './useMarketPulse';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
const now = Date.parse('2026-12-15T16:00:00Z');
const iso = (delta: number) => new Date(now + delta * hour).toISOString();
const id = (n: number) => 'aa111111-2222-4333-8444-' + String(n).padStart(12, '0');
const lot = (n: number, title = '42-Years-Family-Owned 1964 Ford Galaxie'): LiveAuction => ({
  id: id(n), year: 1964, make: 'FORD', model: 'Galaxie', title,
  listingUrl: 'https://bringatrailer.com/listing/1964-ford-galaxie-' + n, imageUrl: 'https://bringatrailer.com/wp-content/uploads/car.jpg',
  currentBid: 6000, currency: 'USD', house: 'bringatrailer', noReserve: false, endsAt: now + hour,
  listedAt: now - 7 * 24 * hour, updatedAt: now, band: null,
});
function classified(n: number): AskRow {
  const sample = { n: 20, thin: false, p25: 18000, p50: 24000, p75: 29000, at_or_below: 1,
    as_of: iso(-3), year_from: 1964, year_to: 1964, by_source: {} };
  return {
    year: 1964, make: 'Ford', model: 'Galaxie', source: 'craigslist', vehicle_id: id(n), event_id: id(n + 50),
    observation_id: id(n + 100), url: 'https://www.craigslist.org/view/d/galaxie/example' + n,
    asking_price: 5200, title_status: 'missing', image: 'https://images.craigslist.org/car.jpg', first_seen_at: iso(-13),
    witnessed_at: iso(-2), live_until: iso(2), low_ask_until: iso(1),
    position: { family: 'Galaxie', family_id: id(300), basis: 'asked', asked: sample, sold: { ...sample } },
  } as AskRow;
}

describe('a discovery always belongs to its source listing', () => {
  it('distinguishes a family, an owner, a project and a mileage claim', () => {
    const a = readLot(lot(1), now, now)!;
    expect(a.headline).toBe('42 years in one family.');
    expect(readLot(lot(2, '31-Years-Owned 1964 Ford Galaxie Project'), now, now)?.themes).toContain('project');
    expect(readLot(lot(2, '31-Years-Owned 1964 Ford Galaxie Project'), now, now)?.headline).toContain('one owner');
    expect(readLot(lot(3, '4,100-Mile 1964 Ford Galaxie'), now, now)?.headline).toContain('4,100 miles');
    expect(readLot(lot(4, '14k-Mile 1964 Ford Galaxie'), now, now)?.themes).not.toContain('miles');
    expect(readLot(lot(4, '112,930-Mile 1964 Ford Galaxie'), now, now)?.themes).not.toContain('miles');
    expect(readLot(lot(5, 'Original-Owner 1964 Ford Galaxie'), now, now)?.themes).toContain('original');
    expect(readLot(lot(6, 'One-Family-Owned 1964 Ford Galaxie'), now, now)?.themes).not.toContain('original');
  });

  it('rejects closed lots, wrong houses, conflicting years and old or missing board clocks', () => {
    for (const t of [now - hour, null, now + hour, NaN]) expect(readLot(lot(1), t, now)).toBeNull();
    for (const change of [{ endsAt: now }, { house: 'other' }, { listingUrl: 'https://bringatrailer.com/account' },
      { title: '42-Years-Owned 1977 Ford Galaxie' }, { title: '1964 Ford Galaxie Brochures' }, { imageUrl: 'https://example.test/other.jpg' }]) {
      expect(readLot({ ...lot(2), ...change }, now, now)).toBeNull();
    }
  });

  it('isolates episodes of the same car, marks family testimony and keeps intact quoted sentences', () => {
    const f = readLot(lot(1), now, now)!;
    const source = { id: id(4), vehicle_id: f.id, source_url: f.url + '/', observed_at: iso(-2),
      content_text: 'The car moved to St. Louis in 1998. The family then moved west. The paint is blue.' };
    expect(descriptionFor(f, [source], now)?.text).toBe('The car moved to St. Louis in 1998. The family then moved west.');
    for (const change of [{ source_url: lot(2).listingUrl }, { vehicle_id: id(3) }, { observed_at: iso(1) },
      { content_text: 'Call 555 555 0100.' }, { content_text: '<a href="#">More.</a>' }]) {
      expect(descriptionFor(f, [{ ...source, ...change }], now)).toBeNull();
    }
  });

  it('requires the ad observation as well as subject and URL, skipping contact lines', () => {
    const ad = readClassified(classified(1), now)!;
    const source = { id: ad.row.observation_id!, vehicle_id: ad.id, source_url: ad.url, observed_at: iso(-2),
      content_text: 'Has not run since 1981.\nCall about this project at 555 555 0100.\nBarn stored.' };
    expect(descriptionFor(ad, [source], now)?.text).toBe('Has not run since 1981. … Barn stored.');
    expect(descriptionFor(ad, [{ ...source, content_text: 'Stored at 222 Main St. Off the road since 1990.' }], now)?.text)
      .toBe('Off the road since 1990.');
    expect(descriptionFor(ad, [{ ...source, content_text: 'Project car 555 – five five five – 0100' }], now)).toBeNull();
    expect(descriptionFor(ad, [{ ...source, id: id(201) }], now)).toBeNull();
    expect(descriptionFor(ad, [{ ...source, source_url: classified(9).url }], now)).toBeNull();
    expect(descriptionFor(ad, [{ ...source, vehicle_id: id(9) }], now)).toBeNull();
  });

  it('retains real projects and disclosed issues, removes parts, unwanted seller types and expired offers', () => {
    const row = classified(1);
    expect(readClassified({ ...row, model: 'Galaxie Project', asking_price: 800 }, now)?.row.title_status).toBe('missing');
    for (const model of ['Blazer body cart', 'mustang fastback interior', 'Blazer fiberglass top', '2500 HD intercooler', 'washer nozzles', 'Chevelle parts only']) {
      expect(readClassified({ ...row, model }, now)).toBeNull();
    }
    for (const change of [{ seller_type: 'dealer' as const }, { low_ask_until: iso(0) }, { live_until: iso(-1) },
      { price_kind: 'bid' }, { image: 'http://images.craigslist.org/a.jpg' }, { asking_price: 300, title_status: null, observation_id: null }]) {
      expect(readClassified({ ...row, ...change }, now)).toBeNull();
    }
    const ebay = { ...row, source: 'ebay_motors', url: 'https://www.ebay.com/itm/12345678901',
      image: 'https://i.ebayimg.com/vehicle.jpg', price_kind: 'buy_it_now', seller_type: 'private seller' as const };
    expect(readClassified(ebay, now)).toBeTruthy();
    expect(readClassified({ ...ebay, observation_id: null }, now)).toBeNull();
    expect(readClassified({ ...ebay, seller_type: null }, now)).toBeNull();
  });

  it('diversifies by circumstance and keeps exact episode links after a deliberate open', () => {
    const a = readAuctions([lot(1), lot(1), lot(2), lot(3, '1964 Ford Galaxie Project')], now, now);
    const c = readClassifieds([classified(4), classified(5)],
      [{ id: id(4), at: now - 10, make: 'ford', model: 'galaxie', year: 1964, family: '' }], now);
    const { lead, sections } = arrange(a, c, now);
    expect(lead.map(x => x.id)).toEqual([id(1), id(3)]);
    expect(related(lead[0], [...a, ...c]).items.map(x => x.id)).toEqual([id(2)]);
    expect(sections.flatMap(s => s.items.map(x => x.id)).sort()).toEqual([id(2), id(4), id(5)]);
    expect(c.find(x => x.id === id(4))?.url).toEqual(classified(4).url);
  });
});

describe('private research', () => {
  it('keeps the two intentions separate and never infers a price or creates a car', () => {
    expect(cues('Looking for someone to help finish it. Would consider selling as is. Parked since 1990.'))
      .toEqual(['Help wanted', 'Would consider selling', 'Parked since 1990']);
    expect(cues('Need help. Not willing to sell.')).toEqual(['Help wanted']);
    expect(cues('Repair service offered here.')).toEqual([]);
  });

  it('keeps an attributed receipt and personal note even after the ad expires, without a stale image or live claim', () => {
    const item = readClassified(classified(4), now)!;
    const saved = clip(item, 'Look for a title.');
    const pages = pagesFrom(JSON.stringify([saved]));
    expect(pages).toEqual([saved]);
    const file = readingList(pages);
    expect(file).toContain(item.url);
    expect(file).toContain('/vehicle/' + item.id);
    expect(file).toContain('missing title');
    expect(file).toContain('Look for a title.');
    expect(file).toContain('Observed ' + iso(-2));
    expect(file).not.toContain(item.photo);
    expect(readClassified(item.row, now + 3 * hour)).toBeNull();
  });

  it('validates stored links and never lets malformed keys provide navigation targets', () => {
    const saved = clip(readLot(lot(2), now, now)!);
    expect(pagesFrom(JSON.stringify([{ ...saved, url: 'javascript:alert(1)' }, { ...saved, url: lot(4).listingUrl },
      { ...saved, key: 'note.x' }, { ...saved, receipt: { text: {}, observed: now } }]))).toEqual([]);
    expect(noteUrl('https://example.org/stories')).toBe('https://example.org/stories');
    expect(noteUrl('https://x@example.org/')).toBeNull();
    expect(profileFromKey('lot.' + id(1) + '.a/../b')).toBeNull();
  });
});
