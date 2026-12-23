// Save one RM Sotheby's lot: find the vehicle it already is, or create it, then write its auction episode.
//
// Moved out of index.ts so it can be tested against a stub client (saveVehicle.test.ts); index.ts supplies the real
// writers. The behavior changes made when it moved:
//   - a lot that is not a vehicle is refused here (see lotKind.ts), so no action can write one;
//   - a vehicle a listing feed wrote, which has a listing_url but no discovery_url and no event, is found by
//     listing_url (with or without RM's trailing slash) instead of being written a second time;
//   - the auction episode (and the timeline row, once) is written for a vehicle that was found, not only one that was
//     created, so an upcoming lot becomes sold after its sale and a feed-written vehicle gets an episode;
//   - an upcoming lot's status is 'upcoming' / 'pending' (see lotStatus.ts) and its re-read is a 'listing' observation;
//   - the timeline row needs a known sale day; the day of extraction is not the day of the sale.
import { deletedTargetMessage, reportDeletedTarget, vehicleState } from '../_shared/vinHolder.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { discoveryUrlIlikePattern } from '../_shared/resolveVehicleForListing.ts';
import { normalizeVehicleFields } from '../_shared/normalizeVehicle.ts';
import { extractVehicleFacets } from '../_shared/vehicleFacets.ts';
import { getKnownAuctions } from './knownAuctions.ts';
import { classifyLot, type LotSkipReason } from './lotKind.ts';
import { lotStatus } from './lotStatus.ts';
import { parseEstimate, saleCalendar } from './calendarKeys.ts';
import { rmListingUrlVariants } from './lotUrl.ts';
import { mustWrite, softWrite } from '../_shared/writeResult.ts';
import { identityConflict, REVISION_DIFFERENT_CAR } from '../_shared/identityMatch.ts';

// RM Sotheby's - we'll store metadata in origin_metadata instead of linking to org table
const RM_SOTHEBYS_NAME = "RM Sotheby's";

/**
 * The platform label RM's events, resolver lookups and observations are written under. It is the observation_sources slug
 * ("RM Sotheby's") and the label of 2,474 vehicle_events rows; this function used to write 'rmsothebys', which 1 row carries
 * (counted 2026-10-14). Decided by the lead the same day. It equals what the shared normalizeSource gives for 'rmsothebys'.
 * Not changed: vehicles.discovery_source and profile_origin keep 'rmsothebys' and 'rmsothebys_import' (of the 1,430 RM rows
 * under /auctions/, 1,383 of the 1,392 that have a discovery_source say 'rmsothebys' and 1,390 say 'rmsothebys_import'); the
 * database derives canonical_platform and platform_source from them as 'rm-sothebys'.
 */
export const RM_PLATFORM = 'rm-sothebys';

export interface ExtractedVehicle {
  url: string;
  title: string;
  year: number | null;
  make: string | null;
  model: string | null;
  series?: string | null;
  trim?: string | null;
  body_style?: string | null;
  lot_number: string;
  auction_name: string;
  auction_code: string;
  estimate_text: string | null;
  sold_price: number | null;
  sold_price_text: string | null;
  currency: string | null;
  sold: boolean;
  is_still_for_sale: boolean;
  image_url: string | null;
  rms_lot_id: string;
  rms_auction_id: string;
  bidding_type: string;
  collection: string | null;
  /** RM's categoryId; null where the lot did not come from the lot search (an HTML page). */
  category_id: number | null;
  /** RM's `auctioned`: true once the lot has been through the sale; null where unknown. */
  auctioned: boolean | null;
  /**
   * The sale's days as RM's own auction page states them (auctionRoster.ts), for a code knownAuctions.ts does not hold.
   * `source` cites the page (its listing_page_snapshots id, else its URL).
   */
  sale_days?: { date: string; lastDate: string; name: string | null; locality: string | null; source: string } | null;
}

/** The writers saveVehicle calls, passed in so a test can stand in for them. index.ts passes the real ones. */
export interface SaveDeps {
  resolveExisting: (
    supabase: any,
    options: { url: string; platform: string; discoveryUrlIlikePattern?: string | null },
  ) => Promise<{ vehicleId: string | null }>;
  // `any` parameters: the real writers type their inputs more tightly and are passed here as they are.
  writeObservation: (supabase: any, input: any) => Promise<unknown>;
  writeEvent: (supabase: any, row: any) => Promise<{ action: string; id?: string | null; error?: string; reason?: string }>;
}

