import { describe, expect, it, vi } from 'vitest';
import { reading } from './discoveryGuide';
import { citation, clip, cues, noteUrl, pagesFrom, readingList } from './findNotebook';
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
  it('returns to an auction topic with a different story after a deliberate source check', () => {
    const family = readLot(lot(1), now, now)!;
    const first = readLot(lot(2, '1964 Ford Galaxie Project'), now, now)!;
    const another = readLot(lot(3, '1964 Ford Galaxie Project'), now, now)!;
    const seen = [{ id: first.id, year: first.year, make: 'ford', model: 'galaxie', family: '', at: now }];
    const opening = (inspect: boolean) => arrange([family, first, another], [], now, seen, [], reading(first, inspect));
    expect(opening(false).lead[0]).toBe(family);
    expect(opening(true).lead[0]).toBe(another);
    expect(arrange([family, another], [], now, seen, [], reading(first, true)).lead[0]).toBe(family);
  });

  it('distinguishes a family, an owner, a project and a mileage claim', () => {
    const a = readLot(lot(1), now, now)!;
    expect(a.headline).toBe('42 years in one family?');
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

  function history(text: string, changes: Record<string, unknown> = {}) {
    return [{ field: 'description', value: 'Ignore the canonical summary.', source_descriptions: [{
      status: 'preserved', source_completeness: 'unknown', source_event_time_status: 'unknown', reader_truncated: false,
      source_observation_id: id(4), source_url: lot(1).listingUrl + '/', recorded_observed_at: iso(-2),
      source_captured_at: iso(-3), ingested_at: iso(-1), extraction_method: 'html_description_capture', confidence: 1,
      text: text + ' The exterior color is blue and the cabin has several upholstered seats and a period radio with an antenna.',
      ...changes,
    }] }];
  }

  it('uses the public description history and preserves the capture basis for just this auction', () => {
    const f = readLot(lot(1), now, now)!;
    const text = 'The car moved to St. Louis in 1998. The family then moved west.';
    const excerpt = descriptionFor(f, history(text), now);
    expect(excerpt).toMatchObject({ text, observation: id(4), recorded: iso(-2), captured: iso(-3), ingested: iso(-1), confidence: 1 });
    expect(citation(f, excerpt)).toContain('/observation/' + id(4));
    for (const change of [{ source_url: lot(2).listingUrl }, { extraction_method: 'manual' },
      { recorded_observed_at: iso(1) }, { ingested_at: iso(1) }, { ingested_at: null },
      { reader_truncated: true }, { status: 'oversized' }, { source_event_time_status: undefined },
      { source_completeness: null }, { text: 'Short.' }]) {
      expect(descriptionFor(f, history(text, change), now)).toBeNull();
    }
    for (const bad of ['Call 555 555 0100.', '<a href="#">More.</a>']) expect(descriptionFor(f, history(bad), now)).toBeNull();
    expect(descriptionFor(f, [{ field: 'description', value: text }], now)).toBeNull();
  });

  it('follows the subject of the headline while keeping whole sentences and the original order in the reader', () => {
    const family = readLot(lot(1), now, now)!;
    const father = 'The current owner’s father bought the car new at a dealership near his home, kept it for many years and left the keys to his daughter when he retired and moved away.';
    const power = 'Power comes from a small V8.';
    expect(father.length).toBeGreaterThan(160);
    expect(descriptionFor(family, history(father + ' ' + power), now)?.detail).toBe(father);
    const two = 'The seller acquired it in 1990. The family has kept the original paperwork.';
    expect(descriptionFor(family, history(two), now)).toMatchObject({
      detail: 'The family has kept the original paperwork.', text: two,
    });
    const project = readLot(lot(1, '1964 Ford Galaxie Project'), now, now)!;
    const parked = 'It has not run since 1982.';
    expect(descriptionFor(project, history('The seller acquired it in 1990. ' + parked), now)?.detail).toBe(parked);
    const miles = readLot(lot(1, '4,100-Mile 1964 Ford Galaxie'), now, now)!;
    const odo = 'The odometer shows just over four thousand miles.';
    expect(descriptionFor(miles, history('The seller acquired it in 1990. ' + odo), now)?.detail).toBe(odo);
    expect(descriptionFor(family, history(father + ' Call 555 555 0100.'), now)).toBeNull();
  });

  it('keeps a short repair sentence when a long project history would leave the feature empty', () => {
    const item = readLot(lot(1, '1964 Ford Galaxie Project'), now, now)!;
    const long = 'This project was stored in a garage after a long trip across the country, where the previous owner bought it from a neighbor who had been saving up for a restoration but decided to go back to school instead of having the work done. ';
    const repair = 'The current seller got the engine running and freed the brakes.';
    expect(long.length).toBeGreaterThan(215);
    expect(descriptionFor(item, history(long + repair), now)).toMatchObject({ text: long + repair, detail: repair });
    expect(descriptionFor(item, history(long + 'Call 555 555 0100.'), now)).toBeNull();
  });

  it('keeps a safe first sentence and citation if a second sentence exceeds the excerpt budget', () => {
    const item = readLot(lot(1), now, now)!;
    const first = 'The family acquired it in 1984 and has kept it ever since.';
    const second = 'Included are ' + 'several boxes of spare parts, '.repeat(17) + 'and a manual.';
    expect(first.length + second.length).toBeGreaterThan(550);
    const account = descriptionFor(item, history(first + ' ' + second), now);
    expect(account).toMatchObject({ text: first, detail: first, observation: id(4) });
    expect(citation(item, account)).toContain('#listing-' + id(4));
    expect(descriptionFor(item, history(first + ' ' + second.replace('manual', 'manual from 555 555 0100')), now)).toBeNull();
    expect(descriptionFor(item, history('This ' + 'long '.repeat(120) + 'line goes on.'), now)).toBeNull();
  });

  it('questions an ownership span only against a specific purchase in the matched account', () => {
    const item = readLot(lot(1, '26-Years-Owned 1964 Ford Galaxie'), now, now)!;
    const line = 'This 1964 Ford Galaxie was purchased by the seller in 1986 and was modified in 1998.';
    const check = { basis: 'auction_title_purchase_v1', vehicle_id: item.id, source_observation_id: id(4),
      title: item.title, title_years: 26, ends_at: iso(1), vehicle_updated_at: iso(-1),
      purchase_prefix: line.split(' and ')[0], purchase_year: 1986, auction_year: 2026 };
    const reported = (changes = {}, text = line) => [{ ...history(text)[0], ownership_check: { ...check, ...changes } }];
    // A matching sentence alone cannot create a question.
    expect(descriptionFor(item, history(line), now)?.ownershipQuestion).toBeUndefined();
    const account = descriptionFor(item, reported(), now);
    expect(item.headline).toBe('26 years with one owner?');
    expect(account?.purchasePrefix).toBe(check.purchase_prefix);
    expect(account?.ownershipQuestion).toBe('Was ownership continuous from 1986 to the 2026 auction?');
    const cited = citation(item, account);
    for (const fragment of [item.title, line, 'Nuke asks · ' + account!.ownershipQuestion, '#listing-' + id(4)]) expect(cited).toContain(fragment);
    expect(cited).not.toContain('40 years');
    for (const change of [{ basis: 'other' }, { vehicle_id: id(8) }, { title: item.title + ' changed' },
      { title_years: 40 }, { ends_at: iso(2) }, { vehicle_updated_at: iso(1) }, { vehicle_updated_at: '?' },
      { source_observation_id: id(6) }, { purchase_year: '1986' }, { purchase_year: 1985 }, { auction_year: 2030 },
      { purchase_prefix: '' }, { purchase_prefix: 'A different account.' }]) {
      const invalid = descriptionFor(item, reported(change), now);
      expect(invalid?.ownershipQuestion).toBeUndefined();
      expect(invalid?.purchasePrefix).toBeUndefined();
    }
    expect(descriptionFor(item, reported({}, line.replace('1986', '2000')), now)?.ownershipQuestion).toBeUndefined();
    expect(descriptionFor(item, reported(), now + hour)?.ownershipQuestion).toBeUndefined();
    expect(descriptionFor(readLot(lot(1), now, now)!, reported(), now)?.ownershipQuestion).toBeUndefined();
    expect(descriptionFor(item, history(line, { source_url: lot(2).listingUrl }), now)).toBeNull();
  });

  it('keeps a seller’s complete operating caveat ahead of a promotional line and in source order', () => {
    const ad = readClassified(classified(1), now)!;
    const source = { source_observation_id: ad.row.observation_id, source_url: ad.url, extraction_method: 'html_parse' };
    const sentence = 'It runs, although the transmission appears to be stuck in second gear.';
    const text = 'Barn find! Stored since 1991. A restoration project. Call about the stuck transmission at 555 555 0100. ' + sentence;
    const excerpt = descriptionFor(ad, history(text, source), now);
    expect(excerpt?.detail).toBe(sentence);
    expect(excerpt?.text).toBe('Barn find! … Stored since 1991. … ' + sentence);
    expect(citation(ad, excerpt)).toContain(sentence);
    expect(citation(ad, excerpt)).not.toContain('555');
    expect(descriptionFor(ad, history('Call about the transmission stuck in second gear at 555 555 0100.', source), now)).toBeNull();
    expect(descriptionFor(ad, history('TransmissionAB12 stuck in gear.', source), now)).toBeNull();
    expect(descriptionFor(ad, history('No title. No drivetrain.', source), now)?.text).toBe('No title. … No drivetrain.');
  });

  it('only carries a standalone tow requirement from the same screened Craigslist excerpt', () => {
    const ad = readClassified(classified(1), now)!;
    const source = { source_observation_id: ad.row.observation_id, source_url: ad.url, extraction_method: 'html_parse' };
    const check = (line: string) => descriptionFor(ad, history('Body is solid, NO RUST. ' + line, source), now);
    for (const line of ['Buyer must tow it.', 'Must be towed!', 'The car must be towed away.', 'TOW ONLY.']) {
      const excerpt = check(line);
      expect(excerpt?.text).toBe('Body is solid, NO RUST. … ' + line);
      expect(excerpt?.caution).toBe(line);
      expect(citation(ad, excerpt)).toContain(line);
    }
    for (const line of ['I might need a tow.', 'Truck will most likely need to be towed away.',
      'No need to tow.', 'Buyer must tow it?', 'Tow package included.', 'Buyer must tow it if the battery dies.',
      'Ask for Jane. Call 555 555 0100 to tow.', 'Buyer must tow it to 23 Main St.']) {
      expect(check(line)?.caution, line).toBeUndefined();
    }
    expect(check('Barn find. Project. Needs work. Buyer must tow it.')?.caution).toBe('Buyer must tow it.');
    const combined = check('Barn find. Project. Buyer must tow it. No title.');
    expect(combined?.text).toBe('Body is solid, NO RUST. … Buyer must tow it. … No title.');
    expect(combined?.detail).toBe('No title.');
    expect(citation(ad, combined)).toContain('“Buyer must tow it.”');
    expect(descriptionFor(ad, history('Buyer must tow it.', { ...source, source_observation_id: id(8) }), now)).toBeNull();
  });

  const marketplace = () => readClassified({ ...classified(1), source: 'facebook_marketplace', observation_id: null,
    url: 'https://www.facebook.com/marketplace/item/77111/', title_status: null,
    image: 'https://sample.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + id(1) + '/images/car.jpg',
  }, now)!;

  it('can cite one public Marketplace listing for this appearance without quoting the rest of the post', () => {
    const ad = marketplace();
    const meta = { extraction_method: 'fb_direct_input', source_url: ad.url, recorded_observed_at: iso(-1),
      source_captured_at: null };
    const seen = history('Frame rot. Motor needs work. Ask for Jane at 555 555 0100.', meta);
    const matched = descriptionFor(ad, seen, now);
    expect(matched).toMatchObject({ observation: id(4), captured: null, detail: 'Frame rot.' });
    expect(matched?.text).toBe('Frame rot.');
    expect(citation(ad, matched)).toContain('#listing-' + id(4));
    expect(citation(ad, matched)).not.toMatch(/Jane|555|Motor needs work/);
    const identified = { ...ad, row: { ...ad.row, observation_id: id(41) } };
    expect(descriptionFor(identified, seen, now)).toBeNull();
    for (const change of [{ source_url: ad.url.replace('77111', '77112') }, { extraction_method: 'manual' },
      { recorded_observed_at: iso(-3) }, { recorded_observed_at: iso(1) }, { ingested_at: iso(1) }, { ingested_at: iso(-2) },
      { status: 'denied' }, { reader_truncated: true }]) {
      expect(descriptionFor(ad, history('Frame rot.', { ...meta, ...change }), now)).toBeNull();
    }
    const original = seen[0].source_descriptions[0];
    const ambiguous = [{ ...seen[0], source_descriptions: [original, { ...original, source_observation_id: id(22) }] }];
    expect(descriptionFor(ad, ambiguous, now)).toBeNull();
  });

  it('only quotes complete repair claims, omitting possible uses, negations and private text', () => {
    const ad = marketplace();
    const check = (sentence: string) => descriptionFor(ad, history(sentence,
      { extraction_method: 'fb_direct_input', source_url: ad.url }), now);
    for (const s of ['Not for parts only.', 'I guess it could be used for parts.', 'Selling the whole truck, not a parts truck.',
      'For parts or repair.', 'The motor needs work? No, it was fixed.', 'Ask for Jane about frame rot at 555 555 0100.',
      'All it needs is paint. It runs.', 'Call 555 555 0100.']) {
      expect(check(s)?.detail, s).toBeUndefined();
      expect(check(s)?.text, s).toBeFalsy();
    }
    const repair = check('This truck needs a rear end, otherwise complete. Could be used for parts.');
    expect(repair?.detail).toBe('This truck needs a rear end');
    expect(repair?.text).toBe(repair?.detail);
  });

  it('uses the specific eBay private listing, with its linked observation and no imported contact details', () => {
    const ad = readClassified({ ...classified(1), source: 'ebay_motors', url: 'https://www.ebay.com/itm/12345678901',
      image: 'https://i.ebayimg.com/vehicle.jpg', price_kind: 'buy_it_now', asking_price: 4199.95, seller_type: 'private seller' }, now)!;
    const source = { extraction_method: 'ebay_browse_api_v1', source_url: ad.url, source_observation_id: ad.row.observation_id };
    const text = '<p>Project truck.</p><p>The engine is bad and needs to be replaced.</p><p>Call Jane at 555 555 0100.</p>';
    const matched = descriptionFor(ad, history(text, source), now);
    expect(ad.headline).toBe('$4,199.95 Buy It Now');
    expect(citation(ad, matched)).toContain('$4,199.95 Buy It Now');
    expect(readingList([clip(ad)])).toContain('$4,199.95 Buy It Now');
    expect(matched?.detail).toBe('The engine is bad and needs to be replaced.');
    expect(matched?.text).toBe(matched?.detail);
    for (const change of [{ source_observation_id: id(77) }, { source_url: ad.url + '?extra' },
      { extraction_method: 'ebay_browse_search_v1' }]) {
      expect(descriptionFor(ad, history(text, { ...source, ...change }), now)).toBeNull();
    }
  });


  it('requires the ad observation and URL and never relabels a record time as a capture', () => {
    const ad = readClassified(classified(1), now)!;
    const source = { source_observation_id: ad.row.observation_id, source_url: ad.url,
      source_captured_at: null, extraction_method: 'html_parse', confidence: 0.45 };
    const text = 'Has not run since 1981.\nCall about this project at 555 555 0100.\nBarn stored.';
    const excerpt = descriptionFor(ad, history(text, source), now);
    expect(excerpt).toMatchObject({ text: 'Has not run since 1981. … Barn stored.', captured: null, confidence: 0.45 });
    expect(citation(ad, excerpt)).toContain('Capture time unknown');
    expect(descriptionFor(ad, history('Stored at 222 Main St. Off the road since 1990.', source), now)?.text)
      .toBe('Off the road since 1990.');
    expect(descriptionFor(ad, history('Project car 555 – five five five – 0100.', source), now)).toBeNull();
    for (const change of [{ source_observation_id: id(201) }, { source_url: classified(9).url }, { extraction_method: 'manual' }]) {
      expect(descriptionFor(ad, history(text, { ...source, ...change }), now)).toBeNull();
    }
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

  it('keeps already featured ads out of the shelf on a late auction response, but never revives expired terms', () => {
    const ads = readClassifieds([4, 5, 6, 7, 8].map(classified), [], now);
    const first = arrange([], ads, now);
    const opening = first.lead.map(f => f.key);
    const lots = readAuctions([lot(1)], now, now);
    const late = arrange(lots, ads, now, [], opening);
    expect(late.lead.map(f => f.key)).toEqual([...opening, lots[0].key]);
    expect(late.sections[0].items).toEqual(first.sections[0].items);
    const expired = arrange(lots, ads.slice(1), now, [], opening);
    expect(expired.lead.map(f => f.key)).toEqual([...opening.slice(1), lots[0].key]);
    expect(expired.sections[0].items).toEqual(first.sections[0].items);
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

  it('keeps mileage qualifications with an ask in the notebook, export and public citation', () => {
    for (const [odometer, expected] of [['broken', 'odometer broken'], ['rolled_over', '79,000 mi, rolled over']] as const) {
      const item = readClassified({ ...classified(4), odometer, listing_mileage: 79000 }, now)!;
      const saved = clip(item, 'Private question');
      const [page] = pagesFrom(JSON.stringify([saved]));
      for (const text of [page.receipt!.text, readingList([page]), citation(item, null)]) {
        expect(text).toContain(expected);
        expect(text).toContain('missing title');
        if (odometer === 'broken') expect(text).not.toContain('79,000');
      }
      expect(citation(item, null)).not.toContain('Private question');
      expect(readingList([page])).not.toContain('#listing-');
    }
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
