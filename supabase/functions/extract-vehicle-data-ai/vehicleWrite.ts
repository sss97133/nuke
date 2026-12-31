/**
 * The vehicles write of extract-vehicle-data-ai: find the vehicle, then gap-fill it or create it.
 *
 * It lives apart from the request handler so a test can hand it a stubbed client and read what it writes
 * and what it returns. The handler returns a failed write to its caller as an error response. A write
 * that creates nothing never answers success with no vehicle: a refused insert, an insert that returns
 * no row, and a client that throws all come back as { ok: false }.
 */
import { normalizeVehicleFields, normalizeVin } from '../_shared/normalizeVehicle.ts'
import { listingPriceColumns, listingStateColumns, listingStateRefresh, type ListingStateColumns } from './priceColumns.ts'

export const EXTRACTOR_VERSION = 'extract-vehicle-data-ai:1.9'
import { insertRefusal } from './insertRefusal.ts'

/** The slice of the supabase-js client this write uses. */
export interface VehicleWriteClient {
  // deno-lint-ignore no-explicit-any
  from(table: string): any
}

export interface VehicleWriteLog {
  log(message: string): void
  error(message: string): void
}

export interface VehicleWriteInput {
  /** The extraction. normalizeVehicleFields cleans it in place, and the caller's observation write reads the cleaned object. */
  // deno-lint-ignore no-explicit-any
  normalized: Record<string, any>
  url: string
  /** The `source` the caller sent, if any. */
  source?: string | null
  /** The slug derived from the URL's hostname. */
  sourceSlug?: string | null
  /** The page's schema.org offer price when the page is an auction that does not present it as an ask (pageFacts.declaredAskFor). */
  auctionOfferNotAsk?: number | null
  /** The VIN or chassis number the page's spec table states (pageFacts.pageTableVin), used when the model returned none. */
  pageVin?: string | null
}

export type VehicleWriteResult =
  | { ok: true; vehicleId: string; action: 'created' | 'gap_filled'; filled: string[]; gapFillError: string | null; otherListing?: boolean; recordedSale?: boolean }
  | { ok: false; status: number; body: Record<string, unknown> }

/**
 * Columns that describe one listing, not the car. When the vehicle found is another listing of the same car (its own
 * listing_url or discovery_url is a different page: the VIN-holder case), none of these are written to it. The values
 * stay in this page's listing observation. Physical spec columns (drivetrain, engine, trim...) still gap-fill: same VIN,
 * same car. extractor_version is here because it marks the row as this extractor's, and listingStateRefresh then
 * treats its price columns as ours to correct (2026-12-16: an ACC re-run wrote ACC bids onto 25 eBay/Mecum/BaT rows).
 */
export const LISTING_FIELDS = new Set([
  'asking_price', 'high_bid', 'current_bid', 'price', 'sale_status', 'sale_price', 'sold_price', 'auction_outcome',
  'winning_bid', 'discovery_source', 'discovery_url', 'listing_url', 'listing_title', 'listing_source', 'source',
  'profile_origin', 'extractor_version',
])

/** The page's address without a link title glued on behind it (`https://… "title"`): a URL holds no whitespace. */
export const pageUrl = (raw: string): string => raw.trim().split(/\s+/)[0]

const sameListing = (a: unknown, b: string) =>
  typeof a === 'string' && pageUrl(a).replace(/\/+$/, '').toLowerCase() === pageUrl(b).replace(/\/+$/, '').toLowerCase()

/** The row is another listing: it names a listing page and that page is not this one. */
/** Price columns a relist must not write onto a vehicle whose sale is recorded. */
export const RELIST_PRICE_FIELDS = new Set(['asking_price', 'high_bid', 'current_bid', 'price'])

export function isOtherListing(row: Record<string, unknown> | null | undefined, url: string): boolean {
  if (!row || !url) return false
  const own = [row.listing_url, row.discovery_url].filter((v) => typeof v === 'string' && v.trim() !== '')
  if (own.length === 0) return false
  return !own.some((v) => sameListing(v, url))
}

