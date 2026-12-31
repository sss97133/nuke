import { refuseShortChassis, shortChassisClash, shortChassisJoin } from '../_shared/shortChassis.ts'
import { findVinHolder } from '../_shared/vinHolder.ts'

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

/**
 * The vehicle a lot resolves to after its insert was refused on the number, or null when no live car holds it.
 *
 * A 17-character VIN names one car. A shorter number does not, so the lot joins the holder only when year, make and model
 * agree; otherwise the pair is filed for relinking and this throws, so the lot is on no vehicle. Before 2026-12-24 the number
 * alone was enough: a fiberglass 1932 Ford roadster was put on a steel-bodied coupe with the same state-issued number.
 */
// deno-lint-ignore no-explicit-any
export async function resolveVinRefusal(db: any, error: { code?: string | null; message?: string; details?: string | null }, lot: { url: string; year?: number | null; make?: string | null; model?: string | null; vin?: string | null }): Promise<string | null> {
  const { namedVehicleId } = vinDuplicateRefusal(error)
  const vin = lot.vin?.trim() ?? ''
  if (vin.length === 17) {
    if (namedVehicleId) return namedVehicleId
    const holder = await findVinHolder(db, vin)
    if (holder.kind === 'error') throw new Error(`vin lookup failed: ${holder.message}`)
    return holder.kind === 'live' ? holder.id : null
  }
  if (!vin) return null
  // The refusal carries the make as the database stored it, which can be spelled differently from the lot's.
  const join = await shortChassisJoin(db, { year: lot.year, make: shortChassisClash(error)?.make ?? lot.make, model: lot.model, vin }, namedVehicleId)
  if (join?.why) throw new Error(await refuseShortChassis(db, { url: lot.url, raised_by: 'extract-hagerty-listing', vin }, join))
  return join?.id ?? null
}
