/**
 * Loads vehicle data from Supabase (RPC first, fallback to direct query).
 * Also derives auction pulse, loads comment telemetry, and triggers BaT sync.
 *
 * Extracted from VehicleProfile.tsx to reduce file size.
 * This function has side effects (state setters, supabase calls, navigation) but no React hooks.
 */
import { readVehicleDescription } from '../../lib/vehicleDescriptions';
import type React from 'react';
import { auctionSourceUrlVariants, buildAuctionPulseForVehicle, buildAuctionPulseFromReadResult, type AuctionPulseReads } from './buildAuctionPulse';
import { isMismatchedVehicleImage, isPromoGraphic, normalizeUrl, scoreMoneyShot } from './imageFilterUtils';
import { vehicleImageColumnsForViewer, vehicleImageGallerySource } from '../../lib/vehicleImageColumns';
import { isUsableImageSrc } from '../../lib/feedImageUtils';
import { createViewerScopedInflight, ViewerReadInvalidatedError } from '../../lib/viewerScopedInflight';

// ----- Hero Image Auto-Selection -----

export interface HeroImageMeta {
  camera?: string;
  location?: string;
  date?: string;
}

export interface HeroImageResult {
  url: string;
  meta: HeroImageMeta;
}

function parseExifData(raw: any): Record<string, any> | null {
  if (!raw) return null;
  if (typeof raw === 'string') {
    try {
      return JSON.parse(raw);
    } catch {
      return null;
    }
  }
  return typeof raw === 'object' ? raw : null;
}

function getImageAspectRatio(row: any): number | null {
  const exif = parseExifData(row?.exif_data);
  const width = Number(
    exif?.dimensions?.width ??
    exif?.ImageWidth ??
    exif?.ExifImageWidth ??
    exif?.PixelXDimension ??
    exif?.width,
  );
  const height = Number(
    exif?.dimensions?.height ??
    exif?.ImageHeight ??
    exif?.ExifImageHeight ??
    exif?.PixelYDimension ??
    exif?.height,
  );

  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return null;
  }

  return width / height;
}

function getHeroAspectScore(row: any): number {
  const ratio = getImageAspectRatio(row);
  if (!ratio) return 0;
  if (ratio >= 1.5) return 18;
  if (ratio >= 1.2) return 10;
  if (ratio <= 0.72) return -30;
  if (ratio <= 0.9) return -16;
  return 0;
}

function getHeroCandidateUrl(row: any): string {
  // A legacy size or even an explicit primary can contain only "jpg".
  for (const size of [row?.large_url, row?.medium_url, row?.image_url]) {
    const url = normalizeUrl(size);
    if (isUsableImageSrc(url)) return url;
  }
  return '';
}

function scoreHeroCandidate(row: any, options: { frontExterior?: boolean } = {}): number {
  const url = getHeroCandidateUrl(row);
  const moneyShotScore = scoreMoneyShot(url, row);
  const qualityScore = Number(row?.photo_quality_score || 0) * (options.frontExterior ? 2 : 1.5);
  const zoneScore = Number(row?.zone_confidence || 0) * (options.frontExterior ? 3 : 2);
  return moneyShotScore + qualityScore + zoneScore + getHeroAspectScore(row);
}

/** The record a merged-away vehicle was folded into, or null: the vehicle's own id (a loop) is not a target. */
// The vehicles row a non-insider may open, as a PostgREST filter: not deleted, or a merged stub. It is
// vehicle_publicly_readable (20261125214500) minus is_public, which the table's read policy already applies; the fallback
// below must answer like get_vehicle_profile_data, which applies the same predicate (20261125225500), and
// loadVehicleData.test.ts fails if this and the SQL body disagree.
export const PUBLIC_ROW_OR = 'deleted_at.is.null,merged_into_vehicle_id.not.is.null';

export function mergedTargetOf(vehicle: { id?: unknown; merged_into_vehicle_id?: unknown } | null | undefined): string | null {
  const to = vehicle?.merged_into_vehicle_id;
  return typeof to === 'string' && to.length >= 20 && to !== vehicle?.id ? to : null;
}

// In-flight dedupe for the hero-candidate query. The identical vehicle_images
// query was observed firing 2-4x per page load (StrictMode double-mount +
// RPC-fallback path both selecting a hero). Key = viewer + vehicleId — the rest of the
// query shape is constant. Entries clear when the promise settles, so this is
// pure concurrent-request coalescing, not a cache.
const coalesceHeroCandidates = createViewerScopedInflight<any[]>();
const coalesceProfileRpc = createViewerScopedInflight<any>();

// The public VIN address reader is independent of the viewer-sensitive profile RPC.
const inflightProfileRpc = new Map<string, Promise<any>>();

/**
 * Select the best hero image for a vehicle based on zone, quality, confidence,
 * and banner fit.
 *
 * Priority: latest eligible owner photo, explicit primary, analyzed exterior,
 * then other eligible candidates. A primary is fetched independently of the
 * recent window so newer imports cannot erase an older explicit choice.
 * The legacy URL argument remains positional for callers, but unchecked URLs
 * cannot bypass row-level exclusions or viewer access.
 *
 * Returns the best image URL (large > medium > image_url) and metadata
 * extracted from exif_data and taken_at.
 */
