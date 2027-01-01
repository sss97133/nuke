import { describe, expect, it } from 'vitest';
import { moneyAmounts } from './lib/cohortReport';
import {
  buildVehicleReport,
  fixtureMoney,
  parseGallery,
  parseSoldEvent,
  parseVehicleIdentity,
  parseVehicleListing,
  parseVehicleReport,
  parseVehicleSales,
  qualifyVehicleReportRow,
  soldUsd,
  vehicleSaleAnswer,
} from './lib/vehicleReport';
import { soldAnswer, withSoldAnswer } from './lib/vehicleSoldPrice';

const VEH = 'a90c008a-3379-41d8-9eb2-b4eda365d74c';
const OTHER = '11111111-1111-4111-8111-111111111111';

const VEHICLE = {
  id: VEH,
  year: 1983,
  make: 'GMC',
  model: 'K2500',
  trim: 'Sierra Classic',
  vin: '1GTGC24M0DJ123456',
  color: 'Red',
  transmission: 'Automatic',
  mileage: 88400,
  sale_price: 31000,
  nuke_estimate: 45000,
  listing_url: 'https://bringatrailer.com/listing/1983-gmc-k2500/',
  updated_at: '2026-11-20T12:00:00Z',
  description: 'A documented K2500.',
};

const SOLD = {
  id: 'evt-1',
  event_status: 'sold',
  final_price: 27500,
  currency_code: 'USD',
  sold_at: '2026-10-02T18:00:00Z',
  source_platform: 'Bring a Trailer',
  source_url: 'https://bringatrailer.com/listing/1983-gmc-k2500/',
  price_verification: 'verified',
  sale_truth_role: 'primary',
};

const TERMINAL = {
  resolved: true,
  price_distribution: { populated: true, median: 57208, n: 105, min: 12000, max: 90000, observed_at: '2026-11-20T00:00:00Z' },
  comps: {
    populated: true,
    rows: [
      {
        vehicle_id: OTHER, year: 1983, make: 'GMC', model: 'K2500', trim: null,
        sale_price: 64000, miles: 42000, platform: 'Bring a Trailer',
        sold_date: '2026-09-01', listing_url: 'https://bringatrailer.com/listing/other/',
      },
      {
        vehicle_id: VEH, year: 1983, make: 'GMC', model: 'K2500', trim: 'Sierra Classic',
        sale_price: 27500, miles: 88400, platform: 'Bring a Trailer',
        sold_date: '2026-10-02', listing_url: 'https://bringatrailer.com/listing/1983-gmc-k2500/',
      },
    ],
  },
};

describe('soldUsd and parseSoldEvent', () => {
  it('keeps USD, converts non-USD only with fx_to_usd, and drops unsold or unverified rows', () => {
    expect(soldUsd({ final_price: 100, currency_code: 'USD' })).toBe(100);
    expect(soldUsd({ final_price: 100, currency_code: 'GBP', fx_to_usd: 1.3 })).toBe(130);
    expect(soldUsd({ final_price: 100, currency_code: 'GBP' })).toBeNull();
    expect(soldUsd({ final_price: 0, currency_code: 'USD' })).toBeNull();
    expect(parseSoldEvent({ ...SOLD, event_status: 'ended' })).toBeNull();
    expect(parseSoldEvent({ ...SOLD, price_verification: 'unverified' })).toBeNull();
    expect(parseSoldEvent({ ...SOLD, price_verification: 'contradicted' })).toBeNull();
    expect(parseSoldEvent({ ...SOLD, sale_truth_role: 'duplicate' })).toBeNull();
    expect(parseSoldEvent({ ...SOLD, source_url: 'javascript:alert(1)' })?.source_url).toBeNull();
    expect(parseSoldEvent(SOLD)?.price).toBe(27500);
    expect(parseSoldEvent(SOLD)?.sold_date).toBe('2026-10-02');
  });
});

