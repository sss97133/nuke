import React from 'react';
import { useFieldProvenance, type FieldProvenance } from './hooks/useFieldProvenance';
import type { Vehicle } from './types';

type Subject = Pick<Vehicle, 'id' | 'vin' | 'year' | 'listing_url' | 'discovery_url'
  | 'is_public' | 'listing_kind' | 'merged_into_vehicle_id' | 'deleted_at'>;

function currentListing(v: Subject | null | undefined) {
  if (!v?.id || v.vin || !v.is_public || v.deleted_at || v.merged_into_vehicle_id || v.listing_kind !== 'vehicle'
    || typeof v.year !== 'number' || !Number.isInteger(v.year) || v.year < 1886 || v.year >= 1981) return null;
  const url = v.listing_url?.replace(/\/$/, '');
  if (!url || !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url)
    || v.discovery_url?.replace(/\/$/, '').toLowerCase() !== url.toLowerCase()) return null;
  return url;
}

export type ChassisClaim = {
  vehicleId: string;
  number: string;
  listing: string;
  shared: number;
  outsideRange: boolean;
};

/** A single listing can tell us what was written. It cannot resolve the VIN. */
export function listingChassis(v: Subject | null | undefined, report: FieldProvenance | null | undefined): ChassisClaim | null {
  const listing = currentListing(v);
  if (!listing || !v || !report || report.vehicle_id !== v.id || report.field !== 'vin' || report.withheld
    || report.coverage?.contract !== 'field_provenance_aggregate_cap_v1'
    || report.coverage.status !== 'complete_current_reader' || report.value !== null
    || report.current_correction || report.inline_source || report.source_image_url
    || report.evidence?.length !== 0 || report.observations?.length !== 0 || report.image_observations?.length) return null;
  const c = report.identifier_consensus;
  if (!c || c.kind !== 'vin' || c.method !== 'identifier_consensus_v1' || c.status !== 'weak'
    || c.canonical_value !== null || !Array.isArray(c.values) || c.values.length !== 1
    || !Number.isSafeInteger(c.shared_with_vehicles) || c.shared_with_vehicles < 0) return null;
  const claim = c.values[0];
  if (!claim || typeof claim.value !== 'string' || claim.value !== claim.value_norm
    || !/^[A-Z0-9]{5,10}$/.test(claim.value) || !/\d/.test(claim.value) || /^0+$|X{5}/.test(claim.value)
    || claim.current_chassis_listing !== listing
    || claim.independent_sources !== 1 || claim.citations !== 1 || claim.images !== 0
    || claim.evidence_mix?.listing_text !== 1 || Object.keys(claim.evidence_mix).length !== 1
    || !Array.isArray(claim.text_sources) || claim.text_sources.length !== 1 || claim.text_sources[0] !== 'carsandbids') return null;
  // Missing warnings alone say nothing about whether a rule ran.
  const inRange = claim.current_chassis_rule === 'in_range' && claim.rule_flags === null;
  const flagged = claim.current_chassis_rule === undefined && Array.isArray(claim.rule_flags)
    && claim.rule_flags.length === 1 && ['no_rule', 'out_of_range'].includes(claim.rule_flags[0]);
  if (!inRange && !flagged) return null;
  return { vehicleId: v.id, number: claim.value, listing, shared: c.shared_with_vehicles,
    outsideRange: claim.rule_flags?.[0] === 'out_of_range' };
}

export function useListingChassis(v: Subject | null | undefined) {
  const read = useFieldProvenance(v && currentListing(v) ? v.id : '', 'vin');
  return read.isLoading || read.error ? null : listingChassis(v, read.data);
}

export function ListingChassis({ claim }: { claim: ChassisClaim }) {
  return <span className="vp-listed-chassis">
    <span>Reported chassis <strong>{claim.number}</strong></span>
    <span>VIN unverified · <a href={claim.listing} target="_blank" rel="noopener noreferrer"
      aria-label="Open this vehicle’s Cars & Bids listing">Cars &amp; Bids ↗</a></span>
    {claim.shared > 0 && <span className="vp-listed-chassis__caution">Same number on {claim.shared} other {claim.shared === 1 ? 'record' : 'records'}</span>}
    {claim.outsideRange && <span className="vp-listed-chassis__caution">Outside the expected range for this model</span>}
  </span>;
}