export async function selectBestHeroImage(
  vehicleId: string,
  supabase: any,
  _primaryImageUrl?: string | null,
  prefetchedImages?: any[],
): Promise<HeroImageResult | null> {
  try {
    // Coalesce concurrent loads. Keep the recent window for owner-upload recency,
    // but read explicit primaries separately: recency alone can omit the primary.
    const projectionForViewer = () => vehicleImageColumnsForViewer('id, image_url, medium_url, large_url, photo_quality_score, zone_confidence, vehicle_zone, exif_data, taken_at, position, angle, ai_detected_angle, source, is_primary, is_document, is_duplicate, is_superseded, is_sensitive, image_vehicle_match_status, ai_processing_status, vision_gate_status, created_at, category, image_type');
    // Apply the shared gallery gate before cutting the recent window. Retired
    // copies and placeholders must not crowd out the actual photographs.
    const forViewer = async () => {
      const [projection, source] = await Promise.all([projectionForViewer(), vehicleImageGallerySource()]);
      return () => supabase.from(source).select(projection)
        .eq('vehicle_id', vehicleId).eq('vehicle_image_gallery_eligible', true);
    };
    const readRows = async (query: any): Promise<any[]> => {
      const { data, error } = await query;
      if (error) console.warn('[selectBestHeroImage] query error:', error);
      return data || [];
    };
    let candidates: any[] | null = null;

    if (prefetchedImages && prefetchedImages.length > 0) {
      const eligibleRows = await forViewer();
      const primaryRows = prefetchedImages.some((img) => img?.is_primary === true)
        ? []
        : await readRows(eligibleRows().eq('is_primary', true)
          .order('created_at', { ascending: false }).limit(10));
      candidates = [...prefetchedImages, ...primaryRows];
    } else {
      candidates = await coalesceHeroCandidates(supabase, vehicleId, async assertCurrent => {
        const eligibleRows = await forViewer();
        assertCurrent();
        return Promise.all([
          readRows(eligibleRows()
            .order('taken_at', { ascending: false, nullsFirst: false })
            .order('created_at', { ascending: false, nullsFirst: false })
            .order('is_primary', { ascending: false, nullsFirst: false })
            .order('photo_quality_score', { ascending: false, nullsFirst: false })
            .limit(60)),
          readRows(eligibleRows().eq('is_primary', true)
            .order('created_at', { ascending: false }).limit(10)),
        ]).then(([recent, primary]) => [...recent, ...primary]);
      });
    }

    if (!candidates || candidates.length === 0) return null;

    // Filter out documents/duplicates, mismatch-flagged rows, and vision-gate rejections.
    const usable = candidates.filter((img: any) => {
      if (img?.is_document === true) return false;
      if (img?.is_duplicate === true || img?.is_superseded === true || img?.is_sensitive === true) return false;
      if (!getHeroCandidateUrl(img)) return false;
      const mvms = img?.image_vehicle_match_status;
      if (mvms === 'mismatch' || mvms === 'unrelated') return false;
      const vgs = img?.vision_gate_status;
      if (typeof vgs === 'string' && vgs.startsWith('rejected')) return false;
      return true;
    });

    if (usable.length === 0) {
      return null;
    }

    // Priority 0 — latest owner-trust photo wins.
    // Per ~/.claude/projects/-Users-skylar/memory/feedback_restoration_lead_image_must_be_latest.md:
    // restoration lead image = latest owner-uploaded photo from owner-trust sources only.
    // The May-22 photo that was pinned as is_primary is no longer load-bearing — the May-24
    // iphoto upload should be hero on an in-progress restoration.
    const isOwnerTrustSource = (src: any): boolean => {
      if (typeof src !== 'string') return false;
      return src === 'iphoto'
        || src === 'user_upload'
        || src === 'manual'
        || src === 'tech_capture'
        || src.startsWith('direct_pull');
    };

    // A hero must be a presentable EXTERIOR of the whole vehicle — never a detail
    // closeup, engine bay, undercarriage, interior, document, or transport/delivery
    // shot. Skylar 2026-05-30: "engine bay isn't a primary, post-delivery isn't a
    // primary — there should be flags that inhibit that image from being the hero."
    const NON_HERO_ZONE = /^(detail_|int_|mech_|panel_|wheel_|ext_undercarriage|eng|under|trunk|doc|receipt|data_plate|transport|delivery|ship)/i;
    const EXT_ZONE = /(^ext_)|profile|three.?quarter|(^3q)/i;
    const NON_HERO_CAT = new Set([
      'engine_bay', 'engine', 'undercarriage', 'interior', 'vehicle_interior',
      'documentation', 'document', 'receipt_document', 'receipt', 'invoice', 'screenshot',
      'data_plate', 'trunk_storage', 'transport', 'delivery', 'detail', 'detail_shot', 'parts',
    ]);
    const isHeroEligible = (img: any): boolean => {
      if (img?.is_document === true) return false;
      const z = (img?.vehicle_zone || '').toLowerCase();
      const c = (img?.category || '').toLowerCase();
      const t = (img?.image_type || '').toLowerCase();
      if (NON_HERO_ZONE.test(z)) return false;
      if (NON_HERO_CAT.has(c) || NON_HERO_CAT.has(t)) return false;
      const angles = [img?.angle, img?.ai_detected_angle];
      if (angles.some((angle) => typeof angle === 'string' &&
        /interior|engine|under.?hood|undercarriage|detail|document|receipt|data.?plate|transport|delivery|trunk|wheel|sticker/i.test(angle))) return false;
      return true;
    };
    const isExterior = (img: any): boolean => {
      const z = (img?.vehicle_zone || '').toLowerCase();
      const c = (img?.category || '').toLowerCase();
      return EXT_ZONE.test(z) || c === 'exterior' || c === 'exterior_body' || c === 'vehicle_exterior';
    };

    // Apply the same exclusions to primary, scored and last-resort branches.
    // Unknown classification stays unknown, and remains eligible as a fallback.
    const eligible = usable.filter(isHeroEligible);
    if (eligible.length === 0) return null;
    // Promo / editorial cards stay in the gallery, but a photograph of the
    // vehicle always wins the hero when one exists (WEB-02: Car Week postcards
    // were ingested as is_primary / position 0).
    const photographs = eligible.filter((img: any) => !isPromoGraphic(getHeroCandidateUrl(img), img));
    const pool = photographs.length > 0 ? photographs : eligible;
    const ownerOwned = pool.filter((img: any) => isOwnerTrustSource(img?.source));
    ownerOwned.sort((a, b) =>
      (Date.parse(b.taken_at || b.created_at) || 0) - (Date.parse(a.taken_at || a.created_at) || 0));
    if (ownerOwned.length > 0) {
      // Owner rows are ordered by capture time (ingest time if unknown). Latest EXTERIOR wins;
      // else latest owner hero-eligible shot (not a detail/engine/interior/transport).
      // Only if NEITHER exists do we fall through to the exterior/quality priorities below
      // — better to fall through than pin a closeup or shipping photo as the face of the truck.
      const ownerExt = ownerOwned.filter(isExterior);
      if (ownerExt.length > 0) return buildHeroResult(ownerExt[0]);
      const ownerOk = ownerOwned.filter(isHeroEligible);
      if (ownerOk.length > 0) return buildHeroResult(ownerOk[0]);
    }

    // Priority 1: explicit is_primary (fallback for vehicles with no owner-trust uploads, e.g. BaT-only imports).
    const primary = pool.find((img: any) => img?.is_primary === true);
    if (primary) return buildHeroResult(primary);

    const trustedSources = new Set(['bat_import_mirrored', 'bat_import', 'user_upload', 'manual']);
    const frontZones = new Set(['ext_front', 'ext_front_driver', 'ext_front_passenger']);

    // Priority 1: front-facing exterior, AI completed
    const fronts = pool.filter(
      (img: any) => img?.ai_processing_status === 'completed' && frontZones.has(img?.vehicle_zone)
    );
    if (fronts.length > 0) {
      const scored = fronts.map((img: any) => {
        const base = scoreHeroCandidate(img, { frontExterior: true });
        const trusted = trustedSources.has(img.source) ? 50 : 0;
        return { img, score: base + trusted };
      });
      scored.sort((a, b) => b.score - a.score);
      return buildHeroResult(scored[0].img);
    }

    // Priority 2: any zone with a quality score
    const scored2 = pool
      .filter((img: any) => img?.photo_quality_score != null)
      .map((img: any) => {
        const base = scoreHeroCandidate(img);
        const trusted = trustedSources.has(img.source) ? 50 : 0;
        return { img, score: base + trusted };
      });
    if (scored2.length > 0) {
      scored2.sort((a, b) => b.score - a.score);
      return buildHeroResult(scored2[0].img);
    }

    // Priority 3: an eligible image whose classification may still be unknown.
    // Prefer earlier listing photographs (position) and money-shot signals
    // over an arbitrary first row, so a beauty shot beats a later junkyard
    // frame when neither has been zoned yet.
    const lastResort = pool.slice().sort((a: any, b: any) => {
      const scoreDelta = scoreHeroCandidate(b) - scoreHeroCandidate(a);
      if (scoreDelta !== 0) return scoreDelta;
      const posA = Number.isFinite(Number(a?.position)) ? Number(a.position) : Number.POSITIVE_INFINITY;
      const posB = Number.isFinite(Number(b?.position)) ? Number(b.position) : Number.POSITIVE_INFINITY;
      return posA - posB;
    });
    return buildHeroResult(lastResort[0]);
  } catch (err) {
    console.warn('[selectBestHeroImage] error:', err);
    return null;
  }
}