describe('buildVehicleReport', () => {
  it('does not treat vehicles.sale_price or nuke_estimate as a sale', () => {
    const page = buildVehicleReport(VEHICLE, [], null);
    expect(page).not.toBeNull();
    expect(page!.title).toBe('1983 GMC K2500 Sierra Classic | Nuke');
    expect(page!.path).toBe(`/vehicle/${VEH}`);
    expect(page!.body).toContain('<h1>1983 GMC K2500 Sierra Classic</h1>');
    expect(page!.body).toContain('No recorded sold event');
    expect(page!.body).toContain('1GTGC24M0DJ123456');
    expect(page!.body).toContain('88,400 miles');
    expect(page!.body).not.toContain('31,000');
    expect(page!.body).not.toContain('45,000');
    expect(page!.description).not.toContain('$31,000');
    expect(moneyAmounts(page!.body + page!.head + page!.description)).toEqual([]);
    expect(page!.head).toContain('"@type":"Vehicle"');
    expect(page!.head).toContain('"@type":"FAQPage"');
    expect(page!.head).not.toContain('"@type":"Offer"');
  });

  it('prints only sold-event and cohort fixture amounts, with source links', () => {
    const report = parseVehicleReport(VEHICLE, [SOLD], TERMINAL)!;
    const page = buildVehicleReport(VEHICLE, [SOLD], TERMINAL)!;
    expect(new Set(moneyAmounts(page.body + page.head + page.description))).toEqual(new Set(fixtureMoney(report)));
    expect(page.body).toContain('$27,500');
    expect(page.body).toContain('2026-10-02');
    expect(page.body).toContain('href="https://bringatrailer.com/listing/1983-gmc-k2500/"');
    expect(page.body).toContain('Median sale $57,208');
    expect(page.body).toContain('$64,000');
    expect(page.body).toContain(`href="https://nuke.ag/vehicle/${OTHER}"`);
    expect(page.body).not.toContain('31,000');
    expect(page.body).not.toContain('45,000');
    expect(page.body).toContain(`href="https://nuke.ag/cohort/gmc/k2500/1983"`);
    expect(vehicleSaleAnswer(report)).toContain('$27,500');
    expect(page.body).toContain('Record last updated 2026-11-20');
    expect(page.body).toContain('record clock, not a sale date');
  });

  it('omits amounts when the sales read failed, and does not use created_at as the event date', () => {
    const page = buildVehicleReport(VEHICLE, null, null)!;
    expect(page.body).toContain('could not be read');
    expect(page.body).toContain('does not fall back to vehicles.sale_price');
    expect(moneyAmounts(page.body + page.head + page.description)).toEqual([]);
    expect(parseSoldEvent({ ...SOLD, sold_at: null, ended_at: null, created_at: '2020-01-01T00:00:00Z' })?.sold_date).toBeNull();
  });

  it('drops identity fields that are empty and rejects a row with no id', () => {
    expect(parseVehicleIdentity({})).toBeNull();
    const bare = parseVehicleIdentity({ id: VEH, year: 1967, make: 'Chevrolet', model: 'Chevelle' })!;
    expect(bare.trim).toBeNull();
    expect(bare.vin).toBeNull();
    const page = buildVehicleReport({ id: VEH, year: 1967, make: 'Chevrolet', model: 'Chevelle' }, [], null)!;
    expect(page.body).not.toContain('<dt>VIN</dt>');
    expect(page.body).not.toContain('<dt>Mileage</dt>');
  });
});

const SVO_IMAGE = 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/vehicle-images/9cbb84df-c18a-4959-b9ed-7a820f3f6982/facebook_marketplace/1046328984496049.jpg';