/**
 * What became of the vehicle's own sale fields (sale_price, sale_price_currency, sale_date, sale_status), which a sold lot
 * writes through correct_vehicle_sale_provenance_batch:
 *   written    the writer set them;            unchanged  they already said this sale;
 *   newer_sale the vehicle carries a later sale (an older lot never overwrites it);
 *   undated    a non-USD price with no sale day cannot be converted, so it is left to the event;
 *   failed     the writer refused (reported, never swallowed);  not_sold   nothing to write.
 */
export type SaleFieldsOutcome = 'written' | 'unchanged' | 'newer_sale' | 'undated' | 'failed' | 'not_sold';

export type SaveResult =
  | { vehicleId: string; isNew: boolean; episode?: string; sale?: SaleFieldsOutcome; saleError?: string }
  | { skipped: LotSkipReason }
  | { skipped: 'different_car' | 'deleted_vehicle'; vehicleId: string; detail: string };

// Save extracted vehicle to database.
// The one place a lot becomes a row, so the vehicles-only rule lives here: every action that writes (process,
// process_with_fallback, extract) is held to it, and a lot that is not a vehicle comes back as { skipped: reason }.
export async function saveVehicle(
  supabase: any,
  vehicle: ExtractedVehicle,
  deps: SaveDeps,
): Promise<SaveResult> {
  const verdict = classifyLot({ categoryId: vehicle.category_id, title: vehicle.title });
  if (!verdict.write) return { skipped: verdict.reason };

  const status = lotStatus({ sold: vehicle.sold, auctioned: vehicle.auctioned, is_still_for_sale: vehicle.is_still_for_sale });
  // The sale day of a sold lot: the auction table (knownAuctions.ts), else the days its own page states (sale_days), the same day sold_at carries below.
  const saleDay = vehicle.sold
    ? (getKnownAuctions().find((a) => a.code === vehicle.auction_code)?.date ?? vehicle.sale_days?.date ?? null)
    : null;
  const listingUrlKey = normalizeListingUrlKey(vehicle.url);

  // Extract deterministic collector facets (series, trim, body_style) from title, model, and URL slug
  const facets = extractVehicleFacets({
    year: vehicle.year,
    make: vehicle.make,
    model: vehicle.model,
    title: vehicle.title,
    url: vehicle.url,
    seriesHint: vehicle.series ?? null,
    trimHint: vehicle.trim ?? null,
    bodyStyleHint: vehicle.body_style ?? null,
  });
  const normalizedFacets = normalizeVehicleFields({
    make: vehicle.make,
    model: vehicle.model,
    year: vehicle.year,
    body_style: vehicle.body_style ?? facets.body_style_facet,
    drivetrain: facets.drivetrain_hint,
  });
  const resolvedSeries = vehicle.series ?? facets.series_code ?? null;
  const resolvedTrim = vehicle.trim ?? facets.trim_package ?? null;
  const resolvedBodyStyle = normalizedFacets.body_style ?? vehicle.body_style ?? facets.body_style_facet ?? null;

  // Resolve existing vehicle (listing key, discovery_url exact, or URL pattern) to avoid duplicate
  const { vehicleId: foundId } = await deps.resolveExisting(supabase, {
    url: vehicle.url,
    platform: RM_PLATFORM,
    discoveryUrlIlikePattern: discoveryUrlIlikePattern(vehicle.url),
  });

  // The resolver answers with a deleted vehicle too (its events and discovery_url outlive it). Nothing may be written there.
  let deletedId: string | null = null;
  const live = async (id: string | null): Promise<string | null> => {
    if (!id) return null;
    const state = await vehicleState(supabase, id);
    if (state.kind === 'error') throw new Error(`Vehicle check failed: ${state.message}`);
    if (state.kind === 'deleted') { deletedId ??= state.id; return null; }
    return state.kind === 'live' ? state.id : id;
  };
  let resolvedId = await live(foundId);

  // The resolver looks at events and discovery_url only. A vehicle a listing feed wrote carries listing_url and neither
  // (37 of the 192 MO26 vehicle lots on 2026-10-14), and RM's link ends in a slash where the stored URL does not. Without
  // this lookup each of them is written a second time, with a listing_url that differs only by the slash.
  if (!resolvedId) {
    const { data: byListingUrl } = await supabase
      .from('vehicles')
      .select('id')
      .in('listing_url', rmListingUrlVariants(vehicle.url))
      .is('deleted_at', null)
      .limit(1)
      .maybeSingle();
    resolvedId = await live(byListingUrl?.id ?? null);
  }
  if (!resolvedId && deletedId) {
    await reportDeletedTarget(supabase, { url: vehicle.url, raised_by: 'extract-rmsothebys', vehicle_id: deletedId });
    return { skipped: 'deleted_vehicle', vehicleId: deletedId, detail: deletedTargetMessage(vehicle.url) };
  }

  let vehicleId: string;
  let isNew: boolean;
  let priorSale: { sale_price?: number | null; sale_price_currency?: string | null; sale_date?: string | null; sale_status?: string | null } | null = null;

  if (resolvedId) {
    // Identity guard: a URL or listing-key match is not proof it is the same car. A lot whose VIN or make differs, whose
    // year is more than 1 apart, or whose model shares no word with the resolved vehicle is refused and raised as a
    // revision item (identity_match / different_car / relink); nothing is written to that vehicle.
    const { data: idRow } = await supabase
      .from('vehicles')
      .select('year,make,model,vin,series,trim,body_style,primary_image_url,sale_price,sale_price_currency,sale_date,sale_status')
      .eq('id', resolvedId)
      .maybeSingle();
    const conflict = idRow ? identityConflict(idRow, { year: vehicle.year, make: vehicle.make, model: vehicle.model }) : null;
    if (conflict) {
      try {
        softWrite('record_revision_item', await supabase.rpc('record_revision_item', {
          p_url: vehicle.url, p_missing: [REVISION_DIFFERENT_CAR.missing], p_reason: REVISION_DIFFERENT_CAR.reason,
          p_next_action: REVISION_DIFFERENT_CAR.next_action, p_raised_by: 'extract-rmsothebys', p_snapshot_id: null,
          p_detail: { vehicle_id: resolvedId, detail: conflict }, p_vehicle_id: resolvedId,
        }));
      } catch (e) {
        console.warn(`[RMS] revision item not recorded for ${vehicle.url}: ${e instanceof Error ? e.message : String(e)}`);
      }
      return { skipped: 'different_car', vehicleId: resolvedId, detail: conflict };
    }

    // A sold lot's price goes to the vehicle through the sale writer below, with its currency and day (it converts to USD
    // at the sale-date rate). A raw sale_price here landed 54 MU26 EUR hammers with no currency, read as USD (2026-12-09).
    const updatePayload: Record<string, unknown> = {
      ...(vehicle.sold ? {} : { sale_price: vehicle.sold_price }),
      sale_status: status.sale_status,
      status: 'active',
      updated_at: new Date().toISOString(),
    };
    if (resolvedSeries && !idRow?.series) updatePayload.series = resolvedSeries;
    if (resolvedTrim && !idRow?.trim) updatePayload.trim = resolvedTrim;
    if (resolvedBodyStyle && !idRow?.body_style) updatePayload.body_style = resolvedBodyStyle;
    if (vehicle.image_url && !idRow?.primary_image_url) updatePayload.primary_image_url = vehicle.image_url;
    // vehicles.sale_date is fill-only: the market board's dated sales (mv_family_sales) read it, and without it a sold
    // lot counts in no month (Munich 2026: 54 of 55 sold lots had a price and no sale_date on 2026-12-09).
    if (saleDay && !idRow?.sale_date) updatePayload.sale_date = saleDay;

    mustWrite('vehicles update', await supabase
      .from('vehicles')
      .update(updatePayload)
      .eq('id', resolvedId));

    // Fire-and-forget observation write
    const obsFields: Record<string, any> = {};
    if (vehicle.year) obsFields.year = vehicle.year;
    if (vehicle.make) obsFields.make = vehicle.make;
    if (vehicle.model) obsFields.model = vehicle.model;
    if (resolvedSeries) obsFields.series = resolvedSeries;
    if (resolvedTrim) obsFields.trim = resolvedTrim;
    if (resolvedBodyStyle) obsFields.body_style = resolvedBodyStyle;
    if (vehicle.sold_price) obsFields.sale_price = vehicle.sold_price;
    deps.writeObservation(supabase, { writer: "extract-rmsothebys",
      vehicleId: resolvedId,
      source: { platform: RM_PLATFORM, url: vehicle.url, trustScore: 0.85 },
      fields: obsFields,
      // A re-read of an upcoming or unsold lot is a listing, not a sale result (the new-vehicle path already says so).
      observationKind: vehicle.sold ? "sale_result" : "listing",
      extractionMethod: "rmsothebys_api",
    }).catch((e: any) => console.warn(`[RMS] observationWriter error for ${resolvedId}: ${e?.message}`));

    vehicleId = resolvedId;
    isNew = false;
    priorSale = idRow ?? null;
  } else {
    // Normalize before insert
    const normalized = normalizedFacets;

    // Create new vehicle
    const { data: newVehicle, error: vehicleError } = await supabase
      .from('vehicles')
      .insert({
        year: normalized.year ?? vehicle.year,
        make: normalized.make ?? vehicle.make,
        model: normalized.model ?? vehicle.model,
        ...(resolvedSeries ? { series: resolvedSeries } : {}),
        ...(resolvedTrim ? { trim: resolvedTrim } : {}),
        ...(resolvedBodyStyle ? { body_style: resolvedBodyStyle } : {}),
        // a sold lot's price is written below by the sale writer, with its currency and day
        sale_price: vehicle.sold ? null : vehicle.sold_price,
        sale_status: status.sale_status,
        ...(saleDay ? { sale_date: saleDay } : {}),
        listing_url: vehicle.url,
        discovery_url: vehicle.url,
        discovery_source: 'rmsothebys',
        profile_origin: 'rmsothebys_import',
        is_public: true,
        status: 'active',
        origin_metadata: {
          source: 'rmsothebys',
          auction_house: RM_SOTHEBYS_NAME,
          lot_number: vehicle.lot_number,
          auction_name: vehicle.auction_name,
          auction_code: vehicle.auction_code,
          estimate_text: vehicle.estimate_text,
          sold_price_text: vehicle.sold_price_text,
          currency: vehicle.currency,
          collection: vehicle.collection,
          rms_lot_id: vehicle.rms_lot_id,
          rms_auction_id: vehicle.rms_auction_id,
          bidding_type: vehicle.bidding_type,
          ...(resolvedSeries ? { series: resolvedSeries } : {}),
          ...(resolvedTrim ? { trim: resolvedTrim } : {}),
          ...(resolvedBodyStyle ? { body_style: resolvedBodyStyle } : {}),
          imported_at: new Date().toISOString(),
        },
      })
      .select('id')
      .maybeSingle();

    if (vehicleError) {
      throw new Error(`Failed to create vehicle: ${vehicleError.message}`);
    }

    vehicleId = newVehicle.id;
    isNew = true;

    // Fire-and-forget observation write for new vehicle
    {
      const obsFields: Record<string, any> = {};
      if (vehicle.year) obsFields.year = vehicle.year;
      if (vehicle.make) obsFields.make = vehicle.make;
      if (vehicle.model) obsFields.model = vehicle.model;
      if (resolvedSeries) obsFields.series = resolvedSeries;
      if (resolvedTrim) obsFields.trim = resolvedTrim;
      if (resolvedBodyStyle) obsFields.body_style = resolvedBodyStyle;
      if (vehicle.sold_price) obsFields.sale_price = vehicle.sold_price;
      if (vehicle.lot_number) obsFields.lot_number = vehicle.lot_number;
      deps.writeObservation(supabase, { writer: "extract-rmsothebys",
        vehicleId,
        source: { platform: RM_PLATFORM, url: vehicle.url, trustScore: 0.85 },
        fields: obsFields,
        observationKind: vehicle.sold ? "sale_result" : "listing",
        extractionMethod: "rmsothebys_api",
      }).catch((e: any) => console.warn(`[RMS] observationWriter error for ${vehicleId}: ${e?.message}`));
    }

    // Save image
    if (vehicle.image_url) {
      softWrite('vehicle_images insert', await supabase
        .from('vehicle_images')
        .insert({
          vehicle_id: vehicleId,
          image_url: vehicle.image_url,
          position: 0,
          source: 'rmsothebys_import',
          is_external: true,
        }));
    }
  }

  // The auction episode is written for a vehicle that was found as well as one that was created. A found vehicle
  // used to get only its price and status, so a lot that was upcoming when first read stayed 'pending' after the sale,
  // and a vehicle a listing feed wrote never got an episode at all.
  // Resolve the real auction (sale) date from the auction code, not extraction time.
  // knownAuctions.ts first (each line cites the page header), else the days RM's own auction page states.
  const knownAuctionDate = getKnownAuctions()
    .find(a => a.code === vehicle.auction_code)?.date || vehicle.sale_days?.date || null;
  const soldAtIso = vehicle.sold
    ? (knownAuctionDate ? new Date(`${knownAuctionDate}T12:00:00Z`).toISOString() : null)
    : null;

  // Calendar keys (the Mecum and Gooding contract): the sale's days from the table, the estimate as numbers. A lot read
  // before its sale has no sold_at; ended_at is the scheduled last day, so the auction calendar can place it.
  const calendar = saleCalendar(vehicle.auction_code, vehicle.auction_name, vehicle.sale_days ?? null);
  const daysFromPage = !getKnownAuctions().some((a) => a.code === vehicle.auction_code) && !!vehicle.sale_days;
  const estimate = parseEstimate(vehicle.estimate_text);

  // Create vehicle_events record by its listing key (see _shared/vehicleEventWrite.ts for why not upsert)
  const episode = await deps.writeEvent(supabase, {
    vehicle_id: vehicleId,
    source_platform: RM_PLATFORM,
    event_type: 'auction',
    source_url: vehicle.url,
    source_listing_id: listingUrlKey || vehicle.lot_number,
    event_status: status.event_status,
    final_price: vehicle.sold_price,
    sold_at: soldAtIso,
    ...(calendar ? { ended_at: new Date(`${calendar.sale_ends_on}T12:00:00Z`).toISOString() } : {}),
    metadata: {
      lot_number: vehicle.lot_number,
      auction_name: vehicle.auction_name,
      auction_code: vehicle.auction_code,
      estimate_text: vehicle.estimate_text,
      ...(estimate.low !== null ? { estimate_low: estimate.low, estimate_high: estimate.high, estimate_currency: estimate.currency ?? vehicle.currency } : {}),
      ...(calendar ? {
        sale_key: calendar.sale_key,
        sale_starts_on: calendar.sale_starts_on,
        sale_ends_on: calendar.sale_ends_on,
        auction_session_days: calendar.auction_session_days,
        sale_location: calendar.sale_location,
        ...(daysFromPage ? { sale_days_source: vehicle.sale_days!.source } : {}),
      } : {}),
      ...(resolvedSeries ? { series: resolvedSeries } : {}),
      ...(resolvedTrim ? { trim: resolvedTrim } : {}),
      ...(resolvedBodyStyle ? { body_style: resolvedBodyStyle } : {}),
      currency: vehicle.currency,
      collection: vehicle.collection,
      bidding_type: vehicle.bidding_type,
    },
  });
  if (episode.action === 'error' || episode.action === 'skipped') {
    console.error(`[RMS] vehicle_event not written (${episode.action}): ${'error' in episode ? episode.error : episode.reason}`);
  }

  // Create timeline event, once: when this run creates the vehicle or the episode, never on a re-read of a known sale.
  // And only with a known sale day: the day of extraction is not the day of the sale.
  if ((isNew || episode.action === 'inserted') && vehicle.sold && vehicle.sold_price && knownAuctionDate) {
    softWrite('timeline_events insert', await supabase.from('timeline_events').insert({
      vehicle_id: vehicleId,
      event_type: 'auction_sold',
      event_date: knownAuctionDate,
      title: `Sold at ${vehicle.auction_name} (Lot ${vehicle.lot_number})`,
      description: `Sold for ${vehicle.sold_price_text || vehicle.sold_price.toLocaleString()} at RM Sotheby's ${vehicle.auction_name}`,
      source: 'rmsothebys_import',
      metadata: {
        lot_number: vehicle.lot_number,
        auction_code: vehicle.auction_code,
        sold_price: vehicle.sold_price,
        currency: vehicle.currency,
      },
    }));
  }

  const sale = await writeSaleFields(supabase, vehicleId, vehicle, knownAuctionDate, priorSale,
    episode.id ?? null, calendar?.sale_ends_on ?? null);
  return { vehicleId, isNew, episode: episode.action, sale: sale.outcome, ...(sale.error ? { saleError: sale.error } : {}) };
}