/** Extract the best URL and metadata from a vehicle_images row. */
function buildHeroResult(row: any): HeroImageResult {
  const url = getHeroCandidateUrl(row);
  const meta: HeroImageMeta = {};
  const exif = parseExifData(row?.exif_data);

  // Camera model from EXIF
  if (exif) {
    const cam = exif?.Model || exif?.model || exif?.camera_model || exif?.CameraModel;
    if (cam) meta.camera = String(cam);

    // GPS city/state
    const city = exif?.City || exif?.city || exif?.GPSCity;
    const state = exif?.State || exif?.state || exif?.Province || exif?.province || exif?.GPSState;
    const parts: string[] = [];
    if (city) parts.push(String(city));
    if (state) parts.push(String(state));
    if (parts.length > 0) meta.location = parts.join(', ');
  }

  // Taken date
  if (row.taken_at) {
    try {
      const d = new Date(row.taken_at);
      if (!isNaN(d.getTime())) {
        meta.date = d.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric' });
      }
    } catch {
      // ignore
    }
  }

  return { url, meta };
}

export interface TimelineReadState {
  timeline: 'pending' | 'ready' | 'unavailable';
  work: 'pending' | 'ready' | 'unavailable';
}

export interface RpcLoadResult {
  /** RPC provided non-truncated images — skip separate loadVehicleImages */
  images: boolean;
  /** RPC provided timeline events — skip separate loadTimelineEvents */
  timeline: boolean;
  /** Comment count from RPC stats (null if not available) */
  commentCount: number | null;
  /** Observation count from RPC stats (null if not available) */
  observationCount: number | null;
}