// A freshly caught Marketplace car, shaped like vehicle 9cbb84df (1984 Ford
// Mustang, Facebook listing 1046328984496049): the vehicles row holds the
// photo, the listing URL and listing_location, but no trim, no description
// and no city/state; the asking price lives on the listing event.
const SVO = {
  id: '9cbb84df-c18a-4959-b9ed-7a820f3f6982',
  year: 1984,
  make: 'Ford',
  model: 'Mustang',
  trim: null,
  description: null,
  primary_image_url: SVO_IMAGE,
  listing_url: 'https://www.facebook.com/marketplace/item/1046328984496049',
  listing_location: 'Corpus Christi, TX',
  city: null,
  state: null,
  updated_at: '2026-12-24T04:51:11Z',
};

const SVO_LISTING = [{
  event_type: 'listing',
  event_status: 'active',
  source_platform: 'facebook_marketplace',
  source_url: 'https://www.facebook.com/marketplace/item/1046328984496049',
  buy_now_price: 6000,
  current_price: 6000,
  currency_code: 'USD',
  started_at: null,
  created_at: '2026-12-24T04:51:12Z',
  metadata: { source: 'finds-landing', listing_posted_at: '2026-12-24T03:54:06.000Z' },
}];

describe('the current listing on the vehicle page', () => {
  it('shows the car itself for a freshly caught Marketplace listing', () => {
    const report = parseVehicleReport(SVO, [], null, SVO_LISTING, [{ image_url: SVO_IMAGE, position: 0 }])!;
    const page = buildVehicleReport(SVO, [], null, SVO_LISTING, [{ image_url: SVO_IMAGE, position: 0 }])!;
    expect(page.title).toBe('1984 Ford Mustang | Nuke');
    expect(page.body).toContain(`<img src="${SVO_IMAGE}"`);
    expect(page.body).toContain('Asking price $6,000');
    expect(page.body).toContain('Listed on Facebook Marketplace');
    expect(page.body).toContain('Corpus Christi, TX');
    expect(page.body).toContain('Listed 2026-12-24');
    expect(page.body).toContain('href="https://www.facebook.com/marketplace/item/1046328984496049"');
    expect(page.body).toContain('No recorded sold event');
    expect(report.listing?.asking_price).toBe(6000);
    expect(report.listing?.posted_at).toBe('2026-12-24');
    expect(new Set(moneyAmounts(page.body + page.head + page.description))).toEqual(new Set(fixtureMoney(report)));
    expect(page.head).not.toContain('"@type":"Offer"');
  });

  it('never shows an auction current bid as an asking price', () => {
    const auction = [{
      event_type: 'listing', event_status: 'active', source_platform: 'bringatrailer',
      source_url: 'https://bringatrailer.com/listing/1983-gmc-k2500/',
      buy_now_price: null, current_price: 5000, currency_code: 'USD',
      started_at: '2026-12-01T00:00:00Z', created_at: '2026-12-01T00:00:00Z', metadata: null,
    }];
    expect(parseVehicleListing(auction)?.asking_price).toBeNull();
    const page = buildVehicleReport(VEHICLE, [], null, auction)!;
    expect(page.body).not.toContain('Asking price $');
    expect(page.body).not.toContain('5,000');
    expect(page.body).toContain('Listed on Bring a Trailer');
  });

  it('omits a non-USD asking price instead of showing it as dollars', () => {
    const gbp = [{ ...SVO_LISTING[0], buy_now_price: 6000, currency_code: 'GBP' }];
    expect(parseVehicleListing(gbp)?.asking_price).toBeNull();
    const page = buildVehicleReport(SVO, [], null, gbp)!;
    expect(page.body).not.toContain('Asking price $');
  });

  it('prefers an active listing over an ended one, and dedupes the gallery', () => {
    const rows = [
      { ...SVO_LISTING[0], event_status: 'ended', buy_now_price: 100 },
      { ...SVO_LISTING[0], event_status: 'active', buy_now_price: 6000 },
    ];
    expect(parseVehicleListing(rows)?.asking_price).toBe(6000);
    expect(parseGallery(SVO_IMAGE, [{ image_url: SVO_IMAGE }, { image_url: 'https://example.com/2.jpg' }]))
      .toEqual([SVO_IMAGE, 'https://example.com/2.jpg']);
    expect(parseVehicleListing(null)).toBeNull();
    expect(parseVehicleListing([])).toBeNull();
  });

  it('falls back to the listing-source link when no listing rows are passed', () => {
    const page = buildVehicleReport(SVO, [], null)!;
    expect(page.body).not.toContain('Asking price $');
    expect(page.body).not.toContain('Current listing');
    expect(page.body).toContain('Listing source');
    expect(page.body).toContain('Corpus Christi, TX');
  });
});

