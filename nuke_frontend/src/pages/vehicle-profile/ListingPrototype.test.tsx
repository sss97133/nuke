// @vitest-environment jsdom
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, it, expect } from 'vitest';
import { ListingPrototype } from './ListingPrototype';
import { listingPrototype } from './listedPrototype';

const listing = 'https://carsandbids.com/auctions/3xYp1AxQ/example-prototype';
const title = 'Example Roadster Concept';
const marker = { title, make: 'Example', model: 'Roadster', donor_year: 1991,
  donor_statement: 'using a 1991 Example Roadster donor vehicle', listing_vin: 'DELIBERATELY_HIDDEN' };
const meta = { platform: 'carsandbids', from_cache: true, manufacturer_prototype: marker };
const vehicle = { id: 'one', year: null, vin: null, is_public: true, listing_kind: 'vehicle', status: 'active',
  deleted_at: null, merged_into_vehicle_id: null, listing_url: listing, discovery_url: listing.toLowerCase() + '/',
  make: marker.make, model: marker.model, discovery_source: 'cars-and-bids', import_metadata: meta, listing_title: title };

describe('source-bound prototype identity', () => {
  it('credits the named donor, links to the case-sensitive lot and keeps its serial out of the notice', () => {
    const claim = listingPrototype(vehicle);
    expect(claim).toEqual({ listing, donor: '1991 Example Roadster' });
    const output = document.createElement('div');
    output.innerHTML = renderToStaticMarkup(<ListingPrototype claim={claim!} />);
    expect(output.querySelector('a')?.href).toBe(listing);
    expect(output.textContent).toContain('1991 Example Roadster donor');
    expect(output.textContent).toContain('year and VIN remain unverified');
    expect(output.outerHTML).not.toContain(marker.listing_vin);
  });

  it('drops the note if the record gains an identity or its source no longer agrees', () => {
    for (const change of [{ id: '' }, { year: 1991 }, { vin: 'CHASSIS' }, { deleted_at: 'yesterday' },
      { merged_into_vehicle_id: 'two' }, { is_public: false }, { listing_kind: 'parts' }, { status: 'pending' },
      { discovery_source: 'bat' }, { make: 'Other' }, { model: 'Coupe' }, { listing_title: 'Other' },
      { discovery_url: listing + '2' }, { listing_url: listing + '?a=2' }, { listing_url: 'https://example.com' },
      { import_metadata: null }, { import_metadata: { ...meta, from_cache: false } },
      { import_metadata: { ...meta, platform: 'bat' } }]) {
      expect(listingPrototype({ ...vehicle, ...change })).toBeNull();
    }
  });

  it('requires an exact donor statement and a real year in the retained marker', () => {
    for (const changed of [null, [], {}, 'prototype', { ...marker, donor_year: '1991' },
      { ...marker, donor_year: 1992 }, { ...marker, donor_statement: '' }, { ...marker, title: 'Other' }]) {
      expect(listingPrototype({ ...vehicle, import_metadata: { ...meta, manufacturer_prototype: changed } })).toBeNull();
    }
  });
});
