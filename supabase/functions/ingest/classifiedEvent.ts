/**
 * ingest/classifiedEvent.ts — the listing projection for classified sources other than Craigslist.
 *
 * Craigslist lands a vehicle_events row (event_type 'listing', current_price = the asking price) through
 * ./craigslistCapture.ts; the classified board (classified_ask_board) reads that row. ClassicCars and KSL landed only
 * vehicles.asking_price, so they never reached the board (skylar-08, 2026-10-15 06:15Z: ClassicCars 10 vehicles, 7
 * priced, no listing event, is_for_sale false). This writes the same projection for them, and marks the vehicle for sale.
 *
 * The event is keyed by (vehicle, source_platform, source_listing_id) and written through writeVehicleEventByKey, so a
 * re-read of the same listing updates the row. event_status stays 'unknown' (preserveEventStatus) for the dealer
 * classifieds: a classified is live when read, and its ending is recorded by a removal read, never guessed here.
 * Facebook Marketplace is the exception (classifiedEventStatus): a listing read live off Marketplace is an active
 * ask, and the board and the feed read 'unknown' as no active ask — the silent gate the Craigslist projection had.
 * A dealer that states each car's state itself (GMTV Garage) passes it as `offer`: for_sale lands 'active'; sold lands
 * 'sold' with no date and no price, because the page gives neither, and takes the car off sale here.
 * A Facebook removal read still ends the event, and preserveEventStatus keeps a re-read from reviving an ended one.
 */
import { vehicleEventWriterFor, type VehicleEventWriteResult } from "../_shared/vehicleEventWrite.ts";
const writeVehicleEventByKey = vehicleEventWriterFor("ingest:classified");
import { DEALERS, isDealerPlatform } from "../_shared/dealerParser.ts";
import { normalizeListingUrl } from "../_shared/urlNormalization.ts";
import { recordSellerTypes, sellerTypeRow, type SellerType } from "../_shared/sellerType.ts";

export type ClassifiedPlatform = "gr_auto_gallery" | "streetside_classics" | "gmtv_garage" | "gateway_classics" | "classiccars" | "ksl" | "facebook_marketplace";

export function classifiedPlatform(url: string | null | undefined): ClassifiedPlatform | null {
  try {
    const u = new URL(String(url));
    const host = u.hostname.toLowerCase().replace(/^www\./, "");
    if (host === "classiccars.com" && /^\/listings\/view\/\d+/.test(u.pathname)) return "classiccars";
    if (host === "cars.ksl.com" && /^\/listing\/\d+/.test(u.pathname)) return "ksl";
    if ((host === "facebook.com" || host === "m.facebook.com") && /^\/marketplace\/item\/\d+/.test(u.pathname)) return "facebook_marketplace";
  } catch { /* not a URL */ }
  return null;
}

export function classifiedListingId(url: string | null | undefined): string | null {
  return String(url ?? "").match(/\/listings\/view\/(\d+)|\/listing\/(\d+)|\/marketplace\/item\/(\d+)/)?.slice(1).find(Boolean) ?? null;
}

type Client = { from: (table: string) => any };

/** The class the source states for a lot: KSL sellerType (Private / dealer), ClassicCars "Listed By" (Private Seller / a company). */
export function sellerTypeFor(platform: ClassifiedPlatform, raw: string | null | undefined): { value: SellerType; field: string; text: string | null } | null {
  const text = (raw ?? "").trim() || null;
  if (platform === "ksl") return { value: !text ? "unknown" : text.toLowerCase() === "private" ? "private" : "dealer", field: "sellerType", text };
  if (platform === "classiccars") return { value: !text ? "unknown" : /^private( seller)?$/i.test(text) ? "private" : "dealer", field: "Listed By", text };
  return null;
}

/**
 * The status a live classified read establishes. The dealer classifieds stay 'unknown' (see header);
 * a Facebook Marketplace listing read live is an active ask.
 */
export function classifiedEventStatus(platform: ClassifiedPlatform): "active" | "unknown" {
  return platform === "facebook_marketplace" ? "active" : "unknown";
}

export interface ClassifiedLanding {
  event: VehicleEventWriteResult;
  for_sale: "set" | "already" | "cleared" | "error";
  seller_type?: "written" | "skipped" | "error";
}

export async function landClassifiedListing(
  supabase: Client,
  a: {
    vehicleId: string; platform: ClassifiedPlatform; listingUrl: string; listingId: string;
    price: number | null; postedAt: string | null; observedAt: string; sellerTypeRaw?: string | null;
    offer?: "for_sale" | "sold";
  },
): Promise<ClassifiedLanding> {
  const event = await writeVehicleEventByKey(supabase, {
    vehicle_id: a.vehicleId,
    source_platform: a.platform === "gateway_classics" ? "www.gatewayclassiccars.com" : isDealerPlatform(a.platform) ? DEALERS[a.platform].event : a.platform,
    source_listing_id: a.listingId,
    source_url: a.listingUrl,
    event_type: "listing",
    event_status: a.offer === "sold" ? "sold" : a.offer === "for_sale" ? "active" : classifiedEventStatus(a.platform),
    ...(a.price != null && a.price > 0 ? { current_price: a.price } : {}),
    metadata: {
      source: "ingest",
      source_observed_at: a.observedAt,
      ...(a.postedAt ? { listing_posted_at: a.postedAt } : {}),
      ...(a.offer ? { source_sale_status: a.offer } : {}),
      ...(a.offer === "sold" ? { sale_date_status: "not_stated", sale_price_status: "not_stated" } : {}),
    },
  }, { preserveEventStatus: !a.offer, sourceObservedAt: a.observedAt });

  let for_sale: ClassifiedLanding["for_sale"] = "already";
  try {
    // write-error-ok: the failure is returned to the caller as for_sale: "error" in the landing, which ingest logs
    // A sold listing clears the flag only on a vehicle this listing put up: the car may be for sale somewhere else by now.
    const { data, error } = a.offer === "sold"
      ? await supabase.from("vehicles").update({ is_for_sale: false }).eq("id", a.vehicleId).in("listing_url", [...new Set([a.listingUrl, normalizeListingUrl(a.listingUrl)?.normalized ?? a.listingUrl])]).is("is_for_sale", true).select("id")
      : await supabase.from("vehicles").update({ is_for_sale: true }).eq("id", a.vehicleId).not("is_for_sale", "is", true).select("id");
    for_sale = error ? "error" : !data?.length ? "already" : a.offer === "sold" ? "cleared" : "set";
  } catch { for_sale = "error"; }
  let seller_type: ClassifiedLanding["seller_type"] = "skipped";
  const st = sellerTypeFor(a.platform, a.sellerTypeRaw);
  if (st && "id" in event && event.id) {
    try {
      await recordSellerTypes(supabase as any, [sellerTypeRow({
        eventId: event.id, value: st.value, basis: "declared", field: st.field, text: st.text ?? undefined,
        method: a.platform === "ksl" ? "extract-ksl" : "extract-classiccars",
      })], "ingest");
      seller_type = "written";
    } catch (e) {
      seller_type = "error";
      console.error(`[ingest] seller_type row for event ${event.id}: ${e instanceof Error ? e.message : String(e)}`);
    }
  }
  return { event, for_sale, seller_type };
}