/**
 * A sold lot's price, currency, day and status onto the vehicle, through the sanctioned sale writer, cited to the lot.
 * Before 2026-12-09 the extractor never wrote sale_date (vehicles.sale_date is what the homepage fold reads: RM's newest
 * sale there stayed 2026-10-31 while MU26, P226, S1026 and S1226 had sold events) and wrote sale_price raw, without its
 * currency. Called after the event is written, so the writer's currency guard can see the event's price.
 */
async function writeSaleFields(
  supabase: any,
  vehicleId: string,
  vehicle: ExtractedVehicle,
  saleDay: string | null,
  prior: { sale_price?: number | null; sale_price_currency?: string | null; sale_date?: string | null; sale_status?: string | null } | null,
  eventId: string | null,
  saleLastDay: string | null = null,
): Promise<{ outcome: SaleFieldsOutcome; error?: string }> {
  if (!vehicle.sold || !vehicle.sold_price || vehicle.sold_price <= 0) return { outcome: 'not_sold' };
  const currency = (vehicle.currency ?? 'USD').toUpperCase();
  if (!saleDay && currency !== 'USD') return { outcome: 'undated' };
  // A day inside this sale's own window is this sale (MO26 vehicles hold 2026-08-15, its last session, while the lots
  // carry the first day 2026-08-13): keep that day. Only a day after the window is a later sale.
  const priorDay = prior?.sale_date ? String(prior.sale_date).slice(0, 10) : null;
  const lastDay = saleLastDay && saleDay && saleLastDay > saleDay ? saleLastDay : saleDay;
  if (saleDay && priorDay && lastDay && priorDay > lastDay) return { outcome: 'newer_sale' };
  if (saleDay && priorDay && lastDay && priorDay >= saleDay && priorDay <= lastDay) saleDay = priorDay;
  if (Number(prior?.sale_price) === vehicle.sold_price
    && String(prior?.sale_price_currency ?? 'USD').toUpperCase() === currency
    && (saleDay === null || String(prior?.sale_date ?? '').slice(0, 10) === saleDay)
    && prior?.sale_status === 'sold') {
    return { outcome: 'unchanged' };
  }
  const corrections: Record<string, { value: unknown }> = {
    sale_price: { value: vehicle.sold_price },
    sale_price_currency: { value: currency },
    sale_status: { value: 'sold' },
    ...(saleDay ? { sale_date: { value: saleDay } } : {}),
  };
  const { data, error } = await supabase.rpc('correct_vehicle_sale_provenance_batch', {
    p_rows: [{
      vehicle_id: vehicleId,
      reason: `RM Sotheby's ${vehicle.auction_code} lot ${vehicle.lot_number}: sold for ${vehicle.sold_price_text ?? vehicle.sold_price}`,
      source: { type: 'rmsothebys_lot', ref: vehicle.url, ...(eventId ? { event_id: eventId } : {}) },
      corrections,
    }],
    p_asserted_by: 'extract-rmsothebys',
    p_reason: 'sale fields follow the RM Sotheby\'s lot result',
  });
  if (error) {
    console.error(`[RMS] sale fields not written for ${vehicleId}: ${error.message}`);
    return { outcome: 'failed', error: String(error.message).slice(0, 200) };
  }
  const d = data as { stale?: unknown[]; superseded?: unknown[] } | null;
  if ((d?.superseded?.length ?? 0) > 0) return { outcome: 'newer_sale' };
  return { outcome: 'written' };
}