export interface LoadVehicleParams {
  vehicleId: string | undefined;
  session: any;
  leadImageUrl: string | null;
  supabase: any;
  navigate: (path: string, options?: { replace?: boolean }) => void;
  ranBatSyncRef: React.MutableRefObject<string | null>;
  setLoading: (v: boolean) => void;
  setVehicle: (v: any) => void;
  setIsPublic: (v: boolean) => void;
  setLeadImageUrl: (url: string) => void;
  setVehicleImages: (images: string[]) => void;
  setTimelineEvents: React.Dispatch<React.SetStateAction<any[]>>;
  onTimelineRead?: (state: TimelineReadState) => void;
  /** `reads` is given only when every read behind this pulse succeeded and covers the whole listing. */
  setAuctionPulse: (pulse: any, reads?: AuctionPulseReads, countedComments?: number) => void;
}

/**
 * The observation total the profile shows ("N in the record"). The profile RPC carries it in stats; its timeout fallback
 * and a VIN-keyed load read the vehicle row instead, which holds the same maintained total (vehicles.observation_count).
 * Either is a number the page can use as it stands; only when neither exists does the page count the rows itself, and
 * that exact count runs the row policy over every observation of the vehicle (measured 2026-10-14: K5 mean 6.2 s).
 */
export function observationTotal(fromRpc: number | null, row: unknown): number | null {
  if (typeof fromRpc === 'number') return fromRpc;
  const column = (row as { observation_count?: unknown } | null | undefined)?.observation_count;
  return typeof column === 'number' && Number.isFinite(column) && column >= 0 ? column : null;
}

export function isVehicleVinAddress(value: unknown): value is string {
  return typeof value === 'string' && /^[A-HJ-NPR-Z0-9]{17}$/i.test(value);
}

export type VinAddressResolution = { status: 'resolved'; id: string }
  | { status: 'missing' | 'ambiguous' | 'unavailable' | 'malformed' };

/** Qualify the existing indexed public reader's candidates; never choose the first of several. */
export async function resolveVehicleVinAddress(vin: string, supabase: any): Promise<VinAddressResolution> {
  if (!isVehicleVinAddress(vin)) return { status: 'malformed' };
  const normalized = vin.toUpperCase();
  try {
    const key = `vin:${normalized}`;
    let pending = inflightProfileRpc.get(key);
    if (!pending) {
      pending = Promise.resolve(supabase.rpc('vehicle_by_vin_public', { p_vin: normalized }))
        .finally(() => inflightProfileRpc.delete(key));
      inflightProfileRpc.set(key, pending);
    }
    const { data, error } = await pending;
    if (error) return { status: 'unavailable' };
    if (!Array.isArray(data)) return { status: 'malformed' };
    if (data.length === 0) return { status: 'missing' };
    if (data.length !== 1) return { status: 'ambiguous' };
    const match = data[0];
    if (typeof match?.id !== 'string' || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(match.id)
      || typeof match.vin !== 'string' || match.vin.trim().toUpperCase() !== normalized) return { status: 'malformed' };
    return { status: 'resolved', id: match.id };
  } catch {
    return { status: 'unavailable' };
  }
}

