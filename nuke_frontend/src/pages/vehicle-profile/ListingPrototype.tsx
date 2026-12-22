import React from 'react';
import type { listingPrototype } from './listedPrototype';

export function ListingPrototype({ claim }: { claim: NonNullable<ReturnType<typeof listingPrototype>> }) {
  return <span className="vp-listed-chassis">
    <strong>Manufacturer prototype</strong>
    <span>The listing identifies a {claim.donor} donor. The prototype’s year and VIN remain unverified.</span>
    <a href={claim.listing} target="_blank" rel="noopener noreferrer"
      aria-label="Read the prototype’s ownership history on Cars & Bids">Cars &amp; Bids ↗</a>
  </span>;
}