export async function writeVehicle(
  client: VehicleWriteClient,
  { normalized, url: givenUrl, source, sourceSlug, auctionOfferNotAsk, pageVin }: VehicleWriteInput,
  log: VehicleWriteLog = console,
): Promise<VehicleWriteResult> {
  const url = givenUrl ? pageUrl(givenUrl) : givenUrl
  try {
    // Find the vehicle this listing already is, then by VIN. The URL comes first: a vehicle that holds this
    // listing_url or discovery_url IS this listing. Looking the VIN up first sent a re-run of an ACC lot to an older
    // vehicle of the same car from another source (2026-12-16: 25 ACC rows were left unrepaired that way, and the
    // other-source vehicles were gap-filled from the ACC page). The VIN lookup only applies when no URL match exists.
    // A vehicle another writer created holds listing_url without discovery_url, and an insert for it dies on
    // idx_vehicles_listing_url_unique (23505): so the URL lookup covers both columns, and a refused insert looks again (below).
    // A row stored before URLs were cut at the first space, and its queue row, still hold the address as given.
    const findByUrl = async (): Promise<{ id: string } | null> =>
      (await findByAddress(url)) ?? (givenUrl !== url ? await findByAddress(givenUrl) : null)
    const findByAddress = async (url: string): Promise<{ id: string } | null> => {
      if (!url) return null
      const { data: byDiscovery } = await client.from('vehicles').select('id').eq('discovery_url', url).limit(1).maybeSingle()
      if (byDiscovery) return byDiscovery
      const { data: byListing } = await client.from('vehicles').select('id').eq('listing_url', url).is('deleted_at', null).limit(1).maybeSingle()
      if (byListing) return byListing
      // The queue row for this URL may already name the vehicle it landed as.
      const { data: queued } = await client.from('import_queue').select('vehicle_id').eq('listing_url', url).limit(1).maybeSingle()
      if (queued?.vehicle_id) {
        const { data: named } = await client.from('vehicles').select('id').eq('id', queued.vehicle_id).is('deleted_at', null).limit(1).maybeSingle()
        if (named) return named
      }
      return null
    }
    const findByVin = async (): Promise<{ id: string } | null> => {
      const key = vinKey()
      if (key) {
        const { data } = await client.from('vehicles').select('id').eq('vin', key).is('deleted_at', null).limit(1).maybeSingle()
        if (data) return data
      }
      return null
    }
    // 1.9: a chassis number of 6 to 10 characters is a VIN too (normalizeVin accepts 6 to 17). The >= 11 floor skipped
    // the lookup for classics, so a new lot whose chassis number another vehicle held was never matched to it.
    const vinKey = (): string | null => {
      const v = typeof normalized.vin === 'string' ? normalized.vin.trim().toUpperCase() : ''
      return v.length >= 6 ? v : null
    }
    const findExisting = async (): Promise<{ id: string } | null> => (await findByUrl()) ?? (await findByVin())
    // After a refused insert the VIN holder is the vehicle to resolve to, as before.
    const findAfterRefusal = async (): Promise<{ id: string } | null> => (await findByVin()) ?? (await findByUrl())
    let existing = await findExisting()
    // 1.9: no vehicle holds this URL. When the model gave no VIN, the page's own spec-table VIN decides whether this car
    // is already a vehicle (2026-12-16: ACC lots 795a7cfc and c63a58f4 were inserted vin-less, e3bbace9 and 8706ca64,
    // while 771a72a8 and ca821f92 held their chassis numbers).
    if (!existing && !vinKey() && pageVin) {
      const fromPage = normalizeVin(pageVin)
      if (fromPage) {
        normalized.vin = fromPage
        existing = await findByVin()
        if (existing) log.log('[extract-vehicle-data-ai] VIN ' + fromPage + ' read from the page spec table; resolves to vehicle ' + existing.id)
      }
    }

    // Normalize make/model/transmission/drivetrain/VIN via shared canonical layer
    normalizeVehicleFields(normalized)

    // Amounts sorted by kind (priceKinds.resolveListing) when the caller has them; otherwise the legacy ask-only rule.
    const priceColumns = normalized.listing_prices
      ? listingStateColumns(normalized.listing_prices)
      : listingPriceColumns(normalized)

    // deno-lint-ignore no-explicit-any
    const vehiclePayload: Record<string, any> = {
      year: normalized.year,
      make: normalized.make,
      model: normalized.model || null,
      series: normalized.series || null,
      trim: normalized.trim || null,
      vin: normalized.vin || null,
      mileage: normalized.mileage || null,
      color: normalized.exterior_color || normalized.color || null,
      interior_color: normalized.interior_color || null,
      transmission: normalized.transmission || null,
      drivetrain: normalized.drivetrain || null,
      engine_type: normalized.engine || null,
      body_style: normalized.body_style || null,
      // A price on an arbitrary page is an ask: asking_price only. This extractor never writes sale_price;
      // sold_price stays in the extraction and its observation. See priceColumns.ts.
      ...priceColumns,
      description: normalized.description?.slice(0, 5000) || null,
      discovery_url: url,
      listing_url: url,
      // Provenance: hostname-derived slug (e.g. 'craigslist', 'hemmings') — never 'unknown'
      source: sourceSlug || source || 'ai_extraction',
      discovery_source: source || sourceSlug || 'ai_extraction',
      profile_origin: source || 'ai_extraction',
      // Scraped page = third-party testimony, not an owner claim
      // (matches scripts/import-fb-saved.mjs; vehicles_entry_type_check allows:
      //  owner_claim | contributor_data | title_verified | disputed)
      entry_type: 'contributor_data',
      // 1.3 (2026-07-02): gap-fill-only updates, domain-derived observation
      // platform, no-DELETE image dedupe (DNA audit §IV)
      // 1.4 (2026-12-14): amounts sorted by kind, sold/ended pages land with their state, URL duplicates resolve
      // 1.5 (2026-12-15): the legacy price column is no longer gap-filled from observations; a bid stored in it is cleared on re-run
      // 1.6 (2026-12-16): table rows reach the model; an auction page's schema.org offer is not an ask and is cleared on re-run
      // 1.7 (2026-12-16): a vehicle holding this listing URL (or named by its queue row) is matched before the VIN
      // 1.8 (2026-12-16): a gap-fill refused because another vehicle holds the VIN is retried without the VIN; a vehicle
      // that is another listing of the car (VIN holder) gets spec fields only, never this page's listing fields
      extractor_version: EXTRACTOR_VERSION,
      status: 'active',
    }

    // Gap-fill an existing vehicle, and refresh the listing-state columns this extractor owns.
    const applyToExisting = async (vehicleId: string): Promise<VehicleWriteResult> => {
      // GAP-FILL ONLY (Tetris discipline — _shared/batUpsertWithProvenance.ts):
      // fetch the existing row and fill only columns that are currently NULL.
      // Re-extractions never overwrite existing values. (2026-07-02 DNA audit:
      // the old loop checked only the NEW value for null, so it clobbered
      // existing columns despite its own comment.)
      // entry_type is set at record creation only — never downgrade an existing
      // owner_claim/title_verified vehicle to contributor_data on re-extraction.
      // sale_price is never gap-filled: this extractor does not write a sale.
      const { data: existingRow } = await client
        .from('vehicles')
        .select('*')
        .eq('id', vehicleId)
        .maybeSingle()
      // deno-lint-ignore no-explicit-any
      const updates: Record<string, any> = {}
      const otherListing = isOtherListing(existingRow, url)
      // 1.9: a recorded sale stays as recorded. A later relist of the same URL (ACC Riviera d5477b67: sold 9,660, then
      // Buy It Now at 12,900 on the same page) is testimony on the observation only: no ask or bid from it is written.
      const recordedSale = Boolean(existingRow) && (existingRow.sale_status === 'sold' || existingRow.auction_outcome === 'sold')
      if (recordedSale) log.log('[extract-vehicle-data-ai] ' + vehicleId + ' has a recorded sale; a later listing ask and bid stay in the observation')
      if (otherListing) log.log(`[extract-vehicle-data-ai] ${vehicleId} is another listing of this car; spec fields only, listing fields stay in the observation`)
      if (existingRow) {
        for (const [key, val] of Object.entries(vehiclePayload)) {
          if (val === null || key === 'discovery_url' || key === 'status' || key === 'entry_type' || key === 'sale_price') continue
          if (otherListing && LISTING_FIELDS.has(key)) continue
          if (recordedSale && RELIST_PRICE_FIELDS.has(key)) continue
          if (existingRow[key] === null || existingRow[key] === undefined) {
            updates[key] = val
          }
        }
        if (normalized.listing_prices && !otherListing && !recordedSale) Object.assign(updates, listingStateRefresh(existingRow, priceColumns as ListingStateColumns, vehiclePayload.extractor_version, {
          storedAskIsAuctionOffer: Boolean(auctionOfferNotAsk) && Number(existingRow.asking_price) === auctionOfferNotAsk,
        }))
      }
      const attempted = Object.keys(updates)
      let gapFillError: string | null = null
      if (attempted.length > 0) {
        try {
          const { error } = await client.from('vehicles').update(updates).eq('id', vehicleId)
          if (error) gapFillError = error.message || 'the update failed without a message'
        } catch (e) {
          gapFillError = e instanceof Error ? e.message : String(e)
        }
      }
      // 1.8: the update is one statement, so a VIN that another vehicle already holds (the same car listed by another
      // source) refused the whole gap-fill, price refresh included (2026-12-16: all 25 ACC rows that 1.7 now matched
      // by URL). The VIN stays on the vehicle that holds it; the rest of this row's update is written without it.
      if (gapFillError && 'vin' in updates && /VIN or chassis identifier .* already exists on vehicle|vin/i.test(gapFillError)
          && /already exists|duplicate key/i.test(gapFillError)) {
        const { vin: _heldVin, ...withoutVin } = updates
        log.log(`[extract-vehicle-data-ai] VIN already held by another vehicle; gap-filling ${vehicleId} without it`)
        gapFillError = null
        if (Object.keys(withoutVin).length > 0) {
          try {
            const { error } = await client.from('vehicles').update(withoutVin).eq('id', vehicleId)
            if (error) gapFillError = error.message || 'the update failed without a message'
          } catch (e) {
            gapFillError = e instanceof Error ? e.message : String(e)
          }
        }
        if (!gapFillError) attempted.splice(attempted.indexOf('vin'), 1)
      }
      if (gapFillError) {
        log.error(`[extract-vehicle-data-ai] Gap-fill failed for ${vehicleId}: ${gapFillError}`)
      } else {
        log.log(`[extract-vehicle-data-ai] Gap-filled ${attempted.length} NULL fields on existing vehicle: ${vehicleId}`)
      }
      return { ok: true, vehicleId, action: 'gap_filled', filled: gapFillError ? [] : attempted, gapFillError, otherListing, recordedSale }
    }
    if (existing) return await applyToExisting(existing.id)

    const { data: inserted, error: insertErr } = await client
      .from('vehicles')
      .insert(vehiclePayload)
      .select('id')
      .maybeSingle()
    if (insertErr) {
      // A unique index refused the row: another vehicle already holds this VIN or URL. Resolve to that vehicle.
      // Never merge and never mint a second one.
      if (insertErr.code === '23505') {
        const holder = await findAfterRefusal()
        if (holder) {
          log.log(`[extract-vehicle-data-ai] Insert hit a unique index; resolved to existing vehicle ${holder.id}`)
          return await applyToExisting(holder.id)
        }
      }
      log.error(`[extract-vehicle-data-ai] Vehicle insert failed: ${insertErr.message}`)
      const refusal = insertRefusal(insertErr, normalized, url)
      return { ok: false, status: refusal.status, body: refusal.body }
    }
    if (!inserted?.id) {
      log.error('[extract-vehicle-data-ai] Vehicle insert failed: the insert returned no row and no error')
      const refusal = insertRefusal({ message: 'the insert returned no row and no error' }, normalized, url)
      return { ok: false, status: refusal.status, body: refusal.body }
    }
    log.log(`[extract-vehicle-data-ai] Created vehicle: ${inserted.id}`)
    return { ok: true, vehicleId: inserted.id, action: 'created', filled: [], gapFillError: null }
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e)
    log.error(`[extract-vehicle-data-ai] Vehicle write threw: ${message}`)
    const refusal = insertRefusal({ message: `the write threw: ${message}` }, normalized, url)
    return { ok: false, status: 500, body: refusal.body }
  }
}