describe('parseVehicleSales', () => {
  it('sorts dated sales newest first and caps the list', () => {
    const rows = [
      { ...SOLD, id: 'old', sold_at: '2020-01-01T00:00:00Z', final_price: 10000 },
      { ...SOLD, id: 'new', sold_at: '2026-10-02T00:00:00Z', final_price: 27500 },
    ];
    expect(parseVehicleSales(rows)?.map((s) => s.price)).toEqual([27500, 10000]);
    expect(parseVehicleSales(null)).toBeNull();
  });
});

describe('sales as the page header reads them', () => {
  const row = (sale_price: number | null) => ({ ...VEHICLE, sale_price });
  const fact = (f: object) => [{ vehicle_id: VEH, outcome: 'sold', sold_amount: null, sold_on: null, sold_amount_from: null, ...f }];
  const page = (raw: number | null, facts: unknown, sold: unknown[], trust: unknown = null) => {
    const answer = soldAnswer(row(raw), facts, trust, sold);
    const report = parseVehicleReport(withSoldAnswer(row(raw), answer), sold, null, null, null, answer)!;
    return { report, page: buildVehicleReport(withSoldAnswer(row(raw), answer), sold, null, null, null, answer)! };
  };
  const all = (p: { body: string; head?: string; description: string }) => p.body + p.head + p.description;

  it('leaves the refused amount out everywhere, and says that one is held back', () => {
    const sold = { ...SOLD, final_price: 577500, sold_at: '2026-03-05T00:00:00Z', source_platform: 'gooding' };
    for (const trust of [{ sale_price: 577500, untrusted: true }, null]) {
      const { page: p } = page(577500, fact({}), [sold], trust);
      expect(all(p)).not.toContain('577,500');
      expect(p.body).toContain('does not pass Nuke');
      expect(p.body).not.toContain('is on the ledger yet');
    }
  });

  it('keeps another sale of a vehicle whose own amount is refused', () => {
    const { report, page: p } = page(577500, fact({}), [{ ...SOLD, id: 'bad', final_price: 577500 }, { ...SOLD, id: 'good', final_price: 318500 }], { sale_price: 577500, untrusted: true });
    expect(report.sales?.map((s) => s.id)).toEqual(['good']);
    expect(all(p)).not.toContain('577,500');
  });

  it('answers with the sale the header shows, and lists both sales', () => {
    const older = { ...SOLD, id: 'older', final_price: 18000, sold_at: '2021-04-02T00:00:00Z' };
    const { page: p } = page(18000, fact({ sold_amount: 18000, sold_on: '2021-04-02', sold_amount_from: 'sale_price' }), [SOLD, older]);
    expect(p.description).toContain('Last recorded sale $18,000 on 2021-04-02');
    expect(p.body).toContain('<li>$27,500 · 2026-10-02');
    expect(p.body).toContain('<li>$18,000 · 2021-04-02');
  });

  it('names the currency of a sale abroad, with dollars only where a rate is stored', () => {
    const gbp = { ...SOLD, final_price: 100000, currency_code: 'GBP' };
    // The event's own rate differs by a day, or is missing: the header's dollars are the ones on the page.
    for (const fx_to_usd of [1.3, 1.301, null]) {
      const withRate = page(100000, fact({ sold_amount: 130000, sold_on: '2026-10-02', sold_amount_from: 'sale_price' }), [{ ...gbp, fx_to_usd }]).page;
      expect(withRate.description).toContain('GBP 100,000 (about $130,000)');
      expect(withRate.body).toContain('<li>GBP 100,000 (about $130,000) · 2026-10-02');
      expect(all(withRate)).not.toContain('130,100');
    }
    const noRate = page(100000, fact({ sold_amount: 100000, sold_on: '2026-10-02', sold_amount_from: 'sale_price' }), [gbp]).page;
    expect(noRate.body).toContain('GBP 100,000');
    expect(all(noRate)).not.toContain('$100,000');
  });

  it('gives no amount for a vehicle that did not sell', () => {
    const { page: p } = page(22000, fact({ outcome: 'reserve_not_met' }), []);
    expect(all(p)).not.toContain('22,000');
    expect(p.body).toContain('No recorded sold event');
  });
});

