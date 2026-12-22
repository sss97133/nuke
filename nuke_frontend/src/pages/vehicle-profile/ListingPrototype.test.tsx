// @vitest-environment jsdom
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, it, expect } from 'vitest';
import { ListingPrototype } from './ListingPrototype';
import { listingPrototype } from './listedPrototype';
import type { ProfileRead } from './profileDocument';

const listing = 'https://carsandbids.com/auctions/3xYp1AxQ/example-prototype';
const vehicle = { id: 'one', year: null, vin: null, is_public: true, listing_kind: 'vehicle', status: 'active',
  deleted_at: null, merged_into_vehicle_id: null, listing_url: listing, discovery_url: listing.toLowerCase() + '/',
  make: 'Example', model: 'Roadster' };
const source = { kind: 'listing', url: listing, listing_id: '3xYp1AxQ', observed_at: '2025-11-03T00:00:00Z',
  observation_id: 'deabd014-89b1-45f1-b12f-eaf0637aa1af' };
const marker = { method: 'cab_prototype_donor_v1', role: 'listing_claim', source,
  make: 'Example', model: 'Roadster', donor_year: 1991 };
const report = (prototype_donor: unknown = marker) => ({ vehicle_id: vehicle.id, viewer: 'anon',
  read_at: '2025-11-04T00:00:00Z', sections: [{ kind: 'masthead', identity_source: vehicle,
    year: null, make: vehicle.make, model: vehicle.model, prototype_donor }] } as ProfileRead);

describe('the profile reader’s prototype donor claim', () => {
  it('credits the named donor and links to the case-sensitive lot', () => {
    const claim = listingPrototype(vehicle, report({ ...marker, listing_vin: 'DELIBERATELY_HIDDEN' }));
    expect(claim).toEqual({ listing, donor: '1991 Example Roadster' });
    const output = document.createElement('div');
    output.innerHTML = renderToStaticMarkup(<ListingPrototype claim={claim!} />);
    expect(output.querySelector('a')?.href).toBe(listing);
    expect(output.textContent).toContain('1991 Example Roadster donor');
    expect(output.textContent).toContain('year and VIN remain unverified');
    expect(output.outerHTML).not.toContain('DELIBERATELY_HIDDEN');
  });

  it('drops the note if the record gains an identity or the reader retracts it', () => {
    for (const change of [{ id: 'another' }, { year: 1991 }, { vin: 'CHASSIS' }, { deleted_at: 'yesterday' },
      { make: 'Another' }, { model: 'Another' }, { merged_into_vehicle_id: 'other' }, { is_public: false },
      { listing_kind: 'non_vehicle_item' }, { discovery_url: listing + '2' }, { listing_url: 'https://example.com' }]) {
      expect(listingPrototype({ ...vehicle, ...change }, report())).toBeNull();
    }
    const stale = { ...vehicle, import_metadata: { manufacturer_prototype: marker } };
    expect(listingPrototype(stale, null)).toBeNull();
    expect(listingPrototype(stale, report(null))).toBeNull();
    expect(listingPrototype(stale, { ...report(), sections: [] })).toBeNull();
    expect(listingPrototype(stale, { ...report(), sections: [...report().sections, ...report().sections] })).toBeNull();
  });

  it('requires a dated listing observation from the qualified reader', () => {
    for (const changed of [null, [], {}, 'prototype', { ...marker, method: 'legacy' }, { ...marker, role: 'inferred' },
      { ...marker, donor_year: '1991' }, { ...marker, donor_year: 100 }, { ...marker, source: {} },
      ...[{ listing_id: '3xyp1axq' }, { observed_at: '' }, { url: 'https://example.com' }, { observation_id: 'missing' }]
        .map(patch => ({ ...marker, source: { ...source, ...patch } }))]) {
      expect(listingPrototype(vehicle, report(changed))).toBeNull();
    }
  });
});