export async function loadVehicleImpl({
  vehicleId,
  session,
  leadImageUrl,
  supabase,
  navigate,
  ranBatSyncRef,
  setLoading,
  setVehicle,
  setIsPublic,
  setLeadImageUrl,
  setVehicleImages,
  setTimelineEvents,
  onTimelineRead,
  setAuctionPulse,
}: LoadVehicleParams): Promise<RpcLoadResult> {
  const rpcLoaded: RpcLoadResult = { images: false, timeline: false, commentCount: null, observationCount: null };
  try {
    setLoading(true);

    // Accept both UUID format (with hyphens) and VIN format (17 chars alphanumeric)
    const isUUID = vehicleId && vehicleId.length >= 20 && vehicleId.includes('-');
    const isVIN = isVehicleVinAddress(vehicleId);

    if (!vehicleId || (!isUUID && !isVIN)) {
      console.error('Invalid vehicleId format:', vehicleId);
      navigate('/vehicles');
      return rpcLoaded;
    }

    if (isVIN) {
      // Resolve with the existing indexed public owner, then let every profile reader use a UUID.
      const resolution = await resolveVehicleVinAddress(vehicleId, supabase);
      if (resolution.status === 'resolved') {
        navigate(`/vehicle/${resolution.id}`, { replace: true });
      } else {
        console.warn('[VehicleProfile] VIN address unresolved:', resolution.status);
        setVehicle(null);
      }
      return rpcLoaded;
    }

    // OPTIMIZED: Try RPC first for fast loading, fallback to direct query if RPC fails
    let rpcData = null;
    let rpcError = null;

    // Only try RPC if vehicleId is a UUID (RPC expects UUID, not VIN)
    if (isUUID) {
      // Wrap RPC in a timeout so a hung connection never leaves the page in an infinite
      // "Loading vehicle..." state. 6 s, not 2.5 s: the RPC measures 0.5-1.8 s in
      // isolation, but in-browser it loses the connection-scheduling race under the
      // page's request flood (~57 vehicle_images requests observed 2026-06-10), so the
      // 2.5 s wrapper fired spuriously and the fallback cascade then DOUBLED the flood.
      // 6 s still fires well before the anon DB statement_timeout (15 s).
      const rpcTimeoutMs = 6000;
      const timeoutPromise = new Promise<{ data: null; error: Error }>((resolve) =>
        setTimeout(() => resolve({ data: null, error: new Error('get_vehicle_profile_data timed out') }), rpcTimeoutMs)
      );
      // Coalesce concurrent identical RPC calls (StrictMode double-mount was
      // observed firing this 3.7s query twice in parallel).
      const rpcPending = coalesceProfileRpc(supabase, vehicleId, () =>
        supabase.rpc('get_vehicle_profile_data', { p_vehicle_id: vehicleId }));
      const rpcResult = await Promise.race([
        rpcPending,
        timeoutPromise,
      ]);
      rpcData = rpcResult.data;
      rpcError = rpcResult.error;
      if (rpcError?.message?.includes('timed out') || rpcError?.message?.includes('statement timeout') || rpcError?.message?.includes('canceling')) {
        console.warn('[VehicleProfile] RPC timed out / cancelled — falling back to direct query');
      }
    }

    let vehicleData;

    if (rpcError || !rpcData || !rpcData.vehicle) {
      console.warn('[VehicleProfile] RPC load failed, using fallback query:', rpcError?.message || 'RPC returned null');
      console.warn('[VehicleProfile] RPC error details:', rpcError);
      console.warn('[VehicleProfile] RPC data:', rpcData);

      // Fallback to direct query — use explicit columns (not select(*)) for speed
      try {
        const { data, error } = await supabase
          .from('vehicles')
          .select('id,merged_into_vehicle_id,year,make,model,normalized_model,series,trim,is_replica,vin,primary_image_url,image_url,sale_price,nuke_estimate,nuke_estimate_confidence,status,is_public,sale_status,auction_outcome,auction_source,bat_auction_url,discovery_url,listing_url,listing_source,listing_location,uploaded_by,user_id,owner_id,color,interior_color,mileage,fuel_type,transmission,engine_size,engine_type,engine_displacement,horsepower,torque,drivetrain,body_style,doors,is_modified,modification_details,condition_rating,notes,created_at,updated_at,is_for_sale,is_draft,deleted_at,asking_price,current_value,msrp,msrp_source,completion_percentage,displacement,auction_end_date,bid_count,view_count,bat_sold_price,bat_sale_date,listing_title,bat_listing_title,bat_location,bat_seller,bat_lot_number,sale_date,ownership_verified,ownership_verified_at,data_quality_score,platform_source,discovery_source,profile_origin,listing_kind,reserve_status,origin_organization_id,origin_metadata,import_metadata,provenance_metadata,description_source,highlights,equipment,modifications,known_flaws,recent_service_history,title_status,location,observation_count,image_count')
          .eq('id', vehicleId)
          .or(PUBLIC_ROW_OR)
          .single();


        if (error) {
          console.error('[VehicleProfile] Fallback query ERROR:', error);
          console.error('[VehicleProfile] Error details:', { code: error.code, message: error.message, details: error.details, hint: error.hint });
          setVehicle(null);
          setLoading(false);
          return rpcLoaded;
        }

        if (!data) {
          console.error('[VehicleProfile] Fallback query returned no data (null/undefined)');
          setVehicle(null);
          setLoading(false);
          return rpcLoaded;
        }

        // A deleted stub redirects only to a car the public may open, as the reader answers: a stub whose target is
        // private (or deleted and unmerged) is a missing car, so its address never names the target.
        const stubTarget = data.deleted_at ? mergedTargetOf(data) : null;
        if (stubTarget) {
          const { data: target } = await supabase.from('vehicles').select('id')
            .eq('id', stubTarget).eq('is_public', true).or(PUBLIC_ROW_OR).maybeSingle();
          if (!target) {
            setVehicle(null);
            setLoading(false);
            return rpcLoaded;
          }
        }

        // The car is already here and the database is already slow: show it without its text rather than wait for it.
        // A merged record only redirects, so it needs no text.
        const description = mergedTargetOf(data) ? null
          : await readVehicleDescription(data.id, { client: supabase, waitMs: 2000 });
        vehicleData = { ...data, description };
      } catch (fallbackError) {
        console.error('[VehicleProfile] Fallback query exception:', fallbackError);
        setVehicle(null);
        setLoading(false);
        return rpcLoaded;
      }
    } else {
      vehicleData = rpcData.vehicle;

      // RPC caps images at 50 for performance (see get_vehicle_profile_data migration).
      // Truncation is detected by hitting that cap. Do NOT compare against
      // stats.image_count: it is the UNFILTERED total while rpcData.images is
      // filtered (docs/dupes/e2e excluded), so the counts mismatch for almost
      // every vehicle and forced a full unbounded vehicle_images refetch.
      const RPC_IMAGE_CAP = 50;
      const rpcImageCount = Array.isArray(rpcData.images) ? rpcData.images.length : 0;
      const rpcImagesTruncated = rpcImageCount >= RPC_IMAGE_CAP;

      if (rpcData.images && rpcImageCount > 0) {
        // Paint the RPC batch immediately — even when truncated — so heavy
        // vehicles show a gallery right away instead of waiting on the full
        // paginated fetch (loadVehicleImages still runs to complete the set).
        setVehicleImages(rpcData.images.map((img: any) => img.image_url));
        rpcLoaded.images = !rpcImagesTruncated;
      }
      if (Array.isArray(rpcData.timeline_events)) {
        // Merge work_sessions into timeline events (work_sessions table has RLS,
        // so the RPC returns them separately via SECURITY DEFINER)
        const events = [...rpcData.timeline_events];
        if (Array.isArray(rpcData.work_sessions)) {
          for (const ws of rpcData.work_sessions) {
            events.push({
              id: ws.id,
              vehicle_id: vehicleId,
              event_date: ws.session_date,
              event_type: 'work_session',
              title: ws.title,
              category: ws.work_type,
              cost_amount: ws.total_job_cost ?? null,
              metadata: {
                work_type: ws.work_type,
                image_count: ws.image_count,
                duration_minutes: ws.duration_minutes,
                total_parts_cost: ws.total_parts_cost,
                total_labor_cost: ws.total_labor_cost,
                total_job_cost: ws.total_job_cost,
                work_description: ws.work_description,
                status: ws.status,
                source: 'work_sessions',
              },
            });
          }
        }
        const sortByDateDesc = (arr: any[]) => arr.sort((a: any, b: any) => {
          const da = a.event_date || '';
          const db = b.event_date || '';
          return db.localeCompare(da);
        });
        // Paint the timeline NOW — do not gate first paint on image_sets.
        sortByDateDesc(events);
        onTimelineRead?.({
          timeline: 'ready',
          work: Array.isArray(rpcData.work_sessions) ? 'ready' : 'unavailable',
        });
        setTimelineEvents(events);
        rpcLoaded.timeline = true;
        // RPC doesn't include image_sets — supplement asynchronously and merge
        // when (if) it lands. This query was measured at 15s/HTTP 500 for anon
        // (RLS policy timeout) and was the single biggest stall in signed-out
        // first paint: awaiting it held the timeline (and everything sequenced
        // after) to t+19s. Photo sessions are supplementary — never blocking.
        void (async () => {
          try {
            const { data: imageSets } = await supabase
              .from('image_sets')
              .select('id, name, session_start, session_end, session_duration_minutes, metadata, event_date')
              .eq('vehicle_id', vehicleId)
              .order('session_start', { ascending: false });
            if (!Array.isArray(imageSets) || imageSets.length === 0) return;
            const sessionEvents = imageSets.map((s: any) => ({
              id: s.id,
              vehicle_id: vehicleId,
              event_date: s.event_date || (s.session_start ? String(s.session_start).slice(0, 10) : null),
              event_type: 'photo_session',
              title: s.name || 'Photo session',
              metadata: {
                ...(s.metadata || {}),
                session_start: s.session_start,
                session_end: s.session_end,
                session_duration_minutes: s.session_duration_minutes,
                source: 'context_stitcher',
              },
            }));
            setTimelineEvents((prev: any[]) => {
              const have = new Set((prev || []).map((e: any) => e.id));
              const merged = [...(prev || []), ...sessionEvents.filter((e: any) => !have.has(e.id))];
              return sortByDateDesc(merged);
            });
          } catch { /* ignore — image_sets is supplementary */ }
        })();
      }
      // Extract counts from RPC stats to avoid separate count queries
      if (rpcData.stats) {
        if (typeof rpcData.stats.comment_count === 'number') rpcLoaded.commentCount = rpcData.stats.comment_count;
        if (typeof rpcData.stats.observation_count === 'number') rpcLoaded.observationCount = rpcData.stats.observation_count;
      }

    }

    rpcLoaded.observationCount = observationTotal(rpcLoaded.observationCount, vehicleData);

    // A vehicle merged into another stays at its old address as a stub: no photos, no owner, only the specs it was
    // created with (2026-10-16: an owner's old link opened a bare "NO IMAGES" page for a car with 1,800 photos under
    // its merge target). Send the visitor to the record that holds the data; replace, so Back does not bounce again.
    const mergedTarget = mergedTargetOf(vehicleData);
    if (mergedTarget) {
      navigate(`/vehicle/${mergedTarget}`, { replace: true });
      return rpcLoaded;
    }

    // For non-authenticated users, only show public vehicles
    if (!session && !vehicleData.is_public) {
      navigate('/login');
      return rpcLoaded;
    }

    // Set vehicle state
    const processedVehicle = { ...vehicleData, isPublic: vehicleData.is_public ?? vehicleData.isPublic };
    setVehicle(processedVehicle);
    setIsPublic(vehicleData.is_public ?? true);

    // Initialize leadImageUrl from primary_image_url if available
    const primaryImg = (vehicleData as any)?.primary_image_url || (vehicleData as any)?.primaryImageUrl || (vehicleData as any)?.image_url;
    const primaryImgLower = typeof primaryImg === 'string' ? primaryImg.toLowerCase() : '';
    const primaryImgLooksWrong =
      primaryImgLower.includes('import_queue') ||
      primaryImgLower.includes('organization-logos/') ||
      primaryImgLower.includes('organization_logos/') ||
      isPromoGraphic(primaryImg);
    const primaryImgMismatch = isMismatchedVehicleImage(primaryImg, vehicleData.id);
    if (primaryImg && !leadImageUrl && !primaryImgLooksWrong && !primaryImgMismatch) {
      setLeadImageUrl(primaryImg);
    }

      // Derive auction pulse for header (prefer vehicle_events over stale vehicles.* fields)
    try {
      let arr: any[] = [];
      let allEventsRead = false;
      try {
        const { data, error } = await supabase
          .from('vehicle_events')
          .select('id, source_platform, source_url, event_type, event_status, ended_at, current_price, currency_code, bid_count, watcher_count, view_count, final_price, sold_at, metadata, updated_at')
          .is('duplicate_of_event_id', null)
          .eq('vehicle_id', vehicleData.id)
          .order('updated_at', { ascending: false })
          .limit(10);
        arr = Array.isArray(data) ? data : [];
        allEventsRead = !error && Array.isArray(data) && data.length < 10;
      } catch {
        // ignore
      }
      // Keep historical asset outcome separate from a qualified current episode.
      const vOutcome = String((vehicleData as any)?.auction_outcome || '').toLowerCase();
      const vSaleStatus = String((vehicleData as any)?.sale_status || '').toLowerCase();
      // IMPORTANT: sale_price alone is not a "sold" signal (it can be a high bid for RNM/no-sale auctions).
      const best = buildAuctionPulseForVehicle(arr, vehicleData);

      // Fallback: if we can't access vehicle_events due to RLS, still treat BaT-discovered vehicles as "auction mode"
      // so we hide Claim/Set-price and show a link to the listing.
      const vd = (vehicleData ?? {}) as Record<string, unknown>;
      const fallbackListingUrl =
        (vehicleData as any)?.bat_auction_url ||
        (String((vehicleData as any)?.discovery_url || '').includes('bringatrailer.com/listing/')
          ? String((vehicleData as any)?.discovery_url)
          : null) ||
        // sync-live-auctions writes the live listing's URL to listing_url only
        (String(vd.listing_url || '').includes('bringatrailer.com/listing/')
          ? String(vd.listing_url)
          : null);

      // Live-sync rows carry the auction on the vehicle: sale_status 'auction_live' + a future end.
      const vEnd = Date.parse(String(vd.auction_end_date || ''));
      const vehicleAuctionLive = vSaleStatus === 'auction_live' && Number.isFinite(vEnd) && vEnd > Date.now();
      const num = (x: unknown) => (x == null || x === '' || !Number.isFinite(Number(x)) ? null : Number(x));

      // Determine listing_status from vehicle data (fallback). DO NOT infer sold from sale_price alone.
      const inferredStatus = (() => {
        if (vOutcome === 'reserve_not_met' || vOutcome === 'no_sale') return vOutcome;
        if (vSaleStatus === 'sold' || vOutcome === 'sold') return 'sold';
        if (vehicleAuctionLive) return 'active';
        return vOutcome || 'unknown';
      })();

      const effective = best?.listing_url && best?.platform
        ? best
        : (fallbackListingUrl
            ? ({
                external_listing_id: null,
                platform: 'bat',
                listing_url: fallbackListingUrl,
                listing_status: inferredStatus,
                end_date: (vehicleData as any)?.auction_end_date || null,
                // The live sync writes the bid to high_bid (since 20260927195000); rows it has not
                // rewritten yet still hold it in sale_price, which on a live row is a bid, not a sale.
                current_bid:
                  num(vd.high_bid) ??
                  num(vd.current_bid) ??
                  (vehicleAuctionLive ? num(vd.sale_price) : null),
                bid_count: num(vd.bid_count) ?? num((vd.origin_metadata as Record<string, unknown> | null)?.bid_count),
                watcher_count: null,
                view_count: null,
                comment_count: null,
                final_price: (inferredStatus === 'sold' && typeof (vehicleData as any)?.sale_price === 'number') ? (vehicleData as any).sale_price : null,
                sold_at: inferredStatus === 'sold' ? ((vehicleData as any)?.sold_at || null) : null,
                updated_at: (vehicleData as any)?.updated_at || null,
              } as any)
            : null);

      if (effective?.listing_url && effective?.platform) {
        // CRITICAL: Only load comments/bids if vehicle actually came from this BAT listing
        // Don't load BAT comments for KSL vehicles
        const effectivePlatform = String((effective as any)?.platform || '').toLowerCase().replace(/[_\-\s]+/g, '');
        const effectiveUrl = String((effective as any)?.listing_url || '').toLowerCase();
        const isFromBat = effectivePlatform === 'bat' || effectivePlatform === 'bringatrailer' || effectiveUrl.includes('bringatrailer.com');
        const isFromKsl = effectiveUrl.includes('ksl.com') || effectivePlatform === 'ksl';
        const shouldLoadComments = isFromBat && !isFromKsl;

        // Lightweight comment telemetry (best-effort; table may not exist in some envs)
        // IMPORTANT: Separate bids from comments - don't combine them
        let bidCount: number | null = typeof (effective as any)?.bid_count === 'number' ? (effective as any).bid_count : null;
        let commentCount: number | null = null; // Only non-bid comments
        let lastBidAt: string | null = null;
        let lastCommentAt: string | null = null;
        let reads: AuctionPulseReads | undefined;
        let countedComments: number | undefined; // the count as read, for the header's own count

        try {
          // Only query comments if vehicle actually came from BAT
          const [
            bidCountResult,
            commentCountResult,
            lastBid,
            lastComment,
            lastSeller
          ] = await Promise.all([
            // Count only bids (where bid_amount is not null)
            (shouldLoadComments && bidCount === null)
              ? supabase
                  .from('auction_comments')
                  .select('id,canonical:auction_events_canonical(id)', { count: 'exact', head: true }).or('auction_event_id.is.null,canonical.not.is.null')
                  .eq('vehicle_id', vehicleData.id)
                  .in('source_url', auctionSourceUrlVariants(effective.listing_url)) // CRITICAL: Only comments from this listing (using source_url field)
                  .not('bid_amount', 'is', null)
              : Promise.resolve({ count: bidCount || 0 } as any),
            // Count only non-bid comments (where bid_amount is null or comment_type != 'bid')
            shouldLoadComments
              ? supabase
                  .from('auction_comments')
                  .select('id,canonical:auction_events_canonical(id)', { count: 'exact', head: true }).or('auction_event_id.is.null,canonical.not.is.null')
                  .eq('vehicle_id', vehicleData.id)
                  .in('source_url', auctionSourceUrlVariants(effective.listing_url)) // CRITICAL: Only comments from this listing (using source_url field)
                  .or('bid_amount.is.null,comment_type.neq.bid')
              : Promise.resolve({ count: 0 } as any),
            shouldLoadComments
              ? supabase
                  .from('auction_comments')
                  .select('posted_at, author_username,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null')
                  .eq('vehicle_id', vehicleData.id)
                  .in('source_url', auctionSourceUrlVariants(effective.listing_url)) // CRITICAL: Only comments from this listing (using source_url field)
                  .not('bid_amount', 'is', null)
                  .order('posted_at', { ascending: false })
                  .limit(1)
                  .maybeSingle()
              : Promise.resolve({ data: null } as any),
            shouldLoadComments
              ? supabase
                  .from('auction_comments')
                  .select('posted_at,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null')
                  .eq('vehicle_id', vehicleData.id)
                  .in('source_url', auctionSourceUrlVariants(effective.listing_url)) // CRITICAL: Only comments from this listing (using source_url field)
                  .or('bid_amount.is.null,comment_type.neq.bid')
                  .order('posted_at', { ascending: false })
                  .limit(1)
                  .maybeSingle()
              : Promise.resolve({ data: null } as any),
            shouldLoadComments
              ? supabase
                  .from('auction_comments')
                  .select('author_username,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null')
                  .eq('vehicle_id', vehicleData.id)
                  .in('source_url', auctionSourceUrlVariants(effective.listing_url)) // CRITICAL: Only comments from this listing (using source_url field)
                  .eq('is_seller', true)
                  .order('posted_at', { ascending: false })
                  .limit(1)
                  .maybeSingle()
              : Promise.resolve({ data: null } as any),
          ]);

          if (bidCount === null) bidCount = typeof (bidCountResult as any)?.count === 'number' ? (bidCountResult as any).count : null;
          commentCount = typeof (commentCountResult as any)?.count === 'number' ? (commentCountResult as any).count : null;
          if (shouldLoadComments && commentCount !== null && !(commentCountResult as any)?.error) countedComments = commentCount;
          // A live-sync listing whose comments have not been extracted has no rows here: that is
          // "not read yet", not zero bids, so show unknown rather than 0.
          if (vehicleAuctionLive && !best) {
            if (bidCount === 0) bidCount = null;
            if (commentCount === 0) commentCount = null;
          }
          lastBidAt = (lastBid as any)?.data?.posted_at || null;
          lastCommentAt = (lastComment as any)?.data?.posted_at || null;
          const winnerName = String((lastBid as any)?.data?.author_username || '').trim() || null;
          const sellerUsername = String((lastSeller as any)?.data?.author_username || '').trim() || null;
          (effective as any).winner_name = winnerName;
          (effective as any).seller_username = sellerUsername;
          if (allEventsRead && effective === best && shouldLoadComments
            && ![bidCountResult, commentCountResult, lastBid, lastComment, lastSeller].some((read: any) => read?.error)) {
            reads = {
              events: { data: arr.filter(row => row.source_url === String((effective as any).listing_url)), error: null },
              comments: [commentCountResult, lastBid, lastComment, lastSeller],
            };
          }
        } catch {
          // ignore telemetry failures
        }

        setAuctionPulse({
          external_listing_id: (effective as any).external_listing_id || null,
          platform: String((effective as any).platform),
          listing_url: String((effective as any).listing_url),
          listing_status: String((effective as any).listing_status || ''),
          end_date: (effective as any).end_date || null,
          current_bid: typeof (effective as any).current_bid === 'number' ? (effective as any).current_bid : null,
          bid_count: bidCount, // Use separated bid count
          watcher_count: typeof (effective as any).watcher_count === 'number' ? (effective as any).watcher_count : null,
          view_count: typeof (effective as any).view_count === 'number' ? (effective as any).view_count : null,
          comment_count: commentCount, // Only non-bid comments
          final_price: typeof (effective as any).final_price === 'number' ? (effective as any).final_price : null,
          sold_at: (effective as any).sold_at || null,
          last_bid_at: lastBidAt,
          last_comment_at: lastCommentAt,
          updated_at: (effective as any).updated_at || null,
          currency_code: (effective as any)?.currency_code ?? null,
          source_observed_at: (effective as any)?.source_observed_at ?? null,
          metadata: (effective as any).metadata ?? null,
          winner_name: (effective as any).winner_name ?? null,
          seller_username: (effective as any).seller_username ?? null,
        }, reads, countedComments);

        // Best-effort: if this is a BaT listing and we don't yet have end_date/final_price,
        // trigger a server-side sync once per page load so the header can show a real countdown / sold price.
        try {
          const isBat = String((effective as any).platform || '').toLowerCase() === 'bat';
          const extId = (effective as any).external_listing_id ? String((effective as any).external_listing_id) : null;
          const needsSync =
            isBat &&
            !!extId &&
            (!((effective as any).end_date) || (typeof (effective as any).final_price !== 'number'));

          if (needsSync && ranBatSyncRef.current !== extId) {
            ranBatSyncRef.current = extId;
            supabase.functions
              .invoke('sync-bat-listing', { body: { externalListingId: extId } })
              .then(async () => {
                // Refresh latest listing rows and re-derive pulse.
                const result = await supabase
                  .from('vehicle_events')
                  .select('id, source_platform, source_url, event_type, event_status, ended_at, current_price, currency_code, bid_count, watcher_count, view_count, final_price, sold_at, metadata, updated_at')
                  .is('duplicate_of_event_id', null)
                  .eq('vehicle_id', vehicleData.id)
                  .order('updated_at', { ascending: false })
                  .limit(10);
                const merged = buildAuctionPulseFromReadResult(result, vehicleData.id);
                setAuctionPulse((prev: any) => merged ? ({ ...(prev || {}), ...merged }) : null);
              })
              .catch(() => {});
          }
        } catch {
          // non-blocking
        }
      } else {
        setAuctionPulse(null);
      }
    } catch {
      setAuctionPulse(null);
    }

  } catch (error) {
    if (error instanceof ViewerReadInvalidatedError) return rpcLoaded;
    console.error('Error loading vehicle:', error);
    navigate('/vehicles');
  } finally {
    setLoading(false);
  }
  return rpcLoaded;
}