describe('exact public typed claims, not flat mileage', () => {
  const claim = (key: string, value: string | number, url = VEHICLE.listing_url) => ({
    property_key: key, value, source_url: url, status: 'current_canonical_claim',
    source_observation_id: 'retained-claim', observation_id: 'canonical-claim',
    unit: key === 'mileage_miles' ? 'miles' : null,
    qualifiers: { claim_role: 'listing_claim', reading_role: 'odometer_display',
      true_mileage_status: 'unknown', value_is_approximate: key === 'mileage_miles',
      source_value: key === 'mileage_miles' ? 'The odometer shows 50 miles since refurbishment.' : 'Powered by a 455ci V8.' },
  });
  const typed = (claims: unknown[]) => [{ vehicle_id: VEH, typed_claims: claims }];
  it('uses the same listing witness, preserves flat values and avoids verified mileage JSON-LD', () => {
    const row = qualifyVehicleReportRow({ ...VEHICLE, mileage: 7000, engine_type: '6-Cylinder' },
      typed([claim('mileage_miles', 50), claim('engine_configuration', 'V8')]));
    expect(row.mileage).toBe(50);
    expect(row.retained_record_mileage).toBe(7000);
    expect(row.engine_type).toBe('V8');
    expect(row.retained_record_engine_type).toBe('6-Cylinder');
    const page = buildVehicleReport(row, [], null)!;
    expect(page.body).toContain('50 miles shown; total unknown');
    expect(page.body).toContain('since refurbishment');
    expect(page.body).toContain('V8');
    expect(page.body).not.toContain('6-Cylinder');
    expect(page.head).not.toContain('mileageFromOdometer');
  });
  it('withholds wrong-lot, ambiguous, failed, and non-listing typed claims', () => {
    for (const specs of [null, typed([claim('mileage_miles', 50, VEHICLE.listing_url.replace('k2500', 'other'))]),
      typed([claim('mileage_miles', 50), claim('mileage_miles', 51)]),
      typed([{ ...claim('mileage_miles', 50), qualifiers: { claim_role: 'record_metadata' } }])]) {
      const row = qualifyVehicleReportRow(VEHICLE, specs);
      expect(row.mileage_claim).toBeNull();
      expect(row.mileage_basis).toBe('retained_record_unassayed');
      const page = buildVehicleReport(row, [], null)!;
      expect(page.body).toContain('recorded; total unverified');
      expect(page.head).not.toContain('mileageFromOdometer');
    }
  });
  it('preserves case-sensitive native keys; strips only standard host and trailing slash variants', () => {
    const row = { ...VEHICLE, listing_url: 'https://carsandbids.com/auctions/AbCd0123/car/' };
    expect(qualifyVehicleReportRow(row, typed([claim('mileage_miles', 50, 'https://carsandbids.com/auctions/abcd0123/car')])).mileage_claim).toBeNull();
    expect(qualifyVehicleReportRow(row, typed([claim('mileage_miles', 50, 'https://www.carsandbids.com/auctions/AbCd0123/car')])).mileage).toBe(50);
  });
});
