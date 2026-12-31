// @vitest-environment jsdom
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, it, expect, vi } from 'vitest';
import type { FieldProvenance } from './hooks/useFieldProvenance';
import { ListingChassis, listingChassis } from './ListingChassis';

vi.mock('./hooks/useFieldProvenance', () => ({ useFieldProvenance: vi.fn() }));

const listing = 'https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe';
const car = { id: 'one', year: 1972, vin: null, is_public: true, listing_kind: 'vehicle',
  deleted_at: null, merged_into_vehicle_id: null, listing_url: listing, discovery_url: listing + '/' };
const value = { value: 'CZ572081', value_norm: 'CZ572081', independent_sources: 1, citations: 1, images: 0,
  text_sources: ['carsandbids'], current_chassis_listing: listing, evidence_mix: { listing_text: 1 }, rule_flags: ['no_rule'] };
const consensus = { method: 'identifier_consensus_v1', kind: 'vin', status: 'weak', canonical_value: null,
  values: [value], shared_with_vehicles: 0, citation_summary: '1 source: carsandbids text' };
const report: FieldProvenance = {
  field: 'vin', vehicle_id: car.id, value: null, inline_source: null, source_image_url: null, observations: [], evidence: [],
  coverage: { status: 'complete_current_reader', contract: 'field_provenance_aggregate_cap_v1', collectionRowLimit: 1000,
    scanRowsBounded: false, responseBytesBounded: false },
  identifier_consensus: consensus,
};

describe('a single listed chassis', () => {
  it('keeps the identity unresolved and the vehicle listing accessible', () => {
    const claim = listingChassis(car, report)!;
    expect(claim).toEqual({ vehicleId: car.id, listing, number: value.value, shared: 0, outsideRange: false });
    const output = document.createElement('div');
    output.innerHTML = renderToStaticMarkup(<ListingChassis claim={claim} />);
    expect(output.textContent).toContain('Reported chassis CZ572081');
    expect(output.textContent).toContain('VIN unverified');
    expect(output.querySelector('a')?.href).toBe(listing);
    expect(output.querySelector('a')?.rel).toContain('noopener');
    expect(output.textContent).not.toContain('Same number');
  });

  it('shows an explicit range match as listing testimony with an unverified VIN', () => {
    const matched = { ...value, value: '365000123', value_norm: '365000123',
      current_chassis_rule: 'in_range', rule_flags: null };
    const claim = listingChassis(car, { ...report, identifier_consensus: { ...consensus, values: [matched] } })!;
    expect(claim).toEqual({ vehicleId: car.id, listing, number: '365000123', shared: 0, outsideRange: false });
    const text = renderToStaticMarkup(<ListingChassis claim={claim} />);
    expect(text).toContain('VIN unverified');
    expect(text).toContain('Reported chassis');
    expect(text).not.toContain('Outside the expected range');
  });

  it('keeps cross-profile and range warnings visible without resolving a conflict', () => {
    const claim = listingChassis(car, { ...report, identifier_consensus: { ...consensus,
      shared_with_vehicles: 1, values: [{ ...value, rule_flags: ['out_of_range'] }] } })!;
    const text = renderToStaticMarkup(<ListingChassis claim={claim} />);
    expect(text).toContain('Same number on 1 other record');
    expect(text).toContain('Outside the expected range');
    expect(text).toContain('VIN unverified');
  });

  it('rejects private, retired, unrelated, modern and already identified profiles', () => {
    for (const change of [
      { is_public: false }, { listing_kind: 'non_vehicle_item' }, { deleted_at: 'yesterday' },
      { merged_into_vehicle_id: 'two' }, { year: 1981 }, { year: null }, { vin: 'EXISTING' },
      { discovery_url: listing + '-different' }, { id: 'other' },
      ...['javascript:bad()', listing.replace('.com', '.com.invalid'), listing + '?other=yes', listing.replace('auctions', 'search')]
        .map(url => ({ listing_url: url, discovery_url: url })),
    ]) expect(listingChassis({ ...car, ...change }, report)).toBeNull();
  });

  it('refuses withheld, capped, conflicting, mixed or incomplete source readings', () => {
    const bad: Partial<FieldProvenance>[] = [
      { field: 'model' }, { value: 'CURRENT' }, { withheld: true }, { coverage: undefined },
      { inline_source: 'another listing' }, { source_image_url: 'https://example.test/plate.jpg' },
      { evidence: [{ source: 'other', value: 'different', source_type: 'owner', confidence: null,
        verified: null, image_id: null, at: null }] },
      { coverage: { ...report.coverage!, status: 'refused_input_limit' } }, { identifier_consensus: null },
    ];
    for (const change of bad) expect(listingChassis(car, { ...report, ...change })).toBeNull();
    for (const change of [
      { method: 'different' }, { status: 'resolved' }, { status: 'conflict' }, { shared_with_vehicles: -1 },
      { kind: 'engine' }, { canonical_value: 'EXISTING' }, { values: [] }, { values: [value, value] },
    ]) expect(listingChassis(car, { ...report, identifier_consensus: { ...consensus, ...change } })).toBeNull();
    for (const change of [
      { citations: 2 }, { images: 1 }, { independent_sources: 2 }, { text_sources: ['other'] },
      { current_chassis_listing: undefined }, { current_chassis_listing: listing.toLowerCase() },
      { current_chassis_listing: listing.replace('3xYp1AxQ', '3xYp1AxR') },
      { value: 'X', value_norm: 'X' }, { value: '000000', value_norm: '000000' }, { value_norm: 'CHANGED' },
      { evidence_mix: { photo_text: 1 } }, { rule_flags: null }, { rule_flags: ['unfamiliar'] },
      { current_chassis_rule: 'unfamiliar', rule_flags: null }, { current_chassis_rule: 'in_range' },
      { current_chassis_rule: 'in_range', rule_flags: [] }, { current_chassis_rule: 'in_range', rule_flags: ['out_of_range'] },
      { current_chassis_rule: 'in_range', rule_flags: null, current_chassis_listing: listing.toLowerCase() },
    ]) expect(listingChassis(car, { ...report, identifier_consensus: { ...consensus, values: [{ ...value, ...change }] } })).toBeNull();
  });
});
