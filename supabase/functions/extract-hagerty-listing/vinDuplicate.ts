/**
 * A vehicles insert refused because the VIN (or chassis identifier) is already on another live vehicle.
 *
 * Two shapes reach extract-hagerty-listing:
 * - the unique index: code 23505, 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"'
 * - the VIN guard trigger: 'VIN or chassis identifier 136177B176517 already exists on vehicle 500a546c-...'
 * A 23505 on another unique index (listing URL, source_listing_key) is not a VIN duplicate.
 */
export function vinDuplicateRefusal(err: { code?: string | null; message?: string | null } | null | undefined): { vinDuplicate: boolean; namedVehicleId: string | null } {
  const msg = err?.message ?? ''
  if (!err || !msg) return { vinDuplicate: false, namedVehicleId: null }
  const named = msg.match(/already exists on vehicle ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/i)?.[1] ?? null
  if (/VIN or chassis identifier .* already exists on vehicle/i.test(msg)) return { vinDuplicate: true, namedVehicleId: named }
  if (err.code === '23505' && /vin/i.test(msg) && !/listing_url|discovery_url|source_listing_key/i.test(msg)) return { vinDuplicate: true, namedVehicleId: named }
  return { vinDuplicate: false, namedVehicleId: null }
}
