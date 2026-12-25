import React, { useState, useEffect, useCallback, useMemo, useRef } from 'react';
import { supabase } from '../../lib/supabase';
import { fetchVehicleImages } from '../../lib/fetchVehicleImages';
import { ViewerReadInvalidatedError } from '../../lib/viewerScopedInflight';
import type { Session } from '@supabase/supabase-js';
import { globalUploadStatusService } from '../../services/globalUploadStatusService';
import { GalleryUploadQueue } from '../../services/uploadQueueService';
import { sortImagesByPriority } from '../../services/imageDisplayPriority';
import ImageLightbox from '../image/ImageLightbox';
import { SensitiveImageOverlay } from './SensitiveImageOverlay';
import ImageZoneSection, { groupImagesByZone } from './ImageZoneSection';
import { ImageSetService } from '../../services/imageSetService';
import { OnboardingSlideshow } from '../onboarding/OnboardingSlideshow';
import type { GalleryFilter } from '../../pages/vehicle-profile/VehicleProfileContext';
import { isRelatedFieldImage, useVehicleImageEvidence } from '../../pages/vehicle-profile/hooks/useVehicleImageEvidence';

/** Profile toolbar mode: maps to viewMode + groupBySource + chronologicalMode */
export type GalleryViewMode = 'ZONES' | 'GRID' | 'FULL' | 'INFO' | 'SESSIONS' | 'CATEGORY' | 'CHRONO' | 'SOURCE';

export type GalleryReadCount = { vehicleId: string; filterKey: string; shown: number; partial: boolean; failed?: boolean; carsBidsMedia?: boolean; carsBidsUrl?: string };
export type GalleryAnalysisRead = {
  vehicleId: string;
  viewerKey: string;
  status: 'loading' | 'error' | 'ready';
  images: Array<{ id: string; ai_scan_metadata?: Record<string, any> | null }>;
  partial: boolean;
  readAt: string | null;
};

interface ImageGalleryProps {
  vehicleId: string;
  onImagesUpdated?: () => void;
  showUpload?: boolean;
  /**
   * Optional fallback URLs (e.g., scraped listing images) to prevent "empty" profiles
   * when `vehicle_images` has not been backfilled yet.
   */
  fallbackImageUrls?: string[];
  fallbackLabel?: string;
  /**
   * Optional source URL for fallback images (e.g. BaT listing URL) so imported rows
   * preserve provenance.
   */
  fallbackSourceUrl?: string;
  /**
 * When set (e.g. from vehicle profile toolbar), drives view mode and sort/group.
 * ZONES → zone sections, GRID → grid, FULL → masonry, INFO → list, SESSIONS → bundles,
 * CATEGORY/CHRONO/SOURCE → grid with the corresponding grouping/sort mode forced on.
   */
  galleryView?: GalleryViewMode;
  /** Cross-column gallery filter from vehicle profile context. */
  galleryFilter?: GalleryFilter | null;
  onReadCount?: (read: GalleryReadCount) => void;
  /** The same eligible, deduplicated inventory used by the gallery, before topic filters. */
  onAnalysisRead?: (read: GalleryAnalysisRead) => void;
  viewerKey?: string;
  // NEW: Image Set features (optional - defaults maintain existing behavior)
  selectMode?: boolean;
  selectedImages?: Set<string>;
  onSelectionChange?: (selected: Set<string>) => void;
  showPriority?: boolean;
  showSetCount?: boolean;
  filteredSetId?: string | null;
  onAddToSetRequested?: (imageIds: string[]) => void;
}

interface ImageTag {
  id: string;
  x: number;
  y: number;
  text: string;
  type: string;
  isEditing?: boolean;
}

const TAG_TYPES = [
  { value: 'part', label: 'Part' },
  { value: 'damage', label: 'Damage' },
  { value: 'modification', label: 'Modification' },
  { value: 'tool', label: 'Tool' }
];

// exif_data and ai_scan_metadata are NOT selected whole: together they were
// ~80% of the list payload (ai_scan_metadata alone 62% — multi-MB deep_analysis
// blobs the gallery never renders). Only the sub-keys the gallery actually
// reads come down, as PostgREST arrow projections; rehydrateGalleryRows folds
// them back into the nested shapes consumers expect.
const GALLERY_IMAGE_SELECT =
  'id, image_url, thumbnail_url, medium_url, large_url, variants, is_primary, position, caption, created_at, taken_at, source, source_url, user_id, is_sensitive, sensitive_type, is_document, document_category, ai_last_scanned, angle, category, storage_path, file_hash, vehicle_zone, photo_quality_score, condition_score, damage_flags, image_medium, ' +
  'ai_tier1:ai_scan_metadata->tier_1_analysis, ai_classification:ai_scan_metadata->classification, ai_deep_condition_score:ai_scan_metadata->deep_analysis->condition_detail->overall_score, ai_fabrication_stage:ai_scan_metadata->deep_analysis->>fabrication_stage, ' +
  // byok_deep_analysis is where the deep-analysis drain actually writes (the deep_analysis
  // key above is legacy and unfed). Project its scalars + the small components_seen array so
  // analyzed tiles can show scene/phase/what's-in-it. See engineering-manual Ch.19.
  'ai_byok_scene:ai_scan_metadata->byok_deep_analysis->>scene_type, ai_byok_phase:ai_scan_metadata->byok_deep_analysis->>build_phase_guess, ai_byok_narrative:ai_scan_metadata->byok_deep_analysis->>narrative_one_line, ai_byok_components:ai_scan_metadata->byok_deep_analysis->components_seen, ' +
  'ai_review_version:ai_scan_metadata->byok_deep_analysis->>prompt_version, ai_review_observation:ai_scan_metadata->byok_deep_analysis->>observation_id, ' +
  'ai_legacy_classifier:ai_scan_metadata->>classifier, ai_legacy_scene:ai_scan_metadata->>scene_class, ai_legacy_phase:ai_scan_metadata->>phase, ' +
  'exif_source_url:exif_data->>source_url, exif_discovery_url:exif_data->>discovery_url, exif_original_url:exif_data->>original_url, exif_listing_urls:exif_data->listing_urls, exif_listing_positions:exif_data->listing_positions, exif_auction_start_date:exif_data->>auction_start_date, exif_listed_date:exif_data->>listed_date, exif_start_date:exif_data->>start_date, exif_auction_end_date:exif_data->>auction_end_date, exif_end_date:exif_data->>end_date, exif_camera:exif_data->camera, exif_location:exif_data->location';

const compactObject = (obj: Record<string, any>): Record<string, any> | null => {
  const out: Record<string, any> = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== null && v !== undefined) out[k] = v;
  }
  return Object.keys(out).length > 0 ? out : null;
};

// Fold the flat arrow-projection aliases back into the nested exif_data /
// ai_scan_metadata objects that this component and ImageZoneSection read.
const rehydrateGalleryRows = (rows: any[]): any[] =>
  (rows || []).map((r: any) => {
    if (!r || typeof r !== 'object') return r;
    const {
      ai_tier1, ai_classification, ai_deep_condition_score, ai_fabrication_stage,
      ai_byok_scene, ai_byok_phase, ai_byok_narrative, ai_byok_components,
      ai_review_version, ai_review_observation,
      ai_legacy_classifier, ai_legacy_scene, ai_legacy_phase,
      exif_source_url, exif_discovery_url, exif_original_url, exif_listing_urls,
      exif_listing_positions, exif_auction_start_date, exif_listed_date,
      exif_start_date, exif_auction_end_date, exif_end_date, exif_camera, exif_location,
      ...rest
    } = r;
    return {
      ...rest,
      ai_scan_metadata: compactObject({
        classifier: ai_legacy_classifier,
        scene_class: ai_legacy_scene,
        phase: ai_legacy_phase,
        tier_1_analysis: ai_tier1,
        classification: ai_classification,
        deep_analysis: compactObject({
          condition_detail: ai_deep_condition_score != null ? { overall_score: ai_deep_condition_score } : null,
          fabrication_stage: ai_fabrication_stage,
        }),
        byok_deep_analysis: compactObject({
          prompt_version: ai_review_version,
          observation_id: ai_review_observation,
          scene_type: ai_byok_scene,
          build_phase_guess: ai_byok_phase,
          narrative_one_line: ai_byok_narrative,
          components_seen: ai_byok_components,
        }),
      }),
      exif_data: compactObject({
        source_url: exif_source_url,
        discovery_url: exif_discovery_url,
        original_url: exif_original_url,
        listing_urls: exif_listing_urls,
        listing_positions: exif_listing_positions,
        auction_start_date: exif_auction_start_date,
        listed_date: exif_listed_date,
        start_date: exif_start_date,
        auction_end_date: exif_auction_end_date,
        end_date: exif_end_date,
        camera: exif_camera,
        location: exif_location,
      }),
    };
  });

type LoadCoverage = { loaded: number; total: number };
const fetchGalleryImages = async (
  vehicleId: string,
  onLoadCoverage?: (coverage: LoadCoverage) => void,
  onFirstPage?: (page: { rows: any[]; coverage: LoadCoverage }) => void,
): Promise<any[]> =>
  rehydrateGalleryRows(
    await fetchVehicleImages<any>(vehicleId, GALLERY_IMAGE_SELECT, { includeMismatchFilter: true, onLoadCoverage, onFirstPage }),
  );
const UNKNOWN_DEVICE_FINGERPRINT = 'Unknown-Unknown-Unknown-Unknown';

// Convert a Supabase storage URL to an on-the-fly transform URL.
// Uses Supabase Image Transformations: /render/image/public/{path}?width=N&quality=Q
const supabaseTransformUrl = (url: string | undefined, width: number, quality = 60): string => {
  if (!url) return '';
  // Only transform Supabase storage URLs
  const match = url.match(/^(https:\/\/[^/]+\.supabase\.co)\/storage\/v1\/object\/public\/(.+)$/);
  if (!match) return url;
  // resize=contain required — Supabase /render/image defaults to resize=cover which crops portrait iPhone photos.
  return `${match[1]}/storage/v1/render/image/public/${match[2]}?width=${width}&quality=${quality}&resize=contain`;
};

// Helper function to get optimal image URL based on variants
const getOptimalImageUrl = (image: any, size: 'thumbnail' | 'medium' | 'large' | 'full' = 'medium'): string => {
  // For 'full', prioritize variants.full if it exists (true original), otherwise use image_url
  if (size === 'full') {
    // Check if variants.full exists (this is the true original uploaded)
    if (image.variants && typeof image.variants === 'object' && image.variants.full) {
      return image.variants.full;
    }
    // If image_url contains variant paths, try to construct original
    if (image.image_url) {
      const url = image.image_url;
      // Check if URL is a variant path and try to construct original
      if (url.includes('/images/large/') || url.includes('/images/medium/') || url.includes('/images/thumbnail/')) {
        // Replace variant path with base images path to get original
        const originalUrl = url
          .replace('/images/large/', '/images/')
          .replace('/images/medium/', '/images/')
          .replace('/images/thumbnail/', '/images/');
        return originalUrl;
      }
      // If large_url exists and doesn't contain variant paths, it might be the original
      if (image.large_url && image.large_url !== image.image_url) {
        if (!image.large_url.includes('/large/') && !image.large_url.includes('/medium/') && !image.large_url.includes('/thumbnail/')) {
          return image.large_url;
        }
      }
    }
    // Fallback to image_url
    return image.image_url || '';
  }
  
  // First check if variants JSONB exists and has the requested size
  if (image.variants && typeof image.variants === 'object') {
    const variant = image.variants[size];
    if (variant) return variant;
    
    // Fallback order: try other sizes in order of preference. An empty variants object ({} on every
    // iPhoto, archive and upload row) must not short-circuit to the original: a 241 px tile loading a
    // 3024x4032 original made one profile view 198 MB (measured 2026-10-13). Transform instead.
    if (size === 'thumbnail') {
      return image.variants.thumbnail || image.variants.medium || image.thumbnail_url || supabaseTransformUrl(image.image_url, 200);
    } else if (size === 'medium') {
      return image.variants.medium || image.variants.large || image.variants.thumbnail || image.medium_url || supabaseTransformUrl(image.image_url, 800);
    } else if (size === 'large') {
      return image.variants.large || image.variants.full || image.variants.medium || image.large_url || supabaseTransformUrl(image.image_url, 1600);
    }
  }
  
  // Fallback to column-based URLs, using Supabase image transforms when no variant exists
  if (size === 'thumbnail') return image.thumbnail_url || supabaseTransformUrl(image.image_url, 200);
  if (size === 'medium') return image.medium_url || supabaseTransformUrl(image.image_url, 800);
  if (size === 'large') return image.large_url || supabaseTransformUrl(image.image_url, 1600);
  return image.image_url;
};

// A Cars & Bids thumbnail and full-size render share the complete, case-sensitive
// media path after the CDN options. A set, a filename or a VIN cannot identify
// the photo. Signed-out projections withhold EXIF. Only group renders of the
// identical path there and never infer an auction ID from the media host.
function carsBidsRender(row: any) {
  if (row?.source !== 'external_import' || row.user_id || row.is_sensitive || row.is_document) return null;
  const file = /^https:\/\/media\.carsandbids\.com\/cdn-cgi\/image\/([^/]+)\/([^/?#]+\/(?:photos|attachments)\/[^?#]+)/.exec(row.image_url);
  if (!file) return null;
  const refs = [row.exif_data?.source_url, row.exif_data?.discovery_url].filter(Boolean);
  const lots = refs.map(url => /^https:\/\/carsandbids\.com\/auctions\/([A-Za-z0-9]+)(?:\/[-a-zA-Z0-9_]+)?\/?$/.exec(url));
  const lot = lots[0];
  if (lots.length && (!lot || lots.some(match => match?.[1] !== lot[1]))) return null;
  return { lot: lot?.[1], url: lot?.[0], key: (lot?.[1] ?? '') + '/' + file[2], width: Number(file[1].match(/(?:^|,)width=(\d+)/)?.[1]) || 0 };
}

function carsBidsGallery(rows: any[]) {
  const photos: any[] = [];
  const seen = new Map<string, { at: number; width: number }>();
  let singleLot = true;
  let first: ReturnType<typeof carsBidsRender> = null;
  for (const row of rows) {
    const render = carsBidsRender(row);
    if (!render) { singleLot = false; photos.push(row); continue; }
    first ??= render;
    if (render.lot !== first.lot) singleLot = false;
    const prior = seen.get(render.key);
    if (!prior) {
      seen.set(render.key, { at: photos.length, width: render.width });
      photos.push(row);
    } else {
      const current = photos[prior.at];
      // Never move a citation, analysis or caption onto a different image ID.
      const currentEvidence = !!(current.ai_scan_metadata || current.caption);
      const nextEvidence = !!(row.ai_scan_metadata || row.caption);
      if (currentEvidence && nextEvidence) photos.push(row);
      else if (nextEvidence || (!currentEvidence && !current.is_primary && (row.is_primary || render.width > prior.width))) {
        photos[prior.at] = row;
        prior.width = render.width;
      }
    }
  }
  return { photos: photos.length === rows.length ? rows : photos, media: singleLot && !!first, url: singleLot ? first?.url : undefined };
}

const getImportedSourceDomain = (image: any): string | null => {
  try {
    const src = String(image?.exif_data?.source_url || image?.exif_data?.discovery_url || '').trim();
    if (!src || !src.startsWith('http')) return null;
    const u = new URL(src);
    return u.hostname.replace(/^www\./, '');
  } catch {
    return null;
  }
};

// Detect image source from storage_path or other metadata
const getImageSource = (image: any): { type: string; label: string; color: string; logoUrl?: string } => {
  const storagePath = String(image?.storage_path || image?.image_url || '').toLowerCase();
  const imageUrl = String(image?.image_url || '').toLowerCase();
  const source = image?.source;
  
  // Check explicit source field first
  if (source === 'bat_import' || storagePath.includes('bat_import') || imageUrl.includes('bringatrailer.com')) {
    return {
      type: 'bat',
      label: 'BaT',
      color: 'var(--error)',
      logoUrl: '/vendor/bat/favicon.ico' // Use local vendor favicon for better quality
    };
  }
  if (source === 'organization_import' || storagePath.includes('organization_import') || storagePath.includes('collective')) {
    return {
      type: 'org',
      label: 'Dealer',
      color: 'var(--accent)',
      logoUrl: undefined // Will be set from organization data
    };
  }
  if (source === 'external_import' || storagePath.includes('external_import')) {
    return { type: 'external', label: 'External', color: 'var(--accent)' };
  }
  if (storagePath.includes('import_queue')) {
    return { type: 'queue', label: 'Queue', color: 'var(--warning)' };
  }
  if (image?.is_external || image?.source === 'external_import') {
    return { type: 'external', label: 'External', color: 'var(--accent)' };
  }

  // Check if URL is from a known CDN
  if (imageUrl.includes('cdn.dealeraccelerate.com')) {
    return {
      type: 'org',
      label: 'Dealer',
      color: 'var(--accent)',
      logoUrl: 'https://www.collectiveauto.com/assets/collective/logo-83823e1f57b2700658375bf3477ed1c2.svg'
    };
  }

  // Default: user upload
  return { type: 'user', label: 'User', color: 'var(--success)' };
};

const parseBatUploadMonth = (url: string): string | null => {
  try {
    const m = url.match(/\/wp-content\/uploads\/(\d{4})\/(\d{2})\//);
    if (!m?.[1] || !m?.[2]) return null;
    const y = Number(m[1]);
    const mo = Number(m[2]);
    if (!Number.isFinite(y) || !Number.isFinite(mo) || y < 1990 || y > 2100 || mo < 1 || mo > 12) return null;
    const d = new Date(Date.UTC(y, mo - 1, 1, 0, 0, 0));
    return d.toISOString();
  } catch {
    return null;
  }
};

const getEffectiveImageDate = (image: any, auctionStartDate: string | null = null): { iso: string | null; label: string; isApproximate: boolean } => {
  const createdAt = typeof image?.created_at === 'string' ? image.created_at : null;
  const takenAt = typeof image?.taken_at === 'string' ? image.taken_at : null;
  const exif = image?.exif_data || {};
  const isImported = image?.source === 'external_import' || image?.source === 'bat_import' || image?.source === 'organization_import' || image?.is_external;

  const createdMs = createdAt ? new Date(createdAt).getTime() : NaN;
  const takenMs = takenAt ? new Date(takenAt).getTime() : NaN;
  const takenLooksSynthetic = Number.isFinite(createdMs) && Number.isFinite(takenMs) && Math.abs(createdMs - takenMs) < 60_000;

  if (takenAt && !isImported) return { iso: takenAt, label: '', isApproximate: false };

  if (isImported) {
    // For BaT images, use auction start date (day vehicle was listed) as the base date
    // All listing photos are from the auction start date (approximately)
    if (auctionStartDate && (image?.source === 'bat_import' || image?.source === 'external_import')) {
      return { iso: auctionStartDate, label: '', isApproximate: true };
    }
    
    const auctionStart = exif.auction_start_date || exif.listed_date || exif.start_date;
    const auctionEnd = exif.auction_end_date || exif.end_date;
    if (auctionStart) return { iso: String(auctionStart), label: ' (Auction)', isApproximate: true };
    if (auctionEnd) {
      // If we only have end date, approximate start as end - 7 days
      const end = new Date(auctionEnd);
      const start = new Date(end);
      start.setDate(start.getDate() - 7);
      return { iso: start.toISOString().split('T')[0], label: ' (Auction)', isApproximate: true };
    }

    const url = String(image?.image_url || image?.variants?.full || image?.variants?.large || '').trim();
    if (url.includes('bringatrailer.com/wp-content/uploads/')) {
      const derived = parseBatUploadMonth(url);
      if (derived) return { iso: derived, label: ' (BaT)', isApproximate: true };
    }

    if (takenAt && !takenLooksSynthetic) return { iso: takenAt, label: '', isApproximate: false };
    if (createdAt) return { iso: createdAt, label: ' (Uploaded)', isApproximate: false };
    return { iso: null, label: '', isApproximate: false };
  }

  if (takenAt) return { iso: takenAt, label: '', isApproximate: false };
  return { iso: createdAt, label: '', isApproximate: false };
};

function galleryViewToViewMode(galleryView: GalleryViewMode): 'zones' | 'grid' | 'masonry' | 'list' | 'bundles' {
  switch (galleryView) {
    case 'ZONES':
      return 'zones';
    case 'GRID':
    case 'CATEGORY':
    case 'CHRONO':
    case 'SOURCE':
      return 'grid';
    case 'FULL':
      return 'masonry';
    case 'INFO':
      return 'list';
    case 'SESSIONS':
      return 'bundles';
    default:
      return 'zones';
  }
}

const ImageGallery = ({
  vehicleId,
  onImagesUpdated,
  showUpload = true,
  fallbackImageUrls = [],
  fallbackLabel = 'Listing images',
  fallbackSourceUrl,
  galleryView,
  galleryFilter,
  onReadCount,
  onAnalysisRead,
  viewerKey = 'anonymous',
  // NEW: Optional image set props
  selectMode = false,
  selectedImages,
  onSelectionChange,
  showPriority = false,
  showSetCount = false,
  filteredSetId = null,
  onAddToSetRequested
}: ImageGalleryProps) => {
  const fieldEvidence = useVehicleImageEvidence(galleryFilter?.field ? vehicleId : undefined, galleryFilter?.field);
  const citedImageKey = (fieldEvidence.data?.citedImages || []).map(item => item.image.id).join('|');
  const citedImageIds = useMemo(() => new Set(citedImageKey ? citedImageKey.split('|') : []), [citedImageKey]);
  const [imageRows, setAllImages] = useState<any[]>([]);
  const gallery = useMemo(() => carsBidsGallery(imageRows), [imageRows]);
  const carsBidsMedia = !!(onReadCount && galleryView && !galleryFilter && gallery.media);
  // How much of what the database admits actually loaded (fetchVehicleImages reports it). The count
  // label says "n of N" only when a cap or the deadline left rows behind; what loaded is never the whole.
  const [loadCoverage, setLoadCoverage] = useState<LoadCoverage | null>(null);
  const [preview, setPreview] = useState(false);
  const partialLoad = !!loadCoverage && loadCoverage.total > loadCoverage.loaded;
  const countLabel = (shown: number, noun: string) =>
    partialLoad ? `${shown} of ${loadCoverage!.total.toLocaleString('en-US')} ${noun}` : `${shown} ${noun}`;
  const countTitle = partialLoad ? `${loadCoverage!.loaded.toLocaleString('en-US')} of ${loadCoverage!.total.toLocaleString('en-US')} admitted images loaded before the time budget` : undefined;
  const [displayedImages, setDisplayedImages] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  // Dedup user_tools loads across auth-state churn (Supabase fires INITIAL_SESSION on subscribe).
  const loadedToolsForUserRef = useRef<string | null>(null);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [lightboxOpen, setLightboxOpen] = useState(false);
  const [currentImageId, setCurrentImageId] = useState<string | null>(null);
  const [viewModeInternal, setViewModeInternal] = useState<'zones' | 'grid' | 'masonry' | 'list' | 'bundles'>('zones');
  // When parent passes galleryView, derive viewMode; otherwise use internal state
  const viewMode = galleryView != null ? galleryViewToViewMode(galleryView) : viewModeInternal;
  // Sessions name exact IDs. A date, zone, or field can also belong to a
  // particular render. Only group sizes while browsing the unfiltered photos.
  const allImages = galleryFilter || viewMode === 'bundles' ? imageRows : gallery.photos;
  const setViewMode = useCallback((mode: 'zones' | 'grid' | 'masonry' | 'list' | 'bundles') => {
    setViewModeInternal(mode);
  }, []);
  // Default to newest-first to keep ordering stable across vehicles while AI sorting ramps up.
  const [sortBy, setSortBy] = useState<'quality' | 'date_desc' | 'date_asc'>('date_desc');
  // Sessions view state (auto-detected sessions via get_vehicle_sessions RPC)
  const [sessions, setSessions] = useState<any[]>([]);
  const [sessionsLoading, setSessionsLoading] = useState(false);
  const [sessionCollapsed, setSessionCollapsed] = useState<Record<string, boolean>>({});
  // Legacy bundle state (kept for backward compat with get_image_bundles_for_vehicle)
  const [bundles, setBundles] = useState<any[]>([]);
  const [bundlesLoading, setBundlesLoading] = useState(false);
  const [bundleCollapsed, setBundleCollapsed] = useState<Record<string, boolean>>({});
  const [receiptCountsByDate, setReceiptCountsByDate] = useState<Record<string, number>>({});
  const [showFilters, setShowFilters] = useState(false);
  const [showImages, setShowImages] = useState(false);
  const [imagesPerPage] = useState(25);
  // New sorting/grouping states — when galleryView is SOURCE/CHRONO, override from parent
  const [groupByCategoryInternal, setGroupByCategory] = useState(false);
  const [groupBySourceInternal, setGroupBySourceInternal] = useState(false);
  const groupByCategory = galleryView === 'CATEGORY' ? true : groupByCategoryInternal;
  const groupBySource = galleryView === 'SOURCE' ? true : groupBySourceInternal;
  const setGroupBySource = useCallback((v: boolean) => setGroupBySourceInternal(v), []);
  const [chronologicalModeInternal, setChronologicalModeInternal] = useState<'off' | 'asc' | 'desc'>('off');
  const chronologicalMode = galleryView === 'CHRONO' ? 'desc' : chronologicalModeInternal;
  const setChronologicalMode = useCallback((v: 'off' | 'asc' | 'desc') => setChronologicalModeInternal(v), []);
  const [imagesPerRow, setImagesPerRow] = useState(3); // 1-16
  const [preserveAspectRatio, setPreserveAspectRatio] = useState(true); // Default: show full image, don't crop
  const [auctionStartDate, setAuctionStartDate] = useState<string | null>(null); // For date calculations
  const [batListingMetaByUrl, setBatListingMetaByUrl] = useState<Record<string, { end_date: string | null; sold_at: string | null; lot_number: string | null }>>({});
  const [autoLoad, setAutoLoad] = useState(false);
  const [infiniteScrollEnabled, setInfiniteScrollEnabled] = useState(true);
  const [uploadProgress, setUploadProgress] = useState<{total: number, completed: number, uploading: boolean}>({total: 0, completed: 0, uploading: false});
  const [galleryQueue, setGalleryQueue] = useState<GalleryUploadQueue | null>(null);
  const [pendingCount, setPendingCount] = useState<number | null>(0);
  const uploading = useRef<GalleryUploadQueue | null>(null);
  const [notice, setUploadNotice] = useState<{
    queue: GalleryUploadQueue | null; kind: 'success' | 'error'; message: string; details?: string[];
  } | null>(null);
  const [showUploadNoticeDetails, setShowUploadNoticeDetails] = useState(false);
  const [recentUploadIds, setRecentUploadIds] = useState<string[]>([]);
  const [imageCommentCounts, setImageCommentCounts] = useState<Record<string, number>>({});
  const [imageUploaderNames, setImageUploaderNames] = useState<Record<string, string>>({});
  const [imageTagTextsById, setImageTagTextsById] = useState<Record<string, string[]>>({});
  const [imageViewCounts, setImageViewCounts] = useState<Record<string, number>>({});
  const [uploaderOrgNames, setUploaderOrgNames] = useState<Record<string, string>>({});
  const [imageAttributions, setImageAttributions] = useState<Record<string, any>>({});
  const [duplicateCount, setDuplicateCount] = useState<number>(0);
  const [showDropZone, setShowDropZone] = useState(false);
  const sentinelRef = React.useRef<HTMLDivElement>(null);
  const [usingFallback, setUsingFallback] = useState(false);
  const [importingFallback, setImportingFallback] = useState(false);
  // NOTE: Must be declared before any hooks/callbacks reference it (avoids TDZ crashes in production builds).
  const [session, setSession] = useState<Session | null>(null);
  const queue = galleryQueue?.ownerId === viewerKey && galleryQueue.vehicleId === vehicleId &&
    !galleryQueue.signal.aborted ? galleryQueue : null;
  const uploadNotice = notice?.queue === queue ? notice : null;
  const recentUploadSet = useMemo(() => new Set(queue ? recentUploadIds : []), [queue, recentUploadIds]);
  const allImagesById = useMemo(() => {
    const next = new Map<string, any>();
    for (const image of imageRows) {
      const id = String(image?.id || '').trim();
      if (id) next.set(id, image);
    }
    return next;
  }, [imageRows]);
  const sortedLegacyBundles = useMemo(() => {
    return [...bundles].sort((a, b) => {
      const startA = a?.session_start ? new Date(a.session_start).getTime() : 0;
      const startB = b?.session_start ? new Date(b.session_start).getTime() : 0;
      if (startA !== startB) return startB - startA;
      const dayA = a?.bundle_date ? new Date(`${a.bundle_date}T12:00:00Z`).getTime() : 0;
      const dayB = b?.bundle_date ? new Date(`${b.bundle_date}T12:00:00Z`).getTime() : 0;
      if (dayA !== dayB) return dayB - dayA;
      return Number(b?.image_count || 0) - Number(a?.image_count || 0);
    });
  }, [bundles]);

  // Prevent "polluted" galleries when navigating between vehicles: clear stale images immediately,
  // then the fetch effect for the new `vehicleId` will repopulate.
  useEffect(() => {
    setAllImages([]);
    setDisplayedImages([]);
    setShowImages(false);
    setLightboxOpen(false);
    setCurrentImageId(null);
    setUsingFallback(false);
    setError(null);
    setPreview(false);
    setLoadCoverage(null);
    setLoading(true);
    setRecentUploadIds([]);
    setUploadNotice(null);
    setShowUploadNoticeDetails(false);
  }, [vehicleId]);

  // Auto-clear "recent upload" highlighting after a short window.
  useEffect(() => {
    if (recentUploadIds.length === 0) return;
    const t = window.setTimeout(() => setRecentUploadIds([]), 15_000);
    return () => window.clearTimeout(t);
  }, [recentUploadIds]);

  // When galleryFilter changes, re-page displayedImages from the filtered set
  useEffect(() => {
    if (allImages.length === 0) return;
    const filtered = galleryFilter
      ? allImages.filter((img: any) => {
          if (galleryFilter.imageIds) return galleryFilter.imageIds.includes(img.id);
          if (galleryFilter.field && !citedImageIds.has(img.id) && !isRelatedFieldImage(img, galleryFilter.field)) return false;
          if (galleryFilter.zone) {
            const zone = String(img.vehicle_zone || '').toLowerCase().trim();
            if (zone !== galleryFilter.zone.toLowerCase().trim()) return false;
          }
          if (galleryFilter.category) {
            const cat = String(img.category || '').toLowerCase().trim();
            const analysisCat = String(img.analysis_category || '').toLowerCase().trim();
            const target = galleryFilter.category.toLowerCase().trim();
            if (cat !== target && analysisCat !== target) return false;
          }
          if (galleryFilter.tag) {
            const tags: string[] = Array.isArray(img.tags) ? img.tags : [];
            const target = galleryFilter.tag.toLowerCase().trim();
            const match = tags.some((t: string) => String(t).toLowerCase().trim() === target);
            if (!match) {
              const caption = String(img.caption || '').toLowerCase();
              const aiMeta = JSON.stringify(img.ai_scan_metadata || {}).toLowerCase();
              if (!caption.includes(target) && !aiMeta.includes(target)) return false;
            }
          }
          if (galleryFilter.dateRange) {
            const [start, end] = galleryFilter.dateRange;
            const imgDate = String(img.taken_at || img.created_at || '').slice(0, 10);
            if (!imgDate || imgDate < start || imgDate > end) return false;
          }
          return true;
        })
      : allImages;
    const sorted = sortRows(filtered, sortBy);
    setDisplayedImages(sorted.slice(0, Math.max(imagesPerPage, 50)));
    if (sorted.length > 0) setShowImages(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [galleryFilter, allImages, citedImageIds]);

  useEffect(() => {
    let cancelled = false;

    (async () => {
      if (!vehicleId) {
        setReceiptCountsByDate({});
        return;
      }

      try {
        const { data, error } = await supabase
          .from('vehicle_documents')
          .select('document_type, created_at')
          .eq('vehicle_id', vehicleId)
          .in('document_type', ['receipt', 'invoice']);

        if (error) throw error;
        if (cancelled) return;

        const counts: Record<string, number> = {};
        for (const row of data || []) {
          const dayKey = String((row as any)?.created_at || '').slice(0, 10);
          if (!dayKey) continue;
          counts[dayKey] = (counts[dayKey] || 0) + 1;
        }
        setReceiptCountsByDate(counts);
      } catch {
        if (!cancelled) setReceiptCountsByDate({});
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [vehicleId]);

  // Vehicle meta (used to suppress "BaT homepage noise" images that were mistakenly attached to some vehicles)
  // Loaded by the main fetchImages effect below. A legacy effect here used to fire
  // an unpaginated select('*') of the entire vehicle_images set (7.4MB on a 3.6k-image
  // vehicle) and race setAllImages against the real loader — it never actually loaded
  // vehicle meta (its setVehicleMeta was a self-assignment) and was removed.
  const [vehicleMeta, setVehicleMeta] = useState<any | null>(null);
  // NOTE: a second, redundant `vehicle_images` SELECT * loader used to live here. It
  // double-loaded the gallery on every profile open (unprojected SELECT *, no row cap)
  // and never resolved `loading`, contributing to the connection-pool storm that hung
  // the gallery for 30s+. The canonical `fetchImages` effect below is the single loader
  // (projected columns via fetchVehicleImages + dedup + BaT overlay + finally→setLoading(false)).

  // Default BaT-only view for BaT-origin vehicles, with a user-toggle to show all sources
  const isBatVehicle = useMemo(() => {
    const origin = String(vehicleMeta?.profile_origin || '').toLowerCase();
    const discovery = String(vehicleMeta?.discovery_url || '').toLowerCase();
    return origin === 'bat_import' || discovery.includes('bringatrailer.com/listing/');
  }, [vehicleMeta]);
  const [sourceFilter, setSourceFilter] = useState<'all' | 'bat' | 'user' | 'org' | 'external' | 'queue'>('all');
  useEffect(() => {
    // When we navigate to a BaT vehicle, default to BaT images only to avoid UI pollution.
    setSourceFilter(isBatVehicle ? 'bat' : 'all');
  }, [isBatVehicle]);
  const applySourceFilter = useCallback((rows: any[]) => {
    if (!Array.isArray(rows) || rows.length === 0) return rows;
    if (sourceFilter === 'all') return rows;
    return rows.filter((img: any) => getImageSource(img).type === sourceFilter);
  }, [sourceFilter]);

  // Load auction start date for BaT vehicles (for date calculations)
  useEffect(() => {
    (async () => {
      try {
        if (!vehicleId) { setAuctionStartDate(null); return; }
        // Check vehicle_events for auction start date
        const { data: listing } = await supabase
          .from('vehicle_events')
          .select('started_at, ended_at')
          .eq('vehicle_id', vehicleId)
          .eq('source_platform', 'bat')
          .order('ended_at', { ascending: false, nullsFirst: false })
          .maybeSingle();
        
        if (listing?.started_at) {
          setAuctionStartDate(listing.started_at);
        } else if (listing?.ended_at) {
          // Calculate start date as ended_at - 7 days (typical BaT auction duration)
          const endDate = new Date(listing.ended_at);
          const startDate = new Date(endDate);
          startDate.setDate(startDate.getDate() - 7);
          setAuctionStartDate(startDate.toISOString().split('T')[0]);
        } else {
          setAuctionStartDate(null);
        }
      } catch {
        setAuctionStartDate(null);
      }
    })();
  }, [vehicleId]);

  const normalizeListingUrlForKey = (u: string | null | undefined): string => {
    const s = String(u || '').trim();
    if (!s) return '';
    try {
      const url = new URL(s);
      url.hash = '';
      url.search = '';
      const out = url.toString();
      return out.endsWith('/') ? out.slice(0, -1) : out;
    } catch {
      return s.split('#')[0].split('?')[0].replace(/\/+$/, '').trim();
    }
  };

  const getBatListingUrlsForImage = (img: any): string[] => {
    try {
      const out: string[] = [];
      const seen = new Set<string>();

      const push = (raw: any) => {
        const s = typeof raw === 'string' ? raw.trim() : '';
        if (!s) return;
        if (!s.includes('bringatrailer.com/listing/')) return;
        const key = normalizeListingUrlForKey(s);
        if (!key) return;
        if (seen.has(key)) return;
        seen.add(key);
        out.push(key);
      };

      const exif = (img?.exif_data && typeof img.exif_data === 'object') ? img.exif_data : {};
      const listingUrls = (exif as any)?.listing_urls;
      if (Array.isArray(listingUrls)) {
        for (const u of listingUrls) push(String(u || ''));
      }

      // Back-compat: older imports store the listing URL here.
      push((exif as any)?.source_url);
      push((exif as any)?.discovery_url);
      // Rare: some imports may have written listing URL to `source_url` directly.
      push((img as any)?.source_url);

      return out;
    } catch {
      return [];
    }
  };

  const getBatListingPosition = (img: any, listingUrlKey: string): number | null => {
    try {
      const exif = (img?.exif_data && typeof img.exif_data === 'object') ? img.exif_data : {};
      const positions = (exif as any)?.listing_positions;
      if (positions && typeof positions === 'object') {
        const raw = (positions as any)[listingUrlKey];
        const n = typeof raw === 'number' ? raw : Number(raw);
        if (Number.isFinite(n)) return n;
      }
      return null;
    } catch {
      return null;
    }
  };

  // For multi-auction BaT vehicles: keep a small lookup of listing_url -> {lot/date}
  useEffect(() => {
    (async () => {
      try {
        if (!vehicleId) { setBatListingMetaByUrl({}); return; }
        const { data: rows } = await supabase
          .from('vehicle_events')
          .select('source_url, ended_at, sold_at, metadata')
          .eq('vehicle_id', vehicleId)
          .eq('source_platform', 'bat')
          .order('ended_at', { ascending: false, nullsFirst: false })
          .limit(20);

        const next: Record<string, { end_date: string | null; sold_at: string | null; lot_number: string | null }> = {};
        for (const r of (rows || [])) {
          const k = normalizeListingUrlForKey((r as any)?.source_url);
          if (!k) continue;
          const lot = (r as any)?.metadata?.lot_number ? String((r as any).metadata.lot_number) : null;
          next[k] = {
            end_date: (r as any)?.ended_at ? String((r as any).ended_at) : null,
            sold_at: (r as any)?.sold_at ? String((r as any).sold_at) : null,
            lot_number: lot,
          };
        }
        setBatListingMetaByUrl(next);
      } catch {
        setBatListingMetaByUrl({});
      }
    })();
  }, [vehicleId]);

  // Load auto-detected sessions when sessions view is activated
  useEffect(() => {
    if (viewMode !== 'bundles' || !vehicleId) return;
    if (sessions.length > 0) return; // already loaded
    setSessionsLoading(true);
    supabase
      .rpc('get_vehicle_sessions', { p_vehicle_id: vehicleId, p_include_manual: false })
      .then(({ data, error }) => {
        if (error) {
          console.error('[ImageGallery sessions]', error);
          // Fallback to legacy bundles
          supabase
            .rpc('get_image_bundles_for_vehicle', { p_vehicle_id: vehicleId, p_min_images: 1 })
            .then(({ data: legacyData }) => {
              setBundles(legacyData || []);
              setSessionsLoading(false);
            });
          return;
        }
        setSessions((data || []) as any[]);
        setSessionsLoading(false);
      });
  }, [viewMode, vehicleId, sessions.length]);

  // Legacy: load bundles as fallback when no auto-sessions exist
  useEffect(() => {
    if (viewMode !== 'bundles' || !vehicleId) return;
    if (sessions.length > 0 || sessionsLoading) return; // prefer auto-sessions
    if (bundles.length > 0) return; // already loaded
    setBundlesLoading(true);
    supabase
      .rpc('get_image_bundles_for_vehicle', { p_vehicle_id: vehicleId, p_min_images: 1 })
      .then(async ({ data, error }) => {
        if (error) { console.error('[ImageGallery bundles]', error); setBundlesLoading(false); return; }
        const rows = (data || []) as any[];
        setBundles(rows);
        setBundlesLoading(false);
      });
  }, [viewMode, vehicleId]);

  const buildBatImageNeedle = (v: any): string | null => {
    try {
      const discoveryUrl = String(v?.discovery_url || '');
      const origin = String(v?.profile_origin || '');
      const isBat = origin === 'bat_import' || discoveryUrl.includes('bringatrailer.com/listing/');
      if (!isBat) return null;
      const year = v?.year ? String(v.year) : '';
      const makeRaw = String(v?.make || '').trim().toLowerCase();
      const modelRaw = String(v?.model || '').trim().toLowerCase();
      if (!year || !makeRaw || !modelRaw) return null;
      const makeSlug = makeRaw.replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
      const modelSlug = modelRaw.replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
      if (!makeSlug || !modelSlug) return null;
      return `${year}_${makeSlug}_${modelSlug}`;
    } catch {
      return null;
    }
  };

  // Helper to detect icon/logo images
  const isIconOrLogo = (url: string): boolean => {
    const s = url.toLowerCase();
    // Filter SVGs that are UI elements, but preserve business/auction logos
    if (s.includes('.svg')) {
      // Allow business/auction/dealer logos
      if (s.includes('/businesses/') || s.includes('/organizations/') || 
          s.includes('/dealers/') || s.includes('/auctions/') ||
          s.includes('logo_url') || s.includes('business_logo')) {
        return false; // Keep these
      }
      // Filter UI chrome SVGs
      if (s.includes('social-') || s.includes('nav-') || s.includes('icon-') ||
          s.includes('/assets/') || s.includes('/icons/') || s.includes('/themes/')) {
        return true; // Filter these
      }
      return true; // Default: filter other SVGs
    }
    // Filter generic logo/icon paths that are site chrome, but preserve business logos
    if (s.includes('logo') || s.includes('icon')) {
      // Allow business/auction/dealer logos
      if (s.includes('/businesses/') || s.includes('/organizations/') || 
          s.includes('/dealers/') || s.includes('/auctions/') ||
          s.includes('logo_url') || s.includes('business_logo')) {
        return false; // Keep these
      }
      // Filter site chrome (navigation, header, footer, social icons)
      if (s.includes('/assets/') || s.includes('/themes/') || 
          s.includes('/header') || s.includes('/footer') || s.includes('/nav') ||
          s.includes('social-') || s.includes('nav-')) {
        return true; // Filter these
      }
      return true; // Default: filter other logo/icon paths
    }
    if (s.includes('badge') || s.includes('avatar')) return true;
    // Aggressively filter out ALL flag images (American flag, banners, etc.)
    if (/(?:^|\/|\-|_)(flag|flags|banner)(?:$|\/|\-|_|\.)/i.test(s) ||
        s.includes('stars-and-stripes') ||
        s.includes('stars_and_stripes') ||
        s.includes('american-flag') ||
        s.includes('american_flag') ||
        s.includes('us-flag') ||
        s.includes('us_flag') ||
        s.includes('usa-flag') ||
        s.includes('usa_flag') ||
        s.includes('flag-usa') ||
        s.includes('flag_usa') ||
        s.includes('united-states-flag') ||
        s.includes('united_states_flag') ||
        s.includes('old-glory') ||
        s.includes('old_glory') ||
        /(?:^|\/|\-|_)(flag|flags)(?:.*usa|.*us|.*american)/i.test(s) ||
        /(?:usa|us|american).*(?:flag|flags)/i.test(s)) {
      return true;
    }
    if (s.includes('framerusercontent.com')) {
      // Check for small square images or images with width/height params indicating UI elements
      if (/width=\d+.*height=\d+/.test(s)) {
        const wMatch = s.match(/width=(\d+)/i);
        const hMatch = s.match(/height=(\d+)/i);
        if (wMatch && hMatch) {
          const w = parseInt(wMatch[1], 10);
          const h = parseInt(hMatch[1], 10);
          // Filter small images or very wide banners (likely headers/logos)
          if (w <= 600 || h <= 200 || (w > h * 3)) return true;
        }
      }
    }
    return false;
  };

  const VEHICLE_ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

  const extractVehicleIdFromPath = (value?: string | null): string | null => {
    const raw = String(value || '').trim();
    if (!raw) return null;
    const path = raw.includes('/vehicle-images/') ? raw.split('/vehicle-images/')[1] : raw;
    const clean = path.split('?')[0].replace(/^\/+/, '');
    const parts = clean.split('/').filter(Boolean);
    if (parts.length === 0) return null;
    if (parts[0] === 'vehicles' && parts[1] && VEHICLE_ID_RE.test(parts[1])) return parts[1];
    if (VEHICLE_ID_RE.test(parts[0])) return parts[0];
    return null;
  };

  const isMismatchedVehicleAsset = (img: any): boolean => {
    const currentId = String(vehicleId || '').toLowerCase();
    if (!currentId) return false;
    const candidate = extractVehicleIdFromPath(img?.storage_path || img?.image_url);
    return Boolean(candidate && candidate.toLowerCase() !== currentId);
  };

  // Quarantine policy:
  // - Always hide organization logo assets (not vehicle photos)
  // - Treat import_queue + organization_import as "soft quarantined":
  //   hide them when we have better images, but show them if they are all we have.
  const applyQuarantinePolicy = (rows: any[]): any[] => {
    if (!Array.isArray(rows) || rows.length === 0) return rows;

    // file:// URLs are local paths and never load on the web — exclude everywhere
    const noFileUrls = rows.filter((img: any) => {
      const u = String(img?.image_url || '').trim().toLowerCase();
      return !u.startsWith('file://');
    });
    if (noFileUrls.length === 0) return [];

    const isOrgLogoPath = (img: any) => {
      const u = String(img?.image_url || '').toLowerCase();
      const p = String(img?.storage_path || '').toLowerCase();
      return (
        u.includes('organization-logos/') ||
        p.includes('organization-logos/') ||
        u.includes('organization_logos/') ||
        p.includes('organization_logos/')
      );
    };

    // Junk image detection: venue maps, location photos, non-vehicle assets
    const JUNK_URL_PATTERNS = [
      /\/auctionsites?\//i,
      /location_map/i,
      /venue/i,
      /directions/i,
      /maps\.googleapis\.com\/maps\/api\/staticmap/i,
      /maps\.google\.com/i,
      /\/floor[_-]?plan/i,
      /\/seating[_-]?chart/i,
      /\/parking[_-]?map/i,
    ];
    const isJunkImage = (img: any) => {
      const u = String(img?.image_url || '');
      const p = String(img?.storage_path || '');
      if (img?.image_vehicle_match_status === 'unrelated') return true;
      return JUNK_URL_PATTERNS.some(re => re.test(u) || re.test(p));
    };

    const isSoftQuarantined = (img: any) => {
      const u = String(img?.image_url || '').toLowerCase();
      const p = String(img?.storage_path || '').toLowerCase();
      const src = String((img as any)?.source || '').toLowerCase();
      const isExternalFlag = (img as any)?.is_external === true;
      return (
        u.includes('import_queue') ||
        p.includes('import_queue') ||
        u.includes('organization_import') ||
        p.includes('organization_import') ||
        u.includes('external_import') ||
        p.includes('external_import') ||
        src === 'external_import' ||
        isExternalFlag
      );
    };

    // NOTE: isMismatchedVehicleAsset check REMOVED. Images are already queried by vehicle_id FK
    // which is the source of truth. Storage paths may contain a different vehicle's UUID after
    // reassignment/merge, and the old check was incorrectly hiding ALL images for those vehicles.
    const noMismatched = noFileUrls;

    const noJunk = noMismatched.filter((img: any) => !isJunkImage(img));
    const noLogos = noJunk.filter((img: any) => !isOrgLogoPath(img));
    if (noLogos.length === 0) return [];

    const hasBetter = noLogos.some((img: any) => !isSoftQuarantined(img));
    if (!hasBetter) return noLogos;

    return noLogos.filter((img: any) => !isSoftQuarantined(img));
  };

  const normalizeUrlForMatch = (u: string): string => {
    const s = String(u || '').trim();
    if (!s) return '';
    return s
      .replace(/&#038;/g, '&')
      .replace(/&amp;/g, '&')
      .split('#')[0]
      .split('?')[0]
      // BaT / WP variants
      .replace(/-scaled\.(jpg|jpeg|png|webp)$/i, '.$1')
      .replace(/-\d+x\d+\.(jpg|jpeg|png|webp)$/i, '.$1')
      .replace(/-scaled\./g, '.')
      .trim();
  };

  const applyBatCanonicalOverlay = (rows: any[], meta: any): any[] => {
    const m = meta || vehicleMeta;
    if (!m) return rows;

    // If this vehicle has multiple BaT listings, do not collapse the gallery to a single canonical list.
    // We want to preserve per-auction differences and rely on per-image listing provenance instead.
    const hasMultipleBatListings = Object.keys(batListingMetaByUrl || {}).length > 1;
    if (hasMultipleBatListings) return rows;

    const po = String(m?.profile_origin || '').toLowerCase();
    const du = String(m?.discovery_url || '').toLowerCase();
    const bu = String((m as any)?.bat_auction_url || '').toLowerCase();
    const isBat = po === 'bat_import' || du.includes('bringatrailer.com/listing/') || bu.includes('bringatrailer.com/listing/');
    if (!isBat) return rows;

    const om = (m?.origin_metadata && typeof m.origin_metadata === 'object') ? m.origin_metadata : null;
    const canonicalRaw = Array.isArray(om?.image_urls) ? (om!.image_urls as any[]) : [];
    const canonicalBatUrls = canonicalRaw
      .map((u: any) => normalizeUrlForMatch(String(u || '')))
      .filter((u: string) => !!u)
      .filter((u: string) => u.includes('bringatrailer.com/wp-content/uploads/'))
      .filter((u: string) => !isIconOrLogo(u));

    if (canonicalBatUrls.length === 0) return rows;

    const bestByCanonical = new Map<string, any>();
    const userUploads: any[] = [];

    for (const r of (rows || [])) {
      const srcType = getImageSource(r).type;
      if (srcType === 'user') {
        userUploads.push(r);
        continue;
      }

      const candidate = normalizeUrlForMatch(String((r as any)?.source_url || (r as any)?.exif_data?.original_url || ''));
      if (candidate && !bestByCanonical.has(candidate)) {
        bestByCanonical.set(candidate, r);
      }
    }

    const merged = canonicalBatUrls.map((url: string, idx: number) => {
      const existing = bestByCanonical.get(url);
      if (existing) return existing;
      return {
        id: `bat_url_${idx}`,
        image_url: url,
        source_url: url,
        source: 'bat_import',
        created_at: new Date().toISOString(),
        taken_at: null,
        is_primary: idx === 0,
        position: idx,
        caption: 'BaT',
        category: 'general',
        __external: true,
      };
    });

    return merged.concat(userUploads);
  };

  const filterBatNoiseRows = (rows: any[], meta: any = vehicleMeta): any[] => {
    if (!rows || rows.length === 0) return rows;
    
    // Multi-auction BaT vehicles legitimately have multiple date buckets and/or distinct galleries.
    // Do NOT collapse to a single dominant bucket in that case, or we erase the differences between relists.
    const hasMultipleBatListings = Object.keys(batListingMetaByUrl || {}).length > 1;

    // Filter out icon/logo images first
    const withoutIcons = (rows || []).filter((img: any) => {
      const url = String(img?.image_url || '');
      return url && !isIconOrLogo(url);
    });
    
    // Never filter out non-BaT URLs (user uploads, Supabase storage, etc.)
    const nonBat = withoutIcons.filter((img: any) => {
      const url = String(img?.image_url || '');
      return url && !url.includes('bringatrailer.com/wp-content/uploads/');
    });
    
    const batRows = withoutIcons.filter((img: any) => {
      const url = String(img?.image_url || '');
      return url && url.includes('bringatrailer.com/wp-content/uploads/');
    });
    
    if (batRows.length === 0) return withoutIcons.length > 0 ? withoutIcons : rows;
    
    // First: Filter known BaT page noise
    const isKnownNoise = (url: string) => {
      const f = url.toLowerCase();
      return (
        f.includes('qotw') || f.includes('winner-template') || f.includes('weekly-weird') ||
        f.includes('mile-marker') || f.includes('podcast') || f.includes('merch') ||
        f.includes('dec-merch') || f.includes('podcast-graphic') ||
        f.includes('site-post-') || f.includes('thumbnail-template') ||
        f.includes('screenshot-') || f.includes('countries/') ||
        f.includes('themes/') || f.includes('assets/img/') ||
        /\/web-\d{3,}-/i.test(f) ||
        // Aggressively filter out ALL flag images (American flag, banners, etc.)
        /(?:^|\/|\-|_)(flag|flags|banner)(?:$|\/|\-|_|\.)/i.test(f) ||
        f.includes('stars-and-stripes') ||
        f.includes('stars_and_stripes') ||
        f.includes('american-flag') ||
        f.includes('american_flag') ||
        f.includes('us-flag') ||
        f.includes('us_flag') ||
        f.includes('usa-flag') ||
        f.includes('usa_flag') ||
        f.includes('flag-usa') ||
        f.includes('flag_usa') ||
        f.includes('united-states-flag') ||
        f.includes('united_states_flag') ||
        f.includes('old-glory') ||
        f.includes('old_glory') ||
        /(?:^|\/|\-|_)(flag|flags)(?:.*usa|.*us|.*american)/i.test(f) ||
        /(?:usa|us|american).*(?:flag|flags)/i.test(f)
      );
    };
    
    let filtered = batRows.filter((img: any) => {
      const url = String(img?.image_url || '');
      const isNoise = isKnownNoise(url);
      return !isNoise;
    });
    
    // Second: Try pattern matching by vehicle (year_make_model)
    const needle = buildBatImageNeedle(meta);
    if (needle && filtered.length > 0) {
      const patternMatched = filtered.filter((img: any) => {
        const url = String(img?.image_url || '').toLowerCase();
        return url.includes(needle.toLowerCase());
      });
      // Only use pattern matching if we get at least 3 matches
      if (patternMatched.length >= 3) {
        filtered = patternMatched;
      }
    }
    
    // Third: Date bucket clustering
    // Only apply for single-listing BaT vehicles; multi-auction should keep multiple buckets intact.
    if (!hasMultipleBatListings && filtered.length > 0) {
      const bucketKey = (url: string) => {
        const m = url.match(/\/wp-content\/uploads\/(\d{4})\/(\d{2})\//);
        return m ? `${m[1]}/${m[2]}` : '';
      };
      const bucketCounts = new Map<string, number>();
      for (const img of filtered) {
        const url = String(img?.image_url || '');
        const k = bucketKey(url);
        if (k) bucketCounts.set(k, (bucketCounts.get(k) || 0) + 1);
      }
      let bestBucket = '';
      let bestCount = 0;
      for (const [k, c] of bucketCounts.entries()) {
        if (c > bestCount) {
          bestBucket = k;
          bestCount = c;
        }
      }
      // If we have a clear dominant bucket (>=8 images and >=50% of total), use it
      if (bestBucket && bestCount >= 8 && bestCount >= Math.floor(filtered.length * 0.5)) {
        filtered = filtered.filter((img: any) => {
          const url = String(img?.image_url || '');
          return bucketKey(url) === bestBucket;
        });
      }
    }
    
    // Combine filtered BaT rows with non-BaT rows
    const result = [...nonBat, ...filtered];
    
    // Safety: if we filtered everything out, keep at least the non-BaT rows
    return result.length > 0 ? result : (nonBat.length > 0 ? nonBat : rows);
  };

  // Cap how many images we render at once to avoid 1000+ broken/slow grids (infinite scroll loads more).
  const MAX_INITIAL_DISPLAY = 200;

  // Legacy URL fallbacks still need scrape-noise heuristics. Real image rows
  // already passed vehicle_image_gallery_eligible in fetchGalleryImages; a
  // filename or date bucket must not override that database admission.
  useEffect(() => {
    if (!usingFallback) return;
    if (!vehicleMeta) return;
    if (!allImages || allImages.length === 0) return;
    const nextAll = applyBatCanonicalOverlay(filterBatNoiseRows(allImages), vehicleMeta);
    if (nextAll.length === allImages.length) return;
    setAllImages(nextAll);
    const sorted = sortRows(applySourceFilter(nextAll), sortBy);
    setDisplayedImages(sorted.slice(0, MAX_INITIAL_DISPLAY));
    setAutoLoad(true);
    // Do not toggle usingFallback here; we only filter the current view.
  }, [vehicleMeta, applySourceFilter, usingFallback]); // intentionally not depending on allImages to avoid loops

  const isUuid = (v: string) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
  const normalizeFallbackUrls = (urls: string[]) => {
    const out: string[] = [];
    const seen = new Set<string>();
    for (const u of urls || []) {
      const s = typeof u === 'string' ? u.trim() : '';
      if (!s) continue;
      if (!s.startsWith('http')) continue;
      // drop common low-res thumbs
      if (s.includes('94x63') || s.includes('thumbnail')) continue;
      if (seen.has(s)) continue;
      seen.add(s);
      out.push(s);
    }
    return out; // NO LIMIT - show ALL images from source
  };

  const importFallbackImages = useCallback(async () => {
    if (!session?.user?.id) return;
    if (!vehicleId) return;
    if (importingFallback) return;

    const fallback = normalizeFallbackUrls(fallbackImageUrls);
    if (fallback.length === 0) return;

    setImportingFallback(true);
    try {
      // Avoid duplicates: fetch existing urls for this vehicle
      const { data: existingRows, error: existingErr } = await supabase
        .from('vehicle_images')
        .select('image_url')
        .eq('vehicle_id', vehicleId)
        .not('is_document', 'is', true)
        .limit(5000);
      if (existingErr) throw existingErr;

      const existing = new Set<string>((existingRows || []).map((r: any) => String(r?.image_url || '')).filter(Boolean));
      const toInsert = fallback.filter((u) => !existing.has(u));

      if (toInsert.length === 0) {
        // Nothing new to import; just refresh
      } else {
        const nowIso = new Date().toISOString();
        const rows = toInsert.map((url, idx) => ({
          vehicle_id: vehicleId,
          user_id: session.user.id,
          image_url: url,
          thumbnail_url: url,
          medium_url: url,
          large_url: url,
          variants: { full: url, large: url, medium: url, thumbnail: url },
          is_primary: idx === 0 && existing.size === 0,
          position: existing.size + idx,
          caption: fallbackLabel,
          category: 'general',
          is_document: false,
          is_duplicate: false,
          taken_at: null, // a listing photo's capture time is unknown; created_at holds the import time
          is_external: true,
          source: 'bat_import',
          source_url: typeof fallbackSourceUrl === 'string' && fallbackSourceUrl.startsWith('http') ? fallbackSourceUrl : null,
          created_at: nowIso,
          updated_at: nowIso
        }));

        const { error: insertErr } = await supabase
          .from('vehicle_images')
          .insert(rows);
        if (insertErr) throw insertErr;
      }

      // Refresh DB-backed gallery view immediately
      const refreshed = await fetchGalleryImages(vehicleId, setLoadCoverage);

      const images = dedupeFetchedImages(refreshed || []);
      setUsingFallback(false);
      setAllImages(images);
      const sorted = sortRows(applySourceFilter(images), sortBy);
      setDisplayedImages(sorted.slice(0, MAX_INITIAL_DISPLAY));
      setAutoLoad(true);
      setShowImages(true);
      onImagesUpdated?.();
    } catch (err) {
      console.error('Failed to import listing images:', err);
      alert('Failed to import listing images. Please try again.');
    } finally {
      setImportingFallback(false);
    }
  }, [fallbackImageUrls, fallbackLabel, fallbackSourceUrl, importingFallback, onImagesUpdated, session?.user?.id, vehicleId]);
  
  // NEW: Image set related state
  const [imageSetCounts, setImageSetCounts] = useState<Record<string, number>>({});
  
  // NEW: Onboarding modal state
  const [showOnboardingModal, setShowOnboardingModal] = useState(false);

  // Tagging state
  const [imageTags, setImageTags] = useState<ImageTag[]>([]);
  const [showTags, setShowTags] = useState(false);
  const [selectedTagType, setSelectedTagType] = useState('part');
  const [tagText, setTagText] = useState('');
  const [activeTagId, setActiveTagId] = useState<string | null>(null);
  const [canCreateTags, setCanCreateTags] = useState(false);
  const [imageTagCounts, setImageTagCounts] = useState<Record<string, number>>({});
  
  // Tool inventory state
  const [userTools, setUserTools] = useState<any[]>([]);
  const [filteredTools, setFilteredTools] = useState<any[]>([]);
  const [showToolSearch, setShowToolSearch] = useState(false);
  const [toolSearchTerm, setToolSearchTerm] = useState('');

  // Define getSortedImages BEFORE loadMoreImages (which depends on it)
  const sortRows = (rows: any[], mode: 'quality' | 'date_desc' | 'date_asc') => {
    // If the backend has provided explicit ordering (position), always respect it.
    // This prevents any client-side “quality” heuristics from shuffling galleries.
    const hasAnyPosition = (rows || []).some(
      (r: any) => typeof r?.position === 'number' && Number.isFinite(r.position)
    );
    if (hasAnyPosition) {
      return [...(rows || [])].sort((a, b) => {
        if (a?.is_primary && !b?.is_primary) return -1;
        if (!a?.is_primary && b?.is_primary) return 1;

        const posA = (typeof a?.position === 'number' && Number.isFinite(a.position)) ? a.position : Number.POSITIVE_INFINITY;
        const posB = (typeof b?.position === 'number' && Number.isFinite(b.position)) ? b.position : Number.POSITIVE_INFINITY;
        if (posA !== posB) return posA - posB;

        const ca = new Date(a?.taken_at || a?.created_at || 0).getTime();
        const cb = new Date(b?.taken_at || b?.created_at || 0).getTime();
        if (ca !== cb) return ca - cb;

        return String(a?.id || '').localeCompare(String(b?.id || ''));
      });
    }

    if (mode === 'quality') {
      // Presentation sorting - best images first
      // Try AI-based sorting first, fallback to heuristics if no angle data
      try {
        const sorted = sortImagesByPriority(rows || []);
        if (sorted.length > 0) return sorted;
      } catch (e) {
        console.log('AI sorting unavailable, using heuristics');
      }

      // Fallback: Smart heuristics when no AI angle data exists
      return [...(rows || [])].sort((a, b) => {
        // Primary images always first
        if (a.is_primary && !b.is_primary) return -1;
        if (!a.is_primary && b.is_primary) return 1;

        // If both rows have explicit positions, respect them to keep galleries stable.
        const posA = (typeof a.position === 'number' && Number.isFinite(a.position)) ? a.position : null;
        const posB = (typeof b.position === 'number' && Number.isFinite(b.position)) ? b.position : null;
        if (posA !== null && posB !== null && posA !== posB) return posA - posB;
        if (posA !== null && posB === null) return -1;
        if (posA === null && posB !== null) return 1;

        // Category-based priority (exterior > interior > engine > other)
        // DEPRECATED: These category strings are legacy. New images are grouped by
        // vehicle_zone (see ImageZoneSection.tsx and constants/vehicleZones.ts).
        // This fallback sort remains for images without vehicle_zone populated.
        const catPriority: Record<string, number> = {
          exterior: 100,
          hero: 95,
          interior: 80,
          engine: 70,
          engine_bay: 70, // DEPRECATED: migrate to vehicle_zone 'mech_engine_bay'
          undercarriage: 50,
          detail: 40,
          general: 30,
          work: 10,
          document: 5,
          receipt: -10
        };

        const catA = catPriority[String(a.category || 'general').toLowerCase()] || 20;
        const catB = catPriority[String(b.category || 'general').toLowerCase()] || 20;

        if (catA !== catB) return catB - catA;

        // Within same category, newer first
        const effA = getEffectiveImageDate(a, auctionStartDate);
        const effB = getEffectiveImageDate(b, auctionStartDate);
        const dateA = effA.iso ? new Date(effA.iso).getTime() : 0;
        const dateB = effB.iso ? new Date(effB.iso).getTime() : 0;

        if (dateA !== dateB) return dateB - dateA;

        // Stable fallback when dates are equal
        return (a.id || '').localeCompare(b.id || '');
      });
    }

    const dir = mode === 'date_desc' ? -1 : 1;
    return [...(rows || [])].sort((a, b) => {
      // Primary images always first regardless of date ordering (stable UX)
      if (a.is_primary && !b.is_primary) return -1;
      if (!a.is_primary && b.is_primary) return 1;

      // If both rows have explicit positions, respect them to keep galleries stable.
      const posA = (typeof a.position === 'number' && Number.isFinite(a.position)) ? a.position : null;
      const posB = (typeof b.position === 'number' && Number.isFinite(b.position)) ? b.position : null;
      if (posA !== null && posB !== null && posA !== posB) return posA - posB;
      if (posA !== null && posB === null) return -1;
      if (posA === null && posB !== null) return 1;

      const effA = getEffectiveImageDate(a, auctionStartDate);
      const effB = getEffectiveImageDate(b, auctionStartDate);
      const dateA = effA.iso ? new Date(effA.iso).getTime() : 0;
      const dateB = effB.iso ? new Date(effB.iso).getTime() : 0;

      if (dateA !== dateB) return (dateA - dateB) * dir;
      return (a.id || '').localeCompare(b.id || '');
    });
  };

  // Apply cross-column gallery filter BEFORE sorting/grouping
  const galleryFilteredImages = useMemo(() => {
    if (!galleryFilter) return allImages;
    return allImages.filter((img: any) => {
      if (galleryFilter.imageIds) return galleryFilter.imageIds.includes(img.id);
      if (galleryFilter.field && !citedImageIds.has(img.id) && !isRelatedFieldImage(img, galleryFilter.field)) return false;
      if (galleryFilter.zone) {
        const zone = String(img.vehicle_zone || '').toLowerCase().trim();
        if (zone !== galleryFilter.zone.toLowerCase().trim()) return false;
      }
      if (galleryFilter.category) {
        const cat = String(img.category || '').toLowerCase().trim();
        const analysisCat = String(img.analysis_category || '').toLowerCase().trim();
        const target = galleryFilter.category.toLowerCase().trim();
        if (cat !== target && analysisCat !== target) return false;
      }
      if (galleryFilter.tag) {
        const tags: string[] = Array.isArray(img.tags) ? img.tags : [];
        const target = galleryFilter.tag.toLowerCase().trim();
        const match = tags.some((t: string) => String(t).toLowerCase().trim() === target);
        if (!match) {
          // Also check caption and ai_scan_metadata for tag-like matches
          const caption = String(img.caption || '').toLowerCase();
          const aiMeta = JSON.stringify(img.ai_scan_metadata || {}).toLowerCase();
          if (!caption.includes(target) && !aiMeta.includes(target)) return false;
        }
      }
      if (galleryFilter.dateRange) {
        const [start, end] = galleryFilter.dateRange;
        const imgDate = String(img.taken_at || img.created_at || '').slice(0, 10);
        if (!imgDate || imgDate < start || imgDate > end) return false;
      }
      return true;
    });
  }, [allImages, galleryFilter, citedImageIds]);

  const filterKey = JSON.stringify(galleryFilter || null);
  useEffect(() => {
    const status = error ? 'error' : loading ? 'loading' : 'ready';
    onAnalysisRead?.({ vehicleId, viewerKey, status,
      // URL-only fallback tiles have no admitted image analysis or stable source ID.
      images: status === 'ready' && !usingFallback ? gallery.photos : [],
      partial: partialLoad || !loadCoverage,
      readAt: status === 'ready' ? new Date().toISOString() : null,
    });
  }, [onAnalysisRead, vehicleId, viewerKey, gallery.photos, usingFallback, loading, error, partialLoad, loadCoverage]);
  useEffect(() => {
    if (!loading || preview) onReadCount?.({ vehicleId, filterKey, shown: galleryFilteredImages.length, partial: partialLoad || preview,
      ...(error && !preview ? { failed: true } : carsBidsMedia ? { carsBidsMedia, carsBidsUrl: gallery.url } : {}) });
  }, [onReadCount, vehicleId, filterKey, galleryFilteredImages.length, loading, partialLoad, preview, error, carsBidsMedia, gallery.url]);
  const matchingImageIds = useMemo(() => new Set(galleryFilteredImages.map(image => image.id)), [galleryFilteredImages]);
  const scopedSessions = galleryFilter ? sessions.map(session => ({ ...session,
    image_ids: (session.image_ids || []).filter((id: string) => matchingImageIds.has(id)),
  })).filter(session => session.image_ids.length > 0) : sessions;
  const scopedBundles = galleryFilter ? sortedLegacyBundles.map(bundle => ({ ...bundle,
    image_ids: (bundle.image_ids || []).filter((id: string) => matchingImageIds.has(id)),
  })).filter(bundle => bundle.image_ids.length > 0) : sortedLegacyBundles;

  const getSortedImages = () => {
    let sorted = sortRows(galleryFilteredImages, sortBy);
    
    // Apply grouping by source if enabled
    if (groupBySource) {
      const grouped = new Map<string, { baseType: string; source: ReturnType<typeof getImageSource>; sourceUrl: string | null; images: any[] }>();
      for (const img of sorted) {
        const source = getImageSource(img);
        const batListingUrls = source.type === 'bat' ? getBatListingUrlsForImage(img) : [];
        const sourceUrl = (source.type === 'bat' && batListingUrls.length > 0) ? batListingUrls[0] : '';
        const key = (source.type === 'bat' && sourceUrl) ? `bat:${sourceUrl}` : source.type;
        if (!grouped.has(key)) grouped.set(key, { baseType: source.type, source, sourceUrl: sourceUrl || null, images: [] });
        grouped.get(key)!.images.push(img);
      }
      
      // Within each group, sort chronologically if enabled
      const dir = chronologicalMode === 'off' ? 0 : (chronologicalMode === 'asc' ? 1 : -1);
      if (dir !== 0) {
        for (const group of grouped.values()) {
          group.images.sort((a, b) => {
            const effA = getEffectiveImageDate(a, auctionStartDate);
            const effB = getEffectiveImageDate(b, auctionStartDate);
            const dateA = effA.iso ? new Date(effA.iso).getTime() : 0;
            const dateB = effB.iso ? new Date(effB.iso).getTime() : 0;
            if (dateA !== dateB) return (dateA - dateB) * dir;
            return (a.id || '').localeCompare(b.id || '');
          });
        }
      }
      
      // Sort groups by source priority, then flatten
      const sourcePriority: Record<string, number> = {
        user: 100,      // User uploads first
        queue: 80,      // Import queue
        org: 60,        // Organization imports
        bat: 40,        // BaT imports
        external: 20    // Other external
      };
      sorted = Array.from(grouped.entries())
        .sort((a, b) => {
          const priA = sourcePriority[a[1].baseType] || 10;
          const priB = sourcePriority[b[1].baseType] || 10;
          if (priA !== priB) return priB - priA;
          return a[0].localeCompare(b[0]); // stable within same baseType
        })
        .flatMap(([_, group]) => group.images);
    }
    // Apply grouping by category if enabled (and not grouping by source)
    else if (groupByCategory) {
      const grouped = new Map<string, any[]>();
      for (const img of sorted) {
        const category = img.category || 'general';
        if (!grouped.has(category)) grouped.set(category, []);
        grouped.get(category)!.push(img);
      }
      
      // Within each group, sort chronologically if enabled
      const dir = chronologicalMode === 'off' ? 0 : (chronologicalMode === 'asc' ? 1 : -1);
      if (dir !== 0) {
        for (const [category, images] of grouped.entries()) {
          images.sort((a, b) => {
            const effA = getEffectiveImageDate(a, auctionStartDate);
            const effB = getEffectiveImageDate(b, auctionStartDate);
            const dateA = effA.iso ? new Date(effA.iso).getTime() : 0;
            const dateB = effB.iso ? new Date(effB.iso).getTime() : 0;
            if (dateA !== dateB) return (dateA - dateB) * dir;
            return (a.id || '').localeCompare(b.id || '');
          });
        }
      }
      
      // Sort groups by category priority, then flatten
      // DEPRECATED: These category strings are legacy. See constants/vehicleZones.ts.
      const catPriority: Record<string, number> = {
        hero: 95,
        interior: 80,
        engine: 70,
        engine_bay: 70, // DEPRECATED: migrate to vehicle_zone 'mech_engine_bay'
        undercarriage: 50,
        detail: 40,
        general: 30,
        work: 10,
        document: 5,
        receipt: -10
      };
      sorted = Array.from(grouped.entries())
        .sort((a, b) => {
          const priA = catPriority[a[0].toLowerCase()] || 20;
          const priB = catPriority[b[0].toLowerCase()] || 20;
          return priB - priA;
        })
        .flatMap(([_, images]) => images);
    } else if (chronologicalMode !== 'off') {
      // If groups disabled but chronological enabled, sort all images chronologically
      const dir = chronologicalMode === 'asc' ? 1 : -1;
      sorted = [...sorted].sort((a, b) => {
        const effA = getEffectiveImageDate(a, auctionStartDate);
        const effB = getEffectiveImageDate(b, auctionStartDate);
        const dateA = effA.iso ? new Date(effA.iso).getTime() : 0;
        const dateB = effB.iso ? new Date(effB.iso).getTime() : 0;
        if (dateA !== dateB) return (dateA - dateB) * dir;
        return (a.id || '').localeCompare(b.id || '');
      });
    }
    
    return sorted;
  };

  const dedupeFetchedImages = (images: any[]): any[] => {
    // Defensive UI de-dupe: older rows may not have is_duplicate populated,
    // or multiple rows may point at the same underlying file/variant.
    
    // Extract hash from filename for better duplicate detection
    // e.g., external_import_60f9ebbff43d9892e42fd3c0e8d72eac3bc3900b.jpg -> 60f9ebbff43d9892e42fd3c0e8d72eac3bc3900b
    const extractHashFromUrl = (url: string | null | undefined): string | null => {
      if (!url) return null;
      try {
        const filename = url.split('/').pop() || '';
        // Match hash patterns in filenames: external_import_HASH, bat_import_HASH, etc.
        const hashMatch = filename.match(/(?:external_import_|bat_import_|organization_import_|import_queue_)([a-f0-9]{20,})/i);
        if (hashMatch && hashMatch[1]) {
          return hashMatch[1].toLowerCase();
        }
      } catch {
        // ignore
      }
      return null;
    };
    
    // Extract Mecum/Cloudinary image path for deduplication (strips transformations and versions)
    // e.g., images.mecum.com/image/upload/c_fill,f_auto,w_1920/v123456/auctions/FL26/1155407/123999.jpg
    //   -> auctions/FL26/1155407/123999.jpg
    const extractMecumPath = (url: string | null | undefined): string | null => {
      if (!url) return null;
      try {
        const lower = url.toLowerCase();
        if (!lower.includes('mecum.com') && !lower.includes('cloudinary')) return null;
        
        // Pattern: /image/upload/[transformations]/[version]/[path]
        // or: /image/upload/[version]/[path]
        const uploadMatch = url.match(/\/image\/upload\/(?:[^\/]+\/)*v+\d+\/(.+)/i);
        if (uploadMatch && uploadMatch[1]) {
          // Normalize: strip query params and return just the path
          return uploadMatch[1].split('?')[0].split('#')[0].toLowerCase();
        }
        
        // Fallback: extract path after /media/ or /auctions/
        const pathMatch = url.match(/\/(media|auctions)\/(.+)/i);
        if (pathMatch && pathMatch[2]) {
          return pathMatch[2].split('?')[0].split('#')[0].toLowerCase();
        }
      } catch {
        // ignore
      }
      return null;
    };
    
    // Check if URL is blank/placeholder
    const isBlankImage = (url: string | null | undefined): boolean => {
      if (!url) return true;
      const lower = url.toLowerCase();
      return lower.includes('placeholder') || 
             lower.includes('blank') || 
             lower.includes('no-image') ||
             lower.includes('default-') ||
             lower.length < 20;
    };

    // Normalize URL for dedupe keys:
    // - strip query/hash
    // - collapse WP variants (-scaled, -WxH)
    // - decode common HTML entities
    const normalizeUrlForKey = (u: string | null | undefined): string => {
      const s = String(u || '').trim();
      if (!s) return '';
      return s
        .replace(/&#038;/g, '&')
        .replace(/&amp;/g, '&')
        .split('#')[0]
        .split('?')[0]
        .replace(/-scaled\.(jpg|jpeg|png|webp)$/i, '.$1')
        .replace(/-\d+x\d+\.(jpg|jpeg|png|webp)$/i, '.$1')
        .replace(/-scaled\./g, '.')
        .toLowerCase()
        .trim();
    };
    
    const keyFor = (img: any): string => {
      // Preserve source IDs and path case here. Group CDN renders only after admission.
      if (img?.id && carsBidsRender(img)) return `cab-row:${img.id}`;
      // Priority 0: Mecum/Cloudinary path (strips transformations/resolutions)
      const mecumPath = extractMecumPath(img?.image_url);
      if (mecumPath) return `mecum:${mecumPath}`;
      
      // Priority 1: file_hash (most reliable)
      if (img?.file_hash) return `hash:${String(img.file_hash).toLowerCase()}`;
      
      // Priority 2: Extract hash from storage_path or image_url
      const hashFromPath = extractHashFromUrl(img?.storage_path);
      if (hashFromPath) return `path_hash:${hashFromPath}`;
      
      const hashFromUrl = extractHashFromUrl(img?.image_url);
      if (hashFromUrl) return `url_hash:${hashFromUrl}`;
      
      // Priority 3: storage_path (normalized)
      if (img?.storage_path) {
        const normalized = String(img.storage_path).toLowerCase().split('?')[0].split('#')[0];
        if (normalized) return `path:${normalized}`;
      }
      
      // Priority 4: variants
      if (img?.variants?.full) {
        const hash = extractHashFromUrl(img.variants.full);
        if (hash) return `variant_full_hash:${hash}`;
        const normalized = normalizeUrlForKey(img.variants.full);
        if (normalized) return `variant_full:${normalized}`;
      }
      if (img?.variants?.large) {
        const hash = extractHashFromUrl(img.variants.large);
        if (hash) return `variant_large_hash:${hash}`;
        const normalized = normalizeUrlForKey(img.variants.large);
        if (normalized) return `variant_large:${normalized}`;
      }
      
      // Priority 5: image URLs (normalized, extract hash if possible)
      const urls = [img?.image_url, img?.large_url, img?.medium_url, img?.thumbnail_url].filter(Boolean);
      for (const url of urls) {
        const hash = extractHashFromUrl(url);
        if (hash) return `url_hash:${hash}`;
        const normalized = normalizeUrlForKey(url);
        if (normalized && normalized.length > 20) return `url:${normalized}`;
      }
      
      // Fallback: use ID (but this won't catch duplicates with different IDs)
      return `id:${img?.id || ''}`;
    };

    const prioritized = [...(images || [])].sort((a: any, b: any) => {
      // Primary first, then newest
      if (a?.is_primary && !b?.is_primary) return -1;
      if (!a?.is_primary && b?.is_primary) return 1;
      const da = new Date(a?.taken_at || a?.created_at || 0).getTime();
      const db = new Date(b?.taken_at || b?.created_at || 0).getTime();
      if (da !== db) return db - da;
      return String(a?.id || '').localeCompare(String(b?.id || ''));
    });

    const seen = new Set<string>();
    const out: any[] = [];
    let skippedNoKey = 0;
    let skippedDuplicate = 0;
    let skippedBlank = 0;
    for (const img of prioritized) {
      // Skip blank/placeholder images
      if (isBlankImage(img?.image_url)) {
        skippedBlank++;
        continue;
      }
      const k = keyFor(img);
      if (!k) {
        skippedNoKey++;
        continue;
      }
      if (seen.has(k)) {
        skippedDuplicate++;
        continue;
      }
      seen.add(k);
      out.push(img);
    }
    return out;
  };

  const dedupeById = (images: any[]): any[] => {
    const seen = new Set<string>();
    const out: any[] = [];
    for (const img of images || []) {
      const id = String(img?.id || '');
      if (!id) continue;
      if (seen.has(id)) continue;
      seen.add(id);
      out.push(img);
    }
    return out;
  };

  // Define loadMoreImages BEFORE the useEffect that uses it
  const loadMoreImages = useCallback(() => {
    if (loadingMore || displayedImages.length >= galleryFilteredImages.length) return;
    
    if (!infiniteScrollEnabled) {
      // First click - enable infinite scroll
      setInfiniteScrollEnabled(true);
    }
    
    setLoadingMore(true);
    const sortedImages = getSortedImages();
    // Robust pagination: always append the next N images NOT already displayed.
    // This prevents duplicates when the sort order changes between calls.
    const alreadyShown = new Set(displayedImages.map((img: any) => String(img?.id || '')).filter(Boolean));
    const nextBatch: any[] = [];
    for (const img of sortedImages) {
      const id = String(img?.id || '');
      if (!id) continue;
      if (alreadyShown.has(id)) continue;
      nextBatch.push(img);
      if (nextBatch.length >= imagesPerPage) break;
    }

    setTimeout(() => {
      setDisplayedImages(prev => {
        const newImages = dedupeById([...prev, ...nextBatch]);
        // Load tag counts after state updates
        setTimeout(() => loadImageTagCounts(), 100);
        // Also load comment counts, uploader names, and tag texts for new batch
        setTimeout(() => {
          const ids = newImages.map(img => String(img.id || '')).filter((id) => isUuid(id));
          const uids = newImages.map(img => String(img.user_id || '')).filter((id) => isUuid(id));
          loadImageCommentCounts(ids);
          loadUploaderNames(uids);
          loadImageTagTexts(ids);
          loadImageViewCounts(ids);
          loadUploaderOrgNames(uids);
          loadImageAttributions(ids);
        }, 120);
        return newImages;
      });
      setLoadingMore(false);
    }, 300); // Small delay for smooth UX
  }, [loadingMore, displayedImages.length, galleryFilteredImages.length, infiniteScrollEnabled, sortBy, galleryFilteredImages, imagesPerPage]);

  // Infinite scroll observer
  useEffect(() => {
    if (loading || !infiniteScrollEnabled || !sentinelRef.current || !showImages) return;
    if (displayedImages.length >= galleryFilteredImages.length) return; // All images already loaded

    // Vehicle profiles scroll inside a column. Watching the window can leave
    // its sentinel clipped even when that column has reached its bottom.
    let scrollRoot: HTMLElement | null = sentinelRef.current.parentElement;
    while (scrollRoot && scrollRoot !== document.body && scrollRoot !== document.documentElement) {
      if (/(auto|scroll|overlay)/.test(window.getComputedStyle(scrollRoot).overflowY)) break;
      scrollRoot = scrollRoot.parentElement;
    }
    if (scrollRoot === document.body || scrollRoot === document.documentElement) scrollRoot = null;

    const observer = new IntersectionObserver(
      (entries) => {
        const first = entries[0];
        if (first.isIntersecting && !loadingMore && displayedImages.length < galleryFilteredImages.length) {
          loadMoreImages();
        }
      },
      { root: scrollRoot, threshold: 0.1, rootMargin: '100px' }
    );

    observer.observe(sentinelRef.current);
    return () => observer.disconnect();
  }, [loading, infiniteScrollEnabled, loadingMore, displayedImages.length, galleryFilteredImages.length, showImages, viewMode, loadMoreImages]);

  // Invalidate the old transfer synchronously with the auth event. A later
  // getSession response must not restore a signed-out viewer or their controls.
  useEffect(() => {
    let current = true;
    let receivedEvent = false;
    let active: GalleryUploadQueue | null = null;
    let token: string | undefined;
    const apply = (next: Session | null) => {
      if (!current) return;
      setSession(next);
      const id = next?.user?.id;
      setCanCreateTags(!!id);
      if (id && loadedToolsForUserRef.current !== id) {
        loadedToolsForUserRef.current = id;
        loadUserTools(id);
      }
      if (active && active.ownerId === id && token === next?.access_token) return;
      active?.close();
      token = next?.access_token;
      active = id && id === viewerKey && token && !next?.user.is_anonymous
        ? new GalleryUploadQueue(id, vehicleId, token) : null;
      setGalleryQueue(active);
      setPendingCount(0);
      setUploadProgress({ total: 0, completed: 0, uploading: false });
      setUploadNotice(null);
      setShowUploadNoticeDetails(false);
      setRecentUploadIds([]);
    };
    void supabase.auth.getSession().then(({ data, error }) => {
      if (!receivedEvent) apply(error ? null : data.session);
    }).catch(() => { if (!receivedEvent) apply(null); });
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, next) => {
      receivedEvent = true;
      apply(event === 'SIGNED_OUT' ? null : next);
    });
    return () => {
      current = false;
      active?.close();
      subscription.unsubscribe();
    };
  }, [vehicleId, viewerKey]);

  // A locked queue or offline identity check must not block reading the gallery.
  useEffect(() => {
    if (!queue || uploadProgress.uploading) return;
    let current = true;
    const refresh = async () => {
      const count = await queue.pendingCount().catch(() => null);
      if (current && !queue.signal.aborted) setPendingCount(count);
    };
    void refresh();
    window.addEventListener('online', refresh);
    return () => { current = false; window.removeEventListener('online', refresh); };
  }, [queue, uploadProgress.uploading]);

  // Load user's tool inventory
  const loadUserTools = async (userId: string) => {
    try {
      // Simpler query without joins since tool_catalog FK doesn't exist
      const { data, error } = await supabase
        .from('user_tools')
        .select('*')
        .eq('user_id', userId)
        .order('created_at', { ascending: false });
      
      if (error) {
        console.error('Error loading tools:', error);
        return;
      }
      
      console.log(`Loaded ${data?.length || 0} tools for user ${userId}`);
      setUserTools(data || []);
    } catch (err) {
      console.error('Failed to load tools:', err);
    }
  };
  
  // Filter tools based on search
  useEffect(() => {
    if (toolSearchTerm.trim() === '') {
      setFilteredTools(userTools.slice(0, 10)); // Show first 10 when no search
    } else {
      const searchLower = toolSearchTerm.toLowerCase();
      const filtered = userTools.filter(tool => {
        // Use direct fields from user_tools table
        const partNumber = tool.part_number?.toLowerCase() || '';
        const description = tool.description?.toLowerCase() || '';
        const brand = tool.brand?.toLowerCase() || '';
        const notes = tool.notes?.toLowerCase() || '';
        
        return partNumber.includes(searchLower) ||
               description.includes(searchLower) ||
               brand.includes(searchLower) ||
               notes.includes(searchLower);
      }).slice(0, 10); // Limit to 10 results
      
      setFilteredTools(filtered);
    }
  }, [toolSearchTerm, userTools]);
  
  // Show tool search when tag type is tool
  useEffect(() => {
    setShowToolSearch(selectedTagType === 'tool' && activeTagId !== null);
    if (selectedTagType === 'tool') {
      setToolSearchTerm(tagText);
    }
  }, [selectedTagType, activeTagId, tagText]);

  // This effect runs again when the fallback or the listing dates arrive while its first read is still out.
  // The rerun joins the reads already sent for the same car and viewer; once a run finishes, the next asks again.
  const openReads = useRef<{ key: string; meta?: Promise<any>; duplicates?: Promise<any> }>({ key: '' });
  useEffect(() => {
    let current = true;
    const readsKey = `${vehicleId}:${viewerKey}`;
    if (openReads.current.key !== readsKey) openReads.current = { key: readsKey };
    const reads = openReads.current;
    const fetchImages = async () => {
      try {
        setLoading(true);
        setError(null);
        setPreview(false);

        // Ensure we have vehicle meta before setting images so BaT imports don't briefly render wrong images.
        let meta = vehicleMeta;
        if (!meta) {
          reads.meta ??= Promise.resolve(supabase
            .from('vehicles')
            .select('id, year, make, model, profile_origin, discovery_url, bat_auction_url, origin_metadata')
            .eq('id', vehicleId)
            .maybeSingle());
          const { data: vm, error: vmErr } = await reads.meta;
          if (!current) return;
          if (!vmErr) {
            meta = vm || null;
            setVehicleMeta(meta);
          }
        }

        // Fetch images and duplicate count in parallel
        const [rawImages, dupCountResult] = await Promise.all([
          fetchGalleryImages(vehicleId, coverage => {
            if (current) setLoadCoverage(coverage);
          }, onAnalysisRead && viewerKey === 'anonymous' ? ({ rows, coverage }) => {
            // The public page passed the same admission checks as the final rows.
            // Keep analysis pending until the separate redacted readings arrive.
            if (!current) return;
            const photos = applyQuarantinePolicy(dedupeFetchedImages(rehydrateGalleryRows(rows)));
            if (!photos.length) return;
            setUsingFallback(false);
            setAllImages(photos);
            setLoadCoverage(coverage);
            setPreview(true);
          } : undefined),
          // Count duplicates filtered out (for "dupes removed" display)
          reads.duplicates ??= Promise.resolve(supabase
            .from('vehicle_images')
            .select('id', { count: 'exact', head: true })
            .eq('vehicle_id', vehicleId)
            .eq('is_duplicate', true)
            .not('is_document', 'is', true)),
        ]);

        if (!current) return;
        setPreview(false);
        setDuplicateCount(dupCountResult.count || 0);
        const deduped = dedupeFetchedImages(rawImages || []);
        const cleaned = applyQuarantinePolicy(deduped);
        const images = cleaned;

        // If DB is empty, show fallback URLs (scraped listing images) to avoid empty profiles.
        const fallback = normalizeFallbackUrls(fallbackImageUrls);
        if (images.length === 0 && fallback.length > 0) {
          const synthetic = fallback.map((url, idx) => ({
            id: `ext_${idx}`,
            image_url: url,
            created_at: new Date().toISOString(),
            taken_at: null,
            is_primary: idx === 0,
            caption: `${fallbackLabel}`,
            category: 'general',
            __external: true
          }));
          setUsingFallback(true);
          setAllImages(synthetic);
          setDisplayedImages(synthetic.slice(0, Math.min(50, synthetic.length)));
          setShowImages(true);
        } else {
          setUsingFallback(false);
          setAllImages(images);
          // Load an initial batch (50 or fewer) immediately using the SAME sort logic used for pagination.
          // This prevents "reordering" / "scrambled" galleries as you scroll.
          const sorted = sortRows(carsBidsGallery(images).photos, sortBy);
          setDisplayedImages(sorted.slice(0, Math.min(50, sorted.length)));
          setShowImages(true);
        }

        // If this vehicle is BaT-origin but we don't actually have any BaT-tagged images,
        // don't force the BaT-only filter (it yields an empty gallery).
        if (isBatVehicle && sourceFilter === 'bat') {
          const hasBat = Array.isArray(images) && images.some((img: any) => getImageSource(img).type === 'bat');
          if (!hasBat) setSourceFilter('all');
        }
      } catch (err) {
        if (!current) return;
        if (err instanceof ViewerReadInvalidatedError) {
          setPreview(false);
          setAllImages([]);
          setDisplayedImages([]);
        }
        console.error('Error fetching vehicle images:', err);
        setError('Failed to load vehicle images. Please try again.');
      } finally {
        if (current) {
          openReads.current = { key: '' };
          setLoading(false);
        }
      }
    };

    fetchImages();
    return () => { current = false; };
  }, [vehicleId, viewerKey, fallbackLabel, JSON.stringify((fallbackImageUrls || []).slice(0, 50)), Object.keys(batListingMetaByUrl || {}).length]);

  // Listen for image processing completion events to refresh gallery
  useEffect(() => {
    const handleImageProcessingComplete = async (event: CustomEvent) => {
      const { imageId, result, vehicleId: eventVehicleId } = event.detail;
      
      // Only refresh if this event is for our vehicle
      if (eventVehicleId && eventVehicleId !== vehicleId) return;
      
      console.log('Image processing complete, refreshing gallery:', imageId);
      
      // Wait a moment for database to update, then refresh
      // Try multiple times with increasing delays (analysis might take 5-10 seconds, SPID detection adds time)
      const refreshAttempts = [3000, 6000, 10000, 15000];
      
      refreshAttempts.forEach((delay, index) => {
        setTimeout(async () => {
          try {
            console.log(`Refresh attempt ${index + 1}/${refreshAttempts.length} after ${delay}ms...`);
            const refreshedImages = await fetchGalleryImages(vehicleId, setLoadCoverage);

            if (refreshedImages) {
              const refreshedDeduped = dedupeFetchedImages(refreshedImages || []);
              const refreshedCleaned = applyQuarantinePolicy(refreshedDeduped);
              const refreshedFiltered = refreshedCleaned;
              // Check if the specific image was updated
              const updatedImage = refreshedFiltered.find(img => img.id === imageId) || (refreshedImages || []).find((img: any) => img.id === imageId);
              if (updatedImage) {
                const hasNewAnalysis = updatedImage.ai_scan_metadata?.tier_1_analysis || 
                                      updatedImage.angle || 
                                      updatedImage.category;
                
                if (hasNewAnalysis || index === refreshAttempts.length - 1) {
                  // Analysis is complete or this is the last attempt
                  setAllImages(refreshedFiltered);
                  const sorted = getSortedImages();
                  setDisplayedImages(sorted.slice(0, Math.max(displayedImages.length, 50)));
                  onImagesUpdated?.();
                  console.log('✅ Gallery refreshed with updated analysis data', {
                    imageId,
                    hasTier1: !!updatedImage.ai_scan_metadata?.tier_1_analysis,
                    angle: updatedImage.angle,
                    category: updatedImage.category
                  });
                }
              }
            }
          } catch (err) {
            console.error('Error refreshing gallery:', err);
          }
        }, delay);
      });
    };
    
    const listener: EventListener = (evt) => {
      handleImageProcessingComplete(evt as unknown as CustomEvent).catch(() => null);
    };
    window.addEventListener('image_processing_complete', listener);
    
    return () => {
      window.removeEventListener('image_processing_complete', listener);
    };
  }, [vehicleId, displayedImages.length, onImagesUpdated]);

  // Re-sort displayed images when sort option or grouping changes
  useEffect(() => {
    if (showImages && displayedImages.length > 0) {
      const sortedImages = getSortedImages();
      setDisplayedImages(sortedImages.slice(0, displayedImages.length));
    }
  }, [sortBy, groupBySource, groupByCategory, chronologicalMode]);

  // Load tag counts when displayed images change
  useEffect(() => {
    if (displayedImages.length > 0) {
      loadImageTagCounts();
    }
  }, [displayedImages]);

  // NEW: Load set counts when enabled
  useEffect(() => {
    if (showSetCount && displayedImages.length > 0) {
      loadImageSetCounts();
    }
  }, [showSetCount, displayedImages]);

  const loadImageSetCounts = async () => {
    try {
      const imageIds = displayedImages.map(img => img.id);
      const counts = await ImageSetService.getImageSetCounts(imageIds);
      setImageSetCounts(counts);
    } catch (err) {
      console.error('Error loading set counts:', err);
    }
  };

  // NEW: Handle image selection
  const handleImageSelect = (imageId: string, event: React.MouseEvent) => {
    if (!selectMode || !onSelectionChange) return;
    
    event.stopPropagation();
    
    const newSelected = new Set(selectedImages || []);
    if (newSelected.has(imageId)) {
      newSelected.delete(imageId);
    } else {
      newSelected.add(imageId);
    }
    onSelectionChange(newSelected);
  };

  const handleUploadClick = () => {
    // Check if user is logged in
    if (!session?.user?.id) {
      setShowOnboardingModal(true);
      return;
    }
    
    // If logged in, trigger file input - check both possible IDs
    const inputId = allImages.length === 0 
      ? `image-upload-${vehicleId}` 
      : `gallery-upload-${vehicleId}`;
    document.getElementById(inputId)?.click();
  };

  const uploadFromQueue = async (selection?: FileList) => {
    if (!session?.user?.id) {
      setShowOnboardingModal(true);
      return;
    }
    if (!queue) {
      setUploadNotice({ queue, kind: 'error', message: 'Not saved. Confirm your account and select the originals again.' });
      return;
    }
    if (uploading.current === queue) return;
    const files = Array.from(selection ?? []);
    if (selection && !files.length) return;
    uploading.current = queue;
    setUploadNotice(null);
    setShowUploadNoticeDetails(false);
    setRecentUploadIds([]);
    setUploadProgress({ total: files.length, completed: 0, uploading: true });
    let saved = false;
    let jobId: string | undefined;
    const clearJob = () => { if (jobId) globalUploadStatusService.removeJob(jobId); };
    queue.signal.addEventListener('abort', clearJob, { once: true });
    try {
      if (files.length) {
        await queue.addFiles(files);
        saved = true;
      }
      if (queue.signal.aborted) return;
      if (!navigator.onLine) {
        setUploadNotice({ queue, kind: 'success', message: 'Saved in this browser. Reconnect and resume with this account.' });
        return;
      }

      const result = await queue.resume((completed, total, failed) => {
        jobId ??= globalUploadStatusService.createJob(vehicleId, total);
        globalUploadStatusService.updateJobProgress(jobId, completed - failed, failed);
        setUploadProgress({ completed, total, uploading: true });
      });
      if (queue.signal.aborted) return;
      const { imageIds, duplicates, errors, notes } = result;
      const summary = [
        imageIds.length && `${imageIds.length} uploaded`,
        duplicates && `${duplicates} already uploaded, left in place`,
        errors.length && `${errors.length} failed, saved for retry`,
      ].filter(Boolean).join(' · ');
      const heading = !errors.length ? 'Upload complete' : imageIds.length || duplicates ? 'Some uploads need retry' : 'Upload failed';
      setUploadNotice({
        queue,
        kind: errors.length ? 'error' : 'success',
        message: summary ? [`${heading}. ${summary}.`, ...new Set(notes)].join(' ') : 'No saved uploads for this vehicle.',
        details: errors,
      });
      if (!imageIds.length) return;
      const processing = globalUploadStatusService.createProcessingJob(vehicleId, imageIds);
      queue.signal.addEventListener('abort', () => globalUploadStatusService.removeProcessingJob(processing), { once: true });
      setRecentUploadIds(imageIds);
      onImagesUpdated?.();
      // A gallery read can fail independently of an acknowledged delivery.
      const refreshed = await fetchGalleryImages(vehicleId).catch(() => null);
      if (queue.signal.aborted || !refreshed) return;
      const images = applyQuarantinePolicy(dedupeFetchedImages(refreshed));
      setSortBy('date_desc');
      setAllImages(images);
      setShowImages(true);
      setDisplayedImages(sortRows(images, 'date_desc').slice(0, Math.max(displayedImages.length, imagesPerPage)));
    } catch {
      if (!queue.signal.aborted) setUploadNotice({ queue, kind: 'error', message: files.length && !saved
        ? 'Not saved. Keep the originals, check this account and browser storage, then select them again.'
        : 'Upload interrupted. Reconnect with this account and retry saved uploads.' });
    } finally {
      clearJob();
      queue.signal.removeEventListener('abort', clearJob);
      if (uploading.current === queue) uploading.current = null;
      if (!queue.signal.aborted) setUploadProgress({ total: 0, completed: 0, uploading: false });
    }
  };

  const resumeButton = queue && !uploadProgress.uploading && pendingCount !== 0 && (
    <button className="button button-secondary" onClick={() => void uploadFromQueue()}>
      {pendingCount === null ? 'Retry saved uploads' : `Resume upload (${pendingCount} ${pendingCount === 1 ? 'file' : 'files'})`}
    </button>
  );

  // Thumbnail paging must not limit the viewer's navigation. Keep selection by
  // identity so appending or sorting thumbnails cannot change the open photo.
  const lightboxImages = getSortedImages();
  const currentImageIndex = lightboxImages.findIndex(image => String(image.id) === currentImageId);
  const openLightboxById = (imageId: string) => {
    if (!lightboxImages.some(image => String(image.id) === imageId)) return;
    setCurrentImageId(imageId);
    setLightboxOpen(true);
    loadImageTags(imageId);
  };
  const openLightbox = (index: number) => {
    const imageId = displayedImages[index]?.id;
    if (imageId) openLightboxById(String(imageId));
  };

  const nextImage = () => {
    if (!lightboxImages.length) return;
    const image = lightboxImages[(currentImageIndex + 1) % lightboxImages.length];
    openLightboxById(String(image.id));
  };

  const previousImage = () => {
    if (!lightboxImages.length) return;
    const image = lightboxImages[(currentImageIndex - 1 + lightboxImages.length) % lightboxImages.length];
    openLightboxById(String(image.id));
  };

  const getDisplayDate = (image: any) => {
    const eff = getEffectiveImageDate(image, auctionStartDate);
    if (!eff.iso) return '';
    try {
      const date = new Date(eff.iso);
      if (isNaN(date.getTime())) return '';
      const formatted = date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
      return formatted + (eff.label || '');
    } catch (e) {
      return '';
    }
  };

  /** Display name for lightbox header: caption, filename, zone, angle, or doc type */
  const getImageDisplayName = (image: any): string => {
    if (!image) return '';
    const caption = image.caption && String(image.caption).trim();
    if (caption) return caption;
    const file = image.file_name || image.filename;
    if (file && String(file).trim()) return String(file).trim();
    const zone = image.vehicle_zone && String(image.vehicle_zone).replace(/_/g, ' ').trim();
    if (zone) return zone;
    const angle = image.angle && String(image.angle).replace(/_/g, ' ').trim();
    if (angle) return angle;
    const doc = image.document_category || image.sensitive_type;
    if (doc && String(doc).trim()) return String(doc).replace(/_/g, ' ').trim();
    const cat = image.category && String(image.category).trim();
    if (cat) return cat;
    return '';
  };

  const handleShowImages = () => {
    setShowImages(true);
    loadMoreImages();
  };

  const handleUnloadImages = () => {
    setShowImages(false);
    setDisplayedImages([]);
  };

  // Auto-load images progressively until all displayed
  useEffect(() => {
    if (!autoLoad || !showImages) return;
    if (loadingMore) return;
    if (displayedImages.length >= allImages.length) {
      setAutoLoad(false);
      return;
    }
    const t = setTimeout(() => loadMoreImages(), 120);
    return () => clearTimeout(t);
  }, [autoLoad, showImages, loadingMore, displayedImages.length, allImages.length]);

  // Load tag counts for all images (disabled - using new tagging system)
  const loadImageTagCounts = async () => {
    setImageTagCounts({});
    return;
  };

  // Load a few tag texts per image for display (disabled - using new tagging system)
  const loadImageTagTexts = async (imageIds: string[]) => {
    console.debug('Tag texts disabled in ImageGallery - use SimplePhotoTagger instead');
    return;
  };

  // Load image comment counts in batch
  const loadImageCommentCounts = async (imageIds: string[]) => {
    const ids = Array.from(new Set(imageIds.filter(Boolean)));
    if (ids.length === 0) return;
    try {
      const { data, error } = await supabase
        .from('vehicle_image_comments')
        .select('image_id')
        .in('image_id', ids);
      if (error) return;
      const counts: Record<string, number> = {};
      (data || []).forEach((row: any) => {
        counts[row.image_id] = (counts[row.image_id] || 0) + 1;
      });
      setImageCommentCounts(prev => ({ ...prev, ...counts }));
    } catch (e) {
      // ignore
    }
  };

  // Load uploader names for a set of user IDs
  const loadUploaderNames = async (userIds: string[]) => {
    const ids = Array.from(new Set((userIds as string[]).filter(Boolean)));
    if (ids.length === 0) return;
    try {
      const { data, error } = await supabase
        .from('profiles')
        .select('id, username, full_name')
        .in('id', ids);
      if (error) return;
      const byId: Record<string, string> = {};
      (data || []).forEach((p: any) => {
        byId[p.id] = p.username || p.full_name || 'user';
      });
      setImageUploaderNames(prev => ({ ...prev, ...byId }));
    } catch (e) {
      // ignore
    }
  };

  // Load full attribution including ghost users, organizations, and location
  const loadImageAttributions = async (imageIds: string[]) => {
    const ids = Array.from(new Set(imageIds.filter(Boolean)));
    if (ids.length === 0) return;
    try {
      const { data, error } = await supabase
        .from('vehicle_images')
        .select(`
          id,
          exif_data,
          uploaded_by,
          device_attributions (
            ghost_users (
              display_name,
              camera_make,
              camera_model
            )
          )
        `)
        .in('id', ids);

      if (error) throw error;

      const attributionMap: Record<string, any> = {};
      (data || []).forEach((img: any) => {
        const attr = img.device_attributions?.[0];
        const gps = img.exif_data?.gps;
        const location = gps ? `${gps.latitude?.toFixed(4)}, ${gps.longitude?.toFixed(4)}` : null;

        attributionMap[img.id] = {
          photographer: attr?.ghost_users?.display_name || 
                       (attr?.ghost_users ? `${attr.ghost_users.camera_make} ${attr.ghost_users.camera_model}`.trim() : null),
          location: location
        };
      });

      setImageAttributions(prev => ({ ...prev, ...attributionMap }));
    } catch (e) {
      console.error('Error loading attributions:', e);
    }
  };

  // Load view counts from user_activity (event_type='view', entity_type='image')
  const loadImageViewCounts = async (imageIds: string[]) => {
    const ids = Array.from(new Set(imageIds.filter(Boolean)));
    if (ids.length === 0) return;
    try {
      const { data, error } = await supabase
        .from('user_activity')
        .select('entity_id')
        .eq('event_type', 'view')
        .eq('entity_type', 'image')
        .in('entity_id', ids);
      if (error) return;
      const counts: Record<string, number> = {};
      (data || []).forEach((row: any) => {
        counts[row.entity_id] = (counts[row.entity_id] || 0) + 1;
      });
      setImageViewCounts(prev => ({ ...prev, ...counts }));
    } catch (e) {
      // ignore
    }
  };

  // Load uploader organization names (shop display_name) by owner_user_id
  const loadUploaderOrgNames = async (userIds: string[]) => {
    const ids = Array.from(new Set((userIds as string[]).filter(Boolean)));
    if (ids.length === 0) return;
    try {
      const { data, error } = await supabase
        .from('shops')
        .select('owner_user_id, display_name')
        .in('owner_user_id', ids);
      if (error) return;
      const byId: Record<string, string> = {};
      (data || []).forEach((s: any) => {
        if (!byId[s.owner_user_id]) byId[s.owner_user_id] = s.display_name;
      });
      setUploaderOrgNames(prev => ({ ...prev, ...byId }));
    } catch (e) {
      // ignore
    }
  };

  // Helper: determine time-of-day label from timestamp
  const getTimeOfDayLabel = (dt?: string) => {
    if (!dt) return '';
    const d = new Date(dt);
    const h = d.getHours();
    if (h < 5) return 'night';
    if (h < 12) return 'morning';
    if (h < 17) return 'afternoon';
    if (h < 20) return 'evening';
    return 'night';
  };

  // Helper: format camera text from EXIF which may be a string or an object { make, model }
  const getCameraText = (exif: any): string => {
    if (!exif || !exif.camera) return '';
    const cam = exif.camera;
    if (typeof cam === 'string') return cam;
    if (cam && (cam.make || cam.model)) {
      return [cam.make, cam.model].filter(Boolean).join(' ').trim();
    }
    return '';
  };

  // Truncate URL for metadata display (max length, show start + ... + end)
  const truncateUrl = (url: string | undefined, maxLen = 50): string => {
    if (!url || typeof url !== 'string') return '';
    const s = url.trim();
    if (s.length <= maxLen) return s;
    const half = Math.floor((maxLen - 3) / 2);
    return s.slice(0, half) + '…' + s.slice(-half);
  };

  // Helper: format location text from EXIF which may be a string or an object
  const getLocationText = (exif: any): string => {
    if (!exif || !exif.location) return '';
    const loc = exif.location;
    if (typeof loc === 'string') return loc;
    // Handle location object with latitude/longitude (coordinates only)
    if (loc.latitude && loc.longitude && !loc.city && !loc.state) {
      return `${loc.latitude.toFixed?.(4) || loc.latitude}, ${loc.longitude.toFixed?.(4) || loc.longitude}`;
    }
    // Handle location object with city/state/country
    const parts = [
      loc.city || loc.nearest_city || '',
      loc.state || loc.region || '',
      loc.country || ''
    ].filter(Boolean);
    const joined = parts.join(', ');
    return (joined || loc.zip || '').toString();
  };

  const humanizeMetadataToken = (value: any): string => {
    const raw = String(value || '').trim();
    if (!raw) return '';
    return raw
      .replace(/^ext_|^int_|^mech_|^wheel_|^detail_|^panel_/, '')
      .replace(/[_-]+/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
  };

  const toTitleCase = (value: string): string =>
    value.replace(/\b\w/g, (char) => char.toUpperCase());

  const formatInfoDate = (dt?: string): string => {
    if (!dt) return '';
    try {
      const d = new Date(dt);
      if (Number.isNaN(d.getTime())) return '';
      return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
    } catch {
      return '';
    }
  };

  const summarizeDamageFlags = (damageFlags: any): string => {
    if (!Array.isArray(damageFlags) || damageFlags.length === 0) return '';
    const sample = damageFlags
      .slice(0, 2)
      .map((flag: string) => humanizeMetadataToken(flag))
      .filter(Boolean);
    if (sample.length === 0) return '';
    const extra = damageFlags.length - sample.length;
    return `Damage: ${sample.join(', ')}${extra > 0 ? ` +${extra} more` : ''}`;
  };

  const getInfoTitle = (image: any): string => {
    if ((image as any).__external) return 'Listing image';
    const caption = String(image?.caption || '').trim();
    if (caption) return caption;

    const angle = humanizeMetadataToken(image?.angle);
    if (angle) return toTitleCase(angle);

    const zone = humanizeMetadataToken(image?.vehicle_zone);
    if (zone) return toTitleCase(zone);

    const category = humanizeMetadataToken(image?.category);
    if (category) return `${toTitleCase(category)} image`;

    return `Vehicle photo ${image?.id ? `#${String(image.id).slice(0, 6)}` : ''}`.trim();
  };

  // Load tags for the current image (disabled - using new tagging system)
  const loadImageTags = async (imageId: string) => {
    console.debug('Image tags disabled in ImageGallery - use SimplePhotoTagger instead');
    setImageTags([]);
    return;
  };

  // Handle clicking on image to create tags
  const handleImageClick = (e: React.MouseEvent) => {
    if (!showTags || !canCreateTags) return;

    e.stopPropagation();

    const rect = e.currentTarget.getBoundingClientRect();
    const x = ((e.clientX - rect.left) / rect.width) * 100;
    const y = ((e.clientY - rect.top) / rect.height) * 100;

    const newTagId = `tag-${Date.now()}`;
    const newTag: ImageTag = {
      id: newTagId,
      x: x,
      y: y,
      text: '',
      type: selectedTagType,
      isEditing: true
    };

    setImageTags(prev => [...prev, newTag]);
    setActiveTagId(newTagId);
    setTagText('');
  };

  // Save a new tag to the database (disabled - using new tagging system)
  const saveTag = async (tagId: string) => {
    // Remove the temporary tag from UI
    setImageTags(prev => prev.filter(t => t.id !== tagId));
    setTagText('');
    setActiveTagId(null);
  };

  if (loading && !preview) {
    return <div className="text-center p-8">Loading vehicle images...</div>;
  }

  if (error && !preview) {
    return <div className="text-center p-8 text-red-500">{error}</div>;
  }

  // If gallery filter is active and produces 0 results, show a message
  if (galleryFilter && galleryFilteredImages.length === 0 && allImages.length > 0) {
    return (
      <div style={{
        padding: '16px',
        fontFamily: 'Arial, Helvetica, sans-serif',
        fontSize: '10px',
        color: 'var(--text-secondary)',
        textAlign: 'center',
        letterSpacing: '0.3px',
      }}>
        {preview ? (error ? 'The gallery could not finish loading. Matches may be missing.' : 'Checking the rest of the gallery…')
          : galleryFilter.field && fieldEvidence.isPending ? 'Reading cited images…'
          : galleryFilter.field && fieldEvidence.isError ? 'Cited images could not be read.'
            : partialLoad ? 'No matching images in the loaded gallery. More admitted images remain.'
              : 'No images match this filter'}
      </div>
    );
  }

  // If no images, show upload UI (always visible to encourage uploads)
  if (allImages.length === 0) {
    return (
      <div style={{ padding: 'var(--space-4)' }}>
        <div style={{ 
          textAlign: 'center', 
          padding: 'var(--space-6)', 
          border: '2px dashed var(--border)', marginBottom: 'var(--space-3)'
        }}>
          <p className="text" style={{ marginBottom: 'var(--space-2)', fontWeight: 700, fontSize: '16px' }}>
            No images yet
          </p>
          <p className="text-small text-muted" style={{ marginBottom: 'var(--space-3)' }}>
            Upload the first image to get started
          </p>
          {queue && uploadProgress.uploading && <p role="status">Saving and uploading images…</p>}
          {uploadNotice && <p role="status">{uploadNotice.message} {uploadNotice.details?.[0]}</p>}
          {resumeButton}
          <input
            key={viewerKey}
            type="file"
            multiple
            accept="image/*"
            onChange={(e) => {
              if (e.target.files) void uploadFromQueue(e.target.files);
              e.target.value = '';
            }}
            style={{ display: 'none' }}
            id={`image-upload-${vehicleId}`}
          />
          <button
            disabled={uploadProgress.uploading}
            onClick={handleUploadClick}
            className="button button-primary"
            style={{ 
              cursor: 'pointer',
              fontSize: '12px',
              padding: '10px 20px'
            }}
          >
            Upload Images
          </button>
          {normalizeFallbackUrls(fallbackImageUrls).length > 0 && (
            <div style={{ marginTop: 12 }}>
              <div className="text-small text-muted" style={{ fontSize: '11px', marginBottom: 8 }}>
                We found listing images for this vehicle, but the database has not been backfilled yet.
              </div>
              <button
                className="button button-secondary"
                style={{ fontSize: '12px', padding: '10px 20px' }}
                onClick={() => {
                  // Trigger a refetch via state: simplest is to just reload the page section
                  window.location.reload();
                }}
              >
                Show Listing Images
              </button>
            </div>
          )}
          <div className="text-small text-muted" style={{ marginTop: '10px', fontSize: '11px' }}>
            Ownership/title documents should be submitted via the Ownership panel (not the gallery).
          </div>
        </div>
        
        {/* Onboarding Modal */}
        <OnboardingSlideshow
          isOpen={showOnboardingModal}
          onClose={() => setShowOnboardingModal(false)}
        />
      </div>
    );
  }

  const currentImage = lightboxImages[currentImageIndex];
  const lightboxImageId = currentImage && String((currentImage as any).__external) === 'true' ? undefined : (isUuid(String(currentImage?.id || '')) ? String(currentImage.id) : undefined);

  return (
    <div>
      {preview && <p role={error ? 'alert' : 'status'}>
        {error ? 'The gallery could not finish loading. Showing the photos received.' : 'Reading image analysis and remaining photos…'}
      </p>}
      {usingFallback && (
        <div style={{ marginBottom: 'var(--space-2)', display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap', fontSize: '11px' }}>
          <span className="text-muted">Listing images · read-only until imported</span>
          {session?.user?.id && normalizeFallbackUrls(fallbackImageUrls).length > 0 && (
            <>
              <button
                className="button button-secondary"
                style={{ fontSize: '11px', padding: '4px 10px', cursor: importingFallback ? 'not-allowed' : 'pointer', opacity: importingFallback ? 0.7 : 1 }}
                onClick={importFallbackImages}
                disabled={importingFallback}
              >
                {importingFallback ? 'Importing...' : `Import ${Math.min(normalizeFallbackUrls(fallbackImageUrls).length, 120)} Images`}
              </button>
            </>
          )}
        </div>
      )}
      {/* Upload Progress Bar */}
      {queue && uploadProgress.uploading && (
        <div className="card" style={{ marginBottom: 'var(--space-4)' }}>
          <div className="card-body">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 'var(--space-2)' }}>
              <span className="text">Uploading images...</span>
              <span className="text-muted">{uploadProgress.completed} of {uploadProgress.total}</span>
            </div>
            <div style={{
              width: '100%',
              height: '8px',
              backgroundColor: 'var(--grey-200)',
              border: '1px inset var(--border-medium)'
            }}>
              <div style={{
                width: `${(uploadProgress.completed / Math.max(1, uploadProgress.total)) * 100}%`,
                height: '100%',
                backgroundColor: 'var(--grey-600)'
              }}></div>
            </div>
          </div>
        </div>
      )}

      {/* Upload Result Notice (answers "where did it go?" and surfaces failures) */}
      {uploadNotice && !uploadProgress.uploading && (
        <div className="card" style={{ marginBottom: 'var(--space-3)' }}>
          <div className="card-body" style={{ fontSize: '11px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
              <div style={{ fontWeight: 800, color: uploadNotice.kind === 'error' ? 'var(--warning-dark)' : 'var(--text)' }}>
                {uploadNotice.message}
              </div>
              <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
                {recentUploadIds.length > 0 && (
                  <button
                    className="button button-secondary"
                    style={{ fontSize: '11px', padding: '4px 10px' }}
                    onClick={() => {
                      const nextSort: 'quality' | 'date_desc' | 'date_asc' = 'date_desc';
                      setSortBy(nextSort);
                      setChronologicalMode('off');
                      setGroupByCategory(false);
                      setGroupBySource(false);
                      setShowImages(true);
                      try {
                        const sortedAll = sortRows(allImages || [], nextSort);
                        setDisplayedImages(sortedAll.slice(0, Math.max(displayedImages.length || imagesPerPage, imagesPerPage)));
                      } catch {
                        // ignore
                      }
                    }}
                  >
                    Show newest
                  </button>
                )}
                {uploadNotice.details && uploadNotice.details.length > 0 && (
                  <button
                    className="button"
                    style={{ fontSize: '11px', padding: '4px 10px' }}
                    onClick={() => setShowUploadNoticeDetails((v) => !v)}
                  >
                    {showUploadNoticeDetails ? 'Hide details' : 'Details'}
                  </button>
                )}
                <button
                  className="button"
                  style={{ fontSize: '11px', padding: '4px 10px' }}
                  onClick={() => {
                    setUploadNotice(null);
                    setShowUploadNoticeDetails(false);
                  }}
                >
                  Dismiss
                </button>
              </div>
            </div>

            {showUploadNoticeDetails && uploadNotice.details && uploadNotice.details.length > 0 && (
              <div style={{ marginTop: 8 }}>
                <ul style={{ margin: 0, paddingLeft: 18 }}>
                  {uploadNotice.details.slice(0, 10).map((d, idx) => (
                    <li key={idx} style={{ marginBottom: 4, color: 'var(--text-muted)' }}>
                      {d}
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>
        </div>
      )}

      {/* Story Summary Bar */}
      {allImages.length > 0 && (() => {
        // Walk-around categories: 11 canonical angles
        const WALKAROUND_CATEGORIES: { key: string; label: string; match: (zone: string) => boolean }[] = [
          { key: 'front', label: 'FRONT', match: (z) => z === 'ext_front' },
          { key: 'front_34', label: 'FRONT 3/4', match: (z) => z === 'ext_front_driver' || z === 'ext_front_passenger' },
          { key: 'driver', label: 'DRIVER', match: (z) => z === 'ext_driver_side' },
          { key: 'rear_34', label: 'REAR 3/4', match: (z) => z === 'ext_rear_driver' || z === 'ext_rear_passenger' },
          { key: 'rear', label: 'REAR', match: (z) => z === 'ext_rear' },
          { key: 'passenger', label: 'PASSENGER', match: (z) => z === 'ext_passenger_side' },
          { key: 'interior', label: 'INTERIOR', match: (z) => z.startsWith('int_') },
          { key: 'engine', label: 'ENGINE', match: (z) => z === 'mech_engine_bay' },
          { key: 'under', label: 'UNDER', match: (z) => z === 'ext_undercarriage' || z === 'mech_suspension' || z === 'mech_transmission' },
          { key: 'wheels', label: 'WHEELS', match: (z) => z.startsWith('wheel_') },
          { key: 'detail', label: 'DETAIL', match: (z) => z.startsWith('detail_') },
        ];

        const totalCount = allImages.length;

        // Angle coverage
        const coveredCategories = new Set<string>();
        for (const img of allImages) {
          const zone = String(img?.vehicle_zone || '').toLowerCase().trim();
          if (!zone) continue;
          for (const cat of WALKAROUND_CATEGORIES) {
            if (cat.match(zone)) { coveredCategories.add(cat.key); break; }
          }
        }
        const anglesCovered = coveredCategories.size;
        const anglesTotal = WALKAROUND_CATEGORIES.length;

        // Average condition score
        const conditionScores = allImages
          .map((img: any) => img?.condition_score)
          .filter((s: any) => typeof s === 'number' && s > 0);
        const avgCondition = conditionScores.length > 0
          ? (conditionScores.reduce((a: number, b: number) => a + b, 0) / conditionScores.length)
          : null;

        // Damage flags count (unique)
        const allDamageFlags = new Set<string>();
        for (const img of allImages) {
          if (Array.isArray(img?.damage_flags)) {
            for (const f of img.damage_flags) {
              if (typeof f === 'string' && f.trim()) allDamageFlags.add(f.trim().toLowerCase());
            }
          }
        }
        const damageCount = allDamageFlags.size;

        // Most recent photo date
        let latestDate: Date | null = null;
        for (const img of allImages) {
          const d = img?.taken_at || img?.created_at;
          if (d) {
            const parsed = new Date(d);
            if (!isNaN(parsed.getTime()) && (!latestDate || parsed > latestDate)) {
              latestDate = parsed;
            }
          }
        }
        const latestDateStr = latestDate
          ? latestDate.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
          : null;

        // Coverage color
        const coverageColor = anglesCovered >= 8
          ? 'var(--success)'
          : anglesCovered >= 5
            ? 'var(--warning)'
            : 'var(--error)';

        // Condition sparkline per zone category (EXT, INT, ENG, etc.)
        const SPARKLINE_ZONES: { key: string; label: string; match: (z: string) => boolean }[] = [
          { key: 'ext', label: 'EXT', match: (z) => z.startsWith('ext_') },
          { key: 'int', label: 'INT', match: (z) => z.startsWith('int_') },
          { key: 'eng', label: 'ENG', match: (z) => z === 'mech_engine_bay' },
          { key: 'whl', label: 'WHL', match: (z) => z.startsWith('wheel_') },
          { key: 'dtl', label: 'DTL', match: (z) => z.startsWith('detail_') },
        ];
        const zoneConditions: { label: string; avg: number }[] = [];
        for (const sz of SPARKLINE_ZONES) {
          const scores = allImages
            .filter((img: any) => {
              const zone = String(img?.vehicle_zone || '').toLowerCase().trim();
              return zone && sz.match(zone) && typeof img?.condition_score === 'number' && img.condition_score > 0;
            })
            .map((img: any) => img.condition_score as number);
          if (scores.length > 0) {
            zoneConditions.push({
              label: sz.label,
              avg: scores.reduce((a, b) => a + b, 0) / scores.length,
            });
          }
        }
        const showSparkline = zoneConditions.length >= 3;

        // Build sparkline string: 5 blocks = score out of 5
        const renderSparkline = (score: number) => {
          const filled = Math.round(score);
          const empty = 5 - filled;
          return '\u2588'.repeat(filled) + '\u2591'.repeat(empty);
        };

        const parts: React.ReactNode[] = [];
        parts.push(<span key="count" title={countTitle}>{countLabel(totalCount, 'photos')}</span>);
        if (duplicateCount > 0) {
          parts.push(
            <span key="dupes" style={{ color: 'var(--text-muted)', opacity: 0.7 }}>
              {duplicateCount} dupe{duplicateCount !== 1 ? 's' : ''} removed
            </span>
          );
        }
        parts.push(
          <span key="coverage" style={{ color: coverageColor }}>
            {anglesCovered}/{anglesTotal} angles covered
          </span>
        );
        if (avgCondition !== null) {
          parts.push(<span key="condition">Avg condition: {avgCondition.toFixed(1)}/5</span>);
        }
        parts.push(
          <span key="damage" style={{ color: damageCount > 0 ? 'var(--error)' : undefined }}>
            {damageCount} damage flag{damageCount !== 1 ? 's' : ''}
          </span>
        );
        if (latestDateStr) {
          parts.push(<span key="date">Last photo: {latestDateStr}</span>);
        }

        return (
          <div className="gallery-story-bar" style={{
            padding: '4px 12px',
            fontFamily: "'Courier New', monospace",
            fontSize: '11px',
            color: 'var(--text-muted)',
            lineHeight: '18px',
            textAlign: 'left',
            borderBottom: '1px solid var(--border)',
          }}>
            <div>
              {parts.map((part, i) => (
                <React.Fragment key={i}>
                  {i > 0 && <span style={{ margin: '0 6px', opacity: 0.4 }}>{'\u00B7'}</span>}
                  {part}
                </React.Fragment>
              ))}
            </div>
            {showSparkline && (
              <div style={{ marginTop: '2px', letterSpacing: '0.5px' }}>
                {zoneConditions.map((zc, i) => (
                  <React.Fragment key={zc.label}>
                    {i > 0 && <span style={{ margin: '0 6px', opacity: 0.3 }}> </span>}
                    <span style={{ opacity: 0.6 }}>{zc.label}:</span>
                    <span style={{ color: zc.avg >= 3.5 ? 'var(--success)' : zc.avg >= 2.5 ? 'var(--warning)' : 'var(--error)', letterSpacing: '-0.5px' }}>
                      {renderSparkline(zc.avg)}
                    </span>
                  </React.Fragment>
                ))}
              </div>
            )}
          </div>
        );
      })()}

      {/* Gallery Controls */}
      <div className="card-header gallery-controls-bar">
        <div style={{ 
          display: 'flex', 
          alignItems: 'center', 
          justifyContent: 'flex-start', 
          gap: 'var(--space-2)', 
          flexWrap: 'wrap', 
          minWidth: 0,
          width: '100%',
          boxSizing: 'border-box'
        }}>
          {/* Image Count - positioned on the left */}
          <span style={{ 
            fontSize: '11px', 
            color: 'var(--text-muted)', 
            fontWeight: 600,
            whiteSpace: 'nowrap',
            flexShrink: 0,
            marginRight: 'auto'
          }}>
            <span title={countTitle}>{countLabel(allImages.length, allImages.length === 1 ? 'image' : 'images')}</span>
          </span>

          {/* View Mode — hidden when parent controls via galleryView (e.g. vehicle profile toolbar) */}
          {galleryView == null && (
          <div style={{ 
            display: 'flex', 
            border: '2px solid var(--border)', 
            backgroundColor: 'var(--white)',
            flexShrink: 0
          }}>
            <button
              onClick={() => setViewMode('zones')}
              className={viewMode === 'zones' ? 'button button-primary' : 'button'}
              style={{
                padding: '4px 12px',
                fontSize: '11px',
                margin: 0,
                border: 'none', height: '24px',
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
            >
              Zones
            </button>
            <button
              onClick={() => setViewMode('grid')}
              className={viewMode === 'grid' ? 'button button-primary' : 'button'}
              style={{
                padding: '4px 12px',
                fontSize: '11px',
                margin: 0,
                border: 'none', height: '24px',
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
            >
              Grid
            </button>
            <button
              onClick={() => setViewMode('masonry')}
              className={viewMode === 'masonry' ? 'button button-primary' : 'button'}
              style={{ 
                padding: '4px 12px', 
                fontSize: '11px', 
                margin: 0, 
                border: 'none', height: '24px', 
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
            >
              Full
            </button>
            <button
              onClick={() => setViewMode('list')}
              className={viewMode === 'list' ? 'button button-primary' : 'button'}
              style={{
                padding: '4px 12px',
                fontSize: '11px',
                margin: 0,
                border: 'none', height: '24px',
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
            >
              Info
            </button>
            <button
              onClick={() => setViewMode('bundles')}
              className={viewMode === 'bundles' ? 'button button-primary' : 'button'}
              style={{
                padding: '4px 12px',
                fontSize: '11px',
                margin: 0,
                border: 'none', height: '24px',
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
            >
              Sessions
            </button>
          </div>
          )}

          {/* Toggle Buttons for Sorting */}
          <div style={{ 
            display: 'flex', 
            gap: '4px', 
            alignItems: 'center',
            flexWrap: 'wrap',
            flexShrink: 1,
            minWidth: 0
          }}>
            {/* Group by Source Toggle */}
            <button
              onClick={() => {
                const next = !groupBySource;
                setGroupBySource(next);
                if (next) {
                  setGroupByCategory(false); // Disable category grouping when enabling source
                  setShowImages(true);
                  try {
                    const sortedAll = sortRows(allImages || [], sortBy);
                    setDisplayedImages(sortedAll.slice(0, MAX_INITIAL_DISPLAY));
                    setAutoLoad(true);
                  } catch {
                    // non-fatal
                  }
                }
              }}
              className={groupBySource ? 'button button-primary' : 'button'}
              style={{ 
                fontSize: '11px', 
                padding: '4px 8px', 
                height: '24px', 
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
              title="Group images by source (User, Import Queue, Organization, BaT, External)"
            >
              Source
            </button>
            {/* Groups Toggle */}
            <button
              onClick={() => {
                setGroupByCategory(!groupByCategory);
                if (!groupByCategory) setGroupBySource(false); // Disable source grouping when enabling category
              }}
              className={groupByCategory ? 'button button-primary' : 'button'}
              style={{ 
                fontSize: '11px', 
                padding: '4px 8px', 
                height: '24px', 
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
              title="Group images by category"
            >
              Category
            </button>
            
            {/* Chronological Toggle (3-state: off -> asc -> desc -> off) */}
            <button
              onClick={() => {
                if (chronologicalMode === 'off') setChronologicalMode('asc');
                else if (chronologicalMode === 'asc') setChronologicalMode('desc');
                else setChronologicalMode('off');
              }}
              className={chronologicalMode !== 'off' ? 'button button-primary' : 'button'}
              style={{ 
                fontSize: '11px', 
                padding: '4px 8px', 
                height: '24px', 
                minHeight: '24px',
                whiteSpace: 'nowrap',
                flexShrink: 0
              }}
              title={`Chronological: ${chronologicalMode === 'off' ? 'Off' : chronologicalMode === 'asc' ? 'Ascending' : 'Descending'}`}
            >
              Chrono{chronologicalMode === 'asc' ? ' ↑' : chronologicalMode === 'desc' ? ' ↓' : ''}
            </button>
          </div>

          {/* Images Per Row Slider */}
          {(viewMode === 'grid' || viewMode === 'zones') && (
            <div style={{ 
              display: 'flex', 
              alignItems: 'center', 
              gap: '8px', 
              minWidth: '120px',
              maxWidth: '200px',
              flexShrink: 1
            }}>
              <input
                type="range"
                min="1"
                max="16"
                value={imagesPerRow}
                onChange={(e) => setImagesPerRow(parseInt(e.target.value, 10))}
                className="nuke-range nuke-range-accent"
                style={{ flex: 1, minWidth: 0 }}
                title={`${imagesPerRow} images per row`}
              />
            </div>
          )}

          {/* Upload Button */}
          {resumeButton}
          <input
            key={viewerKey}
            id={`gallery-upload-${vehicleId}`}
            type="file"
            multiple
            accept="image/*"
            onChange={(e) => {
              if (e.target.files) {
                void uploadFromQueue(e.target.files);
                e.target.value = '';
              }
            }}
            style={{ display: 'none' }}
          />
          <button
            disabled={uploadProgress.uploading}
            onClick={handleUploadClick}
            className="button button-primary"
            style={{ 
              fontSize: '11px', 
              padding: '4px 12px', 
              cursor: 'pointer', 
              height: '24px', 
              minHeight: '24px',
              whiteSpace: 'nowrap',
              flexShrink: 0
            }}
          >
            Upload
          </button>
        </div>
      </div>

      {/* Show/Hide Images Controls */}
      {!showImages && allImages.length > 0 && (
        <div className="card-body" style={{ textAlign: 'center', padding: 'var(--space-4)' }}>
          <button
            className="button button-primary"
            onClick={handleShowImages}
            style={{ marginBottom: 'var(--space-2)' }}
          >
            Show Images ({allImages.length})
          </button>
          <p className="text text-muted" style={{ fontSize: '9px' }}>
            Images load progressively for better performance
          </p>
        </div>
      )}

      {/* Bulk Medium Tagging Toolbar (select mode) */}
      {selectMode && selectedImages && selectedImages.size > 0 && (
        <div style={{
          display: 'flex',
          alignItems: 'center',
          gap: '6px',
          padding: '6px 12px',
          backgroundColor: 'var(--surface)',
          borderBottom: '2px solid var(--border)',
        }}>
          <span style={{
            fontSize: '9px',
            fontWeight: 700,
            fontFamily: 'Arial, Helvetica, sans-serif',
            color: 'var(--text-muted)',
            letterSpacing: '0.5px',
            marginRight: '4px',
          }}>
            MEDIUM
          </span>
          {(['photograph', 'render', 'drawing', 'screenshot'] as const).map((m) => {
            const labels: Record<string, string> = { photograph: 'PHOTO', render: 'RENDER', drawing: 'DRAWING', screenshot: 'SCREEN' };
            return (
              <button
                key={m}
                onClick={async () => {
                  if (!selectedImages || selectedImages.size === 0) return;
                  const ids = Array.from(selectedImages);
                  const { error } = await supabase
                    .from('vehicle_images')
                    .update({ image_medium: m })
                    .in('id', ids);
                  if (error) {
                    console.error('Bulk medium update failed:', error);
                    return;
                  }
                  // Refresh gallery
                  window.dispatchEvent(new CustomEvent('vehicle_images_updated', { detail: { vehicleId } } as any));
                  // Update local state
                  setAllImages(prev => prev.map(img =>
                    ids.includes(img.id) ? { ...img, image_medium: m } : img
                  ));
                  setDisplayedImages(prev => prev.map(img =>
                    ids.includes(img.id) ? { ...img, image_medium: m } : img
                  ));
                  // Clear selection
                  onSelectionChange?.(new Set());
                }}
                style={{
                  padding: '3px 8px',
                  fontSize: '9px',
                  fontWeight: 700,
                  fontFamily: 'Arial, Helvetica, sans-serif',
                  letterSpacing: '0.3px',
                  border: '2px solid var(--grey-600)',
                  backgroundColor: 'transparent',
                  color: 'var(--surface-elevated)',
                  cursor: 'pointer',
                }}
              >
                {labels[m]}
              </button>
            );
          })}
          <span style={{
            fontSize: '9px',
            fontFamily: 'Courier New, monospace',
            color: 'var(--text-muted)',
            marginLeft: 'auto',
          }}>
            {selectedImages.size} selected
          </span>
        </div>
      )}

      {/* Zones View */}
      {viewMode === 'zones' && showImages && (
        <div>
          {(() => {
            const zoneSections = groupImagesByZone(lightboxImages);
            // Build global index map for lightbox navigation
            const globalIndexMap = new Map<string, number>();
            lightboxImages.forEach((img: any, idx: number) => {
              globalIndexMap.set(String(img?.id || ''), idx);
            });

            // Smart auto-expand: only sections with images, capped at 4
            // Priority order: highlights, exterior, interior, engine_bay, then by most images
            const sectionsWithImages = zoneSections.filter((zs) => zs.images.length > 0);
            const priorityOrder = ['highlights', 'exterior', 'interior', 'engine_bay'];
            const autoExpandKeys = new Set<string>();

            // First pass: add priority sections that have images
            for (const key of priorityOrder) {
              if (autoExpandKeys.size >= 4) break;
              if (sectionsWithImages.some((zs) => zs.section.key === key)) {
                autoExpandKeys.add(key);
              }
            }

            // Second pass: fill remaining slots with sections sorted by image count desc
            if (autoExpandKeys.size < 4) {
              const remaining = sectionsWithImages
                .filter((zs) => !autoExpandKeys.has(zs.section.key))
                .sort((a, b) => b.images.length - a.images.length);
              for (const zs of remaining) {
                if (autoExpandKeys.size >= 4) break;
                autoExpandKeys.add(zs.section.key);
              }
            }

            // Count empty sections that were skipped (sections defined but with 0 images)
            const totalDefinedSections = zoneSections.length;
            const emptySectionCount = totalDefinedSections - sectionsWithImages.length;

            return (
              <>
                {sectionsWithImages.map((zs) => (
                  <ImageZoneSection
                    key={zs.section.key}
                    section={zs.section}
                    images={zs.images}
                    defaultOpen={autoExpandKeys.has(zs.section.key)}
                    imagesPerRow={imagesPerRow}
                    vehicleId={vehicleId}
                    onImageClick={(image) => openLightboxById(String(image.id))}
                    globalIndexMap={globalIndexMap}
                    selectMode={selectMode}
                    selectedImages={selectedImages}
                    onImageSelect={handleImageSelect}
                    sectionLabelOverride={usingFallback && zs.section.key === 'uncategorized' ? 'Listing images' : undefined}
                  />
                ))}
                {emptySectionCount > 0 && (
                  <div style={{
                    padding: '6px 12px',
                    fontSize: '10px',
                    color: 'var(--text-muted)',
                    fontFamily: "'Courier New', monospace",
                    borderTop: '1px solid var(--border)',
                  }}>
                    ({emptySectionCount} more section{emptySectionCount !== 1 ? 's' : ''} empty)
                  </div>
                )}
              </>
            );
          })()}
        </div>
      )}

      {/* Image Grid */}
      {viewMode === 'grid' && showImages && (
        <div>
          {(() => {
            // If grouping by source, add section headers
            if (groupBySource) {
              // Important: BaT image rows store the listing URL in exif_data.source_url, and may include
              // an array of listing memberships in exif_data.listing_urls. In multi-auction cases, a single
              // image can belong to multiple listings; we render it in each relevant group.
              const groupedMap = new Map<string, { key: string; source: ReturnType<typeof getImageSource>; sourceUrl: string | null; images: any[]; _seenIds: Set<string> }>();

              const addToGroup = (key: string, source: ReturnType<typeof getImageSource>, sourceUrl: string | null, image: any) => {
                if (!groupedMap.has(key)) {
                  groupedMap.set(key, { key, source, sourceUrl, images: [], _seenIds: new Set<string>() });
                }
                const g = groupedMap.get(key)!;
                const id = String(image?.id || '');
                if (id && g._seenIds.has(id)) return;
                if (id) g._seenIds.add(id);
                g.images.push(image);
              };

              for (const image of displayedImages) {
                const source = getImageSource(image);
                if (source.type === 'bat') {
                  const listingUrls = getBatListingUrlsForImage(image);
                  if (listingUrls.length > 0) {
                    for (const lu of listingUrls) addToGroup(`bat:${lu}`, source, lu, image);
                  } else {
                    addToGroup('bat', source, null, image);
                  }
                } else {
                  addToGroup(source.type, source, null, image);
                }
              }

              const sourcePriority: Record<string, number> = {
                user: 100,
                queue: 80,
                org: 60,
                bat: 40,
                external: 20
              };

              const groups = Array.from(groupedMap.values()).sort((a, b) => {
                const priA = sourcePriority[a.source.type] || 10;
                const priB = sourcePriority[b.source.type] || 10;
                if (priA !== priB) return priB - priA;

                // For BaT listing groups, prefer newest listing first (end_date/sold_at)
                if (a.source.type === 'bat' && b.source.type === 'bat') {
                  const metaA = a.sourceUrl ? batListingMetaByUrl[a.sourceUrl] : null;
                  const metaB = b.sourceUrl ? batListingMetaByUrl[b.sourceUrl] : null;
                  const dtA = metaA?.end_date || metaA?.sold_at || null;
                  const dtB = metaB?.end_date || metaB?.sold_at || null;
                  const msA = dtA ? new Date(dtA).getTime() : 0;
                  const msB = dtB ? new Date(dtB).getTime() : 0;
                  if (msA !== msB) return msB - msA;
                  return String(a.sourceUrl || '').localeCompare(String(b.sourceUrl || ''));
                }

                return a.key.localeCompare(b.key);
              });

              return groups.map((group) => (
                <div key={group.key}>
                  {/* Section Header */}
                  <div style={{
                    padding: 'var(--space-3) var(--space-2)',
                    backgroundColor: 'var(--grey-100)',
                    borderBottom: '2px solid var(--border)',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 'var(--space-2)'
                  }}>
                    <div style={{
                      width: '12px',
                      height: '12px',
                      backgroundColor: group.source.color,
                      border: '1px solid var(--border)'
                    }} />
                    <span style={{ 
                      fontSize: '12px', 
                      fontWeight: 700, 
                      color: 'var(--text)',
                      textTransform: 'uppercase'
                    }}>
                      {(() => {
                        // For BaT sources, split by auction/listing URL so relists appear as separate groups.
                        if (group.source.type === 'bat' && group.sourceUrl) {
                          const meta = batListingMetaByUrl[group.sourceUrl];
                          const lot = meta?.lot_number ? `Lot #${meta.lot_number}` : null;
                          const dt = meta?.end_date || meta?.sold_at;
                          const dateLabel = dt ? (() => {
                            try {
                              const d = new Date(dt);
                              if (!Number.isFinite(d.getTime())) return null;
                              return d.toLocaleDateString('en-US', { month: 'short', year: 'numeric' });
                            } catch {
                              return null;
                            }
                          })() : null;
                          const label = ['BaT', lot, dateLabel].filter(Boolean).join(' • ') || 'BaT';
                          return `${label} (${group.images.length})`;
                        }
                        return `${group.source.label} (${group.images.length})`;
                      })()}
                    </span>
                  </div>
                  
                  {/* Images in this group */}
                  <div style={{ display: 'grid', gridTemplateColumns: `repeat(${imagesPerRow}, 1fr)`, gap: '3px' }}>
                    {(() => {
                      const imagesInGroup = (() => {
                        if (group.source.type === 'bat' && group.sourceUrl) {
                          return [...group.images].sort((a, b) => {
                            const pa = getBatListingPosition(a, group.sourceUrl!);
                            const pb = getBatListingPosition(b, group.sourceUrl!);
                            if (pa !== null && pb !== null && pa !== pb) return pa - pb;
                            if (pa !== null && pb === null) return -1;
                            if (pa === null && pb !== null) return 1;

                            const posA = (typeof a?.position === 'number' && Number.isFinite(a.position)) ? a.position : null;
                            const posB = (typeof b?.position === 'number' && Number.isFinite(b.position)) ? b.position : null;
                            if (posA !== null && posB !== null && posA !== posB) return posA - posB;
                            if (posA !== null && posB === null) return -1;
                            if (posA === null && posB !== null) return 1;

                            return String(a?.id || '').localeCompare(String(b?.id || ''));
                          });
                        }
                        return group.images;
                      })();

                      return imagesInGroup.map((image, imgIndex) => {
                      const isSelected = selectMode && selectedImages?.has(image.id);
                      const globalIndex = displayedImages.indexOf(image);
                      const source = getImageSource(image);
                      const isRecentUpload = recentUploadSet.has(String(image?.id || ''));
                      return (
                        <div
                          key={`${group.key}:${String(image.id || '')}`}
                          className="gallery-thumb"
                          style={{
                            cursor: 'pointer',
                            position: 'relative',
                            overflow: 'hidden',
                            aspectRatio: preserveAspectRatio ? undefined : '1 / 1',
                            outline: isRecentUpload ? '3px solid var(--warning)' : undefined,
                        outlineOffset: isRecentUpload ? '-3px' : undefined,
                            ...(preserveAspectRatio ? { height: 'auto' } : {})
                          }}
                          onClick={(e) => {
                            if (selectMode) {
                              handleImageSelect(image.id, e);
                            } else {
                              openLightbox(globalIndex);
                            }
                          }}
                        >
                          {/* Selection Checkbox */}
                          {selectMode && (
                            <div
                              style={{
                                position: 'absolute',
                                top: 'var(--space-1)',
                                left: 'var(--space-1)',
                                width: '24px',
                                height: '24px',
                                backgroundColor: isSelected ? 'var(--grey-900)' : 'var(--white)',
                                border: '2px solid var(--grey-900)',
                                display: 'flex',
                                alignItems: 'center',
                                justifyContent: 'center',
                                zIndex: 20,
                                cursor: 'pointer'
                              }}
                              onClick={(e) => handleImageSelect(image.id, e)}
                            >
                              {isSelected && (
                                <span style={{ color: 'var(--white)', fontWeight: 'bold', fontSize: '13px' }}>X</span>
                              )}
                            </div>
                          )}
                          
                          {/* Image Container */}
                          <div style={{ 
                            width: '100%', 
                            height: preserveAspectRatio ? 'auto' : '100%', 
                            overflow: 'hidden', 
                            backgroundColor: 'var(--grey-100)',
                            position: 'relative'
                          }}>
                            <SensitiveImageOverlay
                              imageId={image.id}
                              vehicleId={vehicleId}
                              imageUrl={getOptimalImageUrl(image,'medium')}
                              isSensitive={image.is_sensitive || false}
                              sensitiveType={image.sensitive_type}
                              objectFit={preserveAspectRatio ? 'contain' : 'cover'}
                            />
                          </div>

                          {/* Analysis badges removed — internal state, not user-facing */}

                          {/* Source Badge - Only show if not user (already grouped by source) */}
                          {source.type !== 'user' && !carsBidsMedia && (
                            <div style={{
                              position: 'absolute',
                              bottom: 'var(--space-1)',
                              left: 'var(--space-1)',
                              backgroundColor: source.color,
                              color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                              padding: '2px 6px',
                              fontSize: '9px',
                              fontWeight: 'bold',
                              fontFamily: 'Arial, sans-serif',
                              zIndex: 10,
                              cursor: 'help'
                            }}
                            title={`Source: ${source.label}`}
                            >
                              {source.label}
                            </div>
                          )}

                          {/* Tag Count Badge */}
                          {imageTagCounts[image.id] && (
                            <div style={{
                              position: 'absolute',
                              top: 'var(--space-1)',
                              right: 'var(--space-1)',
                              backgroundColor: 'var(--text)',
                              color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                              width: '18px',
                              height: '18px',
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              fontSize: '11px',
                              fontWeight: 'bold',
                              fontFamily: 'Arial, sans-serif',
                              zIndex: 10
                            }}>
                              {imageTagCounts[image.id]}
                            </div>
                          )}
                        </div>
                      );
                      });
                    })()}
                  </div>
                </div>
              ));
            }
            
            // Default: flat grid without headers
            return (
              <div style={{ display: 'grid', gridTemplateColumns: `repeat(${imagesPerRow}, 1fr)`, gap: '3px' }}>
                {displayedImages.map((image, index) => {
                  const isSelected = selectMode && selectedImages?.has(image.id);
                  const isRecentUpload = recentUploadSet.has(String(image?.id || ''));
                  return (
                    <div
                      key={image.id}
                      className="gallery-thumb"
                      style={{
                        cursor: 'pointer',
                        position: 'relative',
                        overflow: 'hidden',
                        aspectRatio: preserveAspectRatio ? undefined : '1 / 1',
                        outline: isRecentUpload ? '3px solid var(--warning)' : undefined,
                        outlineOffset: isRecentUpload ? '-3px' : undefined,
                        ...(preserveAspectRatio ? { height: 'auto' } : {})
                      }}
                      onClick={(e) => {
                        if (selectMode) {
                          handleImageSelect(image.id, e);
                        } else {
                          openLightbox(index);
                        }
                      }}
                    >
                      {/* Selection Checkbox */}
                      {selectMode && (
                        <div
                          style={{
                            position: 'absolute',
                            top: 'var(--space-1)',
                            left: 'var(--space-1)',
                            width: '24px',
                            height: '24px',
                            backgroundColor: isSelected ? 'var(--grey-900)' : 'var(--white)',
                            border: '2px solid var(--grey-900)',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            zIndex: 20,
                            cursor: 'pointer'
                          }}
                          onClick={(e) => handleImageSelect(image.id, e)}
                        >
                          {isSelected && (
                            <span style={{ color: 'var(--white)', fontWeight: 'bold', fontSize: '13px' }}>X</span>
                          )}
                        </div>
                      )}
                      
                      {/* Image Container */}
                      <div style={{ 
                        width: '100%', 
                        height: preserveAspectRatio ? 'auto' : '100%', 
                        overflow: 'hidden', 
                        backgroundColor: 'var(--grey-100)',
                        position: 'relative'
                      }}>
                        <SensitiveImageOverlay
                          imageId={image.id}
                          vehicleId={vehicleId}
                          imageUrl={getOptimalImageUrl(image,'medium')}
                          isSensitive={image.is_sensitive || false}
                          sensitiveType={image.sensitive_type}
                          objectFit={preserveAspectRatio ? 'contain' : 'cover'}
                        />
                      </div>

                      {/* Analysis badges removed — internal state, not user-facing */}

                      {/* Source Badge */}
                      {(() => {
                        const source = getImageSource(image);
                        if (source.type === 'user' || carsBidsMedia) return null;
                        return (
                          <div style={{
                            position: 'absolute',
                            bottom: 'var(--space-1)',
                            left: 'var(--space-1)',
                            backgroundColor: source.color,
                            color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                            padding: '2px 6px',
                            fontSize: '9px',
                            fontWeight: 'bold',
                            fontFamily: 'Arial, sans-serif',
                            zIndex: 10,
                            cursor: 'help'
                          }}
                          title={`Source: ${source.label}`}
                          >
                            {source.label}
                          </div>
                        );
                      })()}

                      {/* Tag Count Badge */}
                      {imageTagCounts[image.id] && (
                        <div style={{
                          position: 'absolute',
                          top: 'var(--space-1)',
                          right: 'var(--space-1)',
                          backgroundColor: 'var(--text)',
                          color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                          width: '18px',
                          height: '18px',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          fontSize: '11px',
                          fontWeight: 'bold',
                          fontFamily: 'Arial, sans-serif',
                          zIndex: 10
                        }}>
                          {imageTagCounts[image.id]}
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>
            );
          })()}
        </div>
      )}
      
      {/* Legacy grid rendering (disabled, kept for reference) */}
      {viewMode === 'grid' && showImages && false && (
        <div style={{ display: 'grid', gridTemplateColumns: `repeat(${imagesPerRow}, 1fr)`, gap: '3px' }}>
          {displayedImages.map((image, index) => {
            const isSelected = selectMode && selectedImages?.has(image.id);
            return (
            <div
              key={image.id}
              style={{ 
                cursor: 'pointer', 
                position: 'relative', 
                overflow: 'hidden', 
                backgroundColor: 'var(--grey-100)',
                aspectRatio: preserveAspectRatio ? undefined : '1 / 1',
                border: 'none',
                ...(preserveAspectRatio ? { height: 'auto' } : {})
              }}
              onClick={(e) => {
                if (selectMode) {
                  handleImageSelect(image.id, e);
                } else {
                  openLightbox(index);
                }
              }}
            >
              {/* NEW: Selection Checkbox (top-left when in select mode) */}
              {selectMode && (
                <div
                  style={{
                    position: 'absolute',
                    top: 'var(--space-1)',
                    left: 'var(--space-1)',
                    width: '24px',
                    height: '24px',
                    backgroundColor: isSelected ? 'var(--grey-900)' : 'var(--white)',
                    border: '2px solid var(--grey-900)',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    zIndex: 20,
                    cursor: 'pointer'
                  }}
                  onClick={(e) => handleImageSelect(image.id, e)}
                >
                  {isSelected && (
                    <span style={{ color: 'var(--white)', fontWeight: 'bold', fontSize: '13px' }}>X</span>
                  )}
                </div>
              )}
              
              {/* Image Container with Sensitive Content Protection */}
              <div style={{ 
                width: '100%', 
                height: preserveAspectRatio ? 'auto' : '100%', 
                overflow: 'hidden', 
                backgroundColor: 'var(--grey-100)',
                position: 'relative'
              }}>
                <SensitiveImageOverlay
                  imageId={image.id}
                  vehicleId={vehicleId}
                  imageUrl={getOptimalImageUrl(image,'medium')}
                  isSensitive={image.is_sensitive || false}
                  sensitiveType={image.sensitive_type}
                  objectFit={preserveAspectRatio ? 'contain' : 'cover'}
                />
              </div>

              {/* Analysis badges removed — internal state, not user-facing */}

              {/* Source Badge - Bottom left - Round stamp for validation */}
              {(() => {
                const source = getImageSource(image);
                // Only show badge if not a user upload (to reduce clutter)
                if (source.type === 'user' || carsBidsMedia) return null;
                return (
                  <div 
                    style={{
                      position: 'absolute',
                      bottom: '4px',
                      left: '4px',
                      width: '24px',
                      height: '24px', backgroundColor: 'var(--overlay)',
                      border: `2px solid ${source.color}`,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      overflow: 'hidden',
                      zIndex: 10,
                      cursor: 'help'}}
                    title={`Verified by: ${source.label}`}
                  >
                    {source.logoUrl ? (
                      <img 
                        src={source.logoUrl} 
                        alt={source.label}
                        style={{ 
                          width: '16px', 
                          height: '16px', 
                          objectFit: 'contain',
                          filter: 'brightness(1.1)'
                        }}
                        onError={(e) => { 
                          (e.target as HTMLImageElement).style.display = 'none';
                          (e.target as HTMLImageElement).parentElement!.innerHTML = `<span style="font-size: 8px; font-weight: 700; color: ${source.color}">${source.label[0]}</span>`;
                        }}
                      />
                    ) : (
                      <span style={{ 
                        fontSize: '9px', 
                        fontWeight: 700, 
                        color: source.color,
                        textTransform: 'uppercase'
                      }}>
                        {source.label[0]}
                      </span>
                    )}
                  </div>
                );
              })()}

              {/* Tag Count Badge */}
              {imageTagCounts[image.id] && (
                <div style={{
                  position: 'absolute',
                  top: 'var(--space-1)',
                  right: 'var(--space-1)',
                  backgroundColor: 'var(--text)',
                  color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                  width: '18px',
                  height: '18px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  fontSize: '11px',
                  fontWeight: 'bold',
                  fontFamily: 'Arial, sans-serif',
                  zIndex: 10
                }}>
                  {imageTagCounts[image.id]}
                </div>
              )}

              {/* NEW: Set Count Badge (top-right, below tag count) */}
              {showSetCount && imageSetCounts[image.id] && (
                <div style={{
                  position: 'absolute',
                  top: imageTagCounts[image.id] ? '28px' : 'var(--space-1)',
                  right: 'var(--space-1)',
                  backgroundColor: 'var(--accent)',
                  color: 'var(--surface-elevated)', border: '1px solid var(--surface-elevated)',
                  padding: '2px 6px',
                  fontSize: '9px',
                  fontWeight: 'bold',
                  fontFamily: 'Arial, sans-serif',
                  zIndex: 10
                }}>
                  {imageSetCounts[image.id]} SETS
                </div>
              )}

              {/* NEW: Priority Badge (bottom-right corner) */}
              {showPriority && image.manual_priority > 0 && (
                <div style={{
                  position: 'absolute',
                  bottom: 'var(--space-1)',
                  right: 'var(--space-1)',
                  backgroundColor: image.manual_priority >= 90 ? 'var(--warning)' : image.manual_priority >= 70 ? 'var(--border)' : 'var(--warning)',
                  color: 'var(--text)', border: '2px solid var(--surface-elevated)',
                  padding: '2px 6px',
                  fontSize: '9px',
                  fontWeight: 'bold',
                  fontFamily: 'Arial, sans-serif',
                  zIndex: 10
                }}>
                  {image.manual_priority}
                </div>
              )}

              {/* Image Info Overlay */}
              <div style={{ position: 'absolute', bottom: 0, left: 0, right: 0, background: 'color-mix(in srgb, var(--text) 70%, transparent)', padding: 'var(--space-2)' }}>
                {image.is_primary && (
                  <div className="button button-small" style={{ fontSize: '8px', padding: '2px 6px', marginBottom: 'var(--space-1)', backgroundColor: 'var(--grey-600)', color: 'var(--white)' }}>
                    PRIMARY
                  </div>
                )}
                {image.caption && (
                  <p className="text" style={{ color: 'var(--white)', fontSize: '9px', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{image.caption}</p>
                )}
                <p className="text" style={{ color: 'color-mix(in srgb, var(--bg) 85%, transparent)', fontSize: '8px', marginTop: '2px' }}>
                  {getDisplayDate(image)}
                  {imageTagCounts[image.id] && ` • ${imageTagCounts[image.id]} tags`}
                  {showSetCount && imageSetCounts[image.id] && ` • ${imageSetCounts[image.id]} sets`}
                  {(() => {
                    const metadata = image.ai_scan_metadata;
                    const hasAnalysis = metadata && (
                      metadata.appraiser?.primary_label ||
                      metadata.tier_1_analysis ||
                      metadata.appraiser ||
                      image.ai_last_scanned
                    );
                    return hasAnalysis ? ' • Analyzed' : '';
                  })()}
                </p>
              </div>
            </div>
            );
          })}
        </div>
      )}

      {/* Full View - Single column, full width images */}
      {viewMode === 'masonry' && showImages && (
        <div>
          {displayedImages.map((image, index) => (
            <div
              key={image.id}
              style={{ 
                cursor: 'pointer', 
                position: 'relative', 
                overflow: 'hidden', 
                backgroundColor: 'var(--grey-100)',
                outline: recentUploadSet.has(String(image?.id || '')) ? '3px solid var(--warning)' : undefined,
                outlineOffset: recentUploadSet.has(String(image?.id || '')) ? '-3px' : undefined,
                width: '100%'
              }}
              onClick={() => openLightbox(index)}
            >
              <img
                src={getOptimalImageUrl(image, 'large')}
                alt={image.caption || 'Vehicle image'}
                style={{ width: '100%', height: 'auto', display: 'block' }}
                loading="lazy"
              />

              {/* Analysis badges removed — internal state, not user-facing */}

              {/* Source Badge - Round stamp for validation (masonry view) */}
              {(() => {
                const source = getImageSource(image);
                if (source.type === 'user' || carsBidsMedia) return null;
                return (
                  <div 
                    style={{
                      position: 'absolute',
                      bottom: '50px',
                      left: '8px',
                      width: '28px',
                      height: '28px', backgroundColor: 'var(--overlay)',
                      border: `2px solid ${source.color}`,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      overflow: 'hidden',
                      zIndex: 10,
                      cursor: 'help'}}
                    title={`Verified by: ${source.label}`}
                  >
                    {source.logoUrl ? (
                      <img 
                        src={source.logoUrl} 
                        alt={source.label}
                        style={{ width: '18px', height: '18px', objectFit: 'contain', filter: 'brightness(1.1)' }}
                        onError={(e) => { 
                          (e.target as HTMLImageElement).style.display = 'none';
                          (e.target as HTMLImageElement).parentElement!.innerHTML = `<span style="font-size: 10px; font-weight: 700; color: ${source.color}">${source.label[0]}</span>`;
                        }}
                      />
                    ) : (
                      <span style={{ fontSize: '10px', fontWeight: 700, color: source.color, textTransform: 'uppercase' }}>
                        {source.label[0]}
                      </span>
                    )}
                  </div>
                );
              })()}

              {/* Image Info Overlay */}
              <div style={{ position: 'absolute', bottom: 0, left: 0, right: 0, background: 'color-mix(in srgb, var(--text) 70%, transparent)', padding: 'var(--space-2)' }}>
                {image.is_primary && (
                  <div className="button button-small" style={{ fontSize: '8px', padding: '2px 6px', marginBottom: 'var(--space-1)', backgroundColor: 'var(--grey-600)', color: 'var(--white)' }}>
                    PRIMARY
                  </div>
                )}
                {image.caption && (
                  <p className="text" style={{ color: 'var(--white)', fontSize: '9px', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{image.caption}</p>
                )}
                <p className="text" style={{ color: 'color-mix(in srgb, var(--bg) 85%, transparent)', fontSize: '8px', marginTop: '2px' }}>
                  {getDisplayDate(image)}
                  {(() => {
                    const metadata = image.ai_scan_metadata;
                    const hasAnalysis = metadata && (
                      metadata.appraiser?.primary_label ||
                      metadata.tier_1_analysis ||
                      metadata.appraiser ||
                      image.ai_last_scanned
                    );
                    return hasAnalysis ? ' • Analyzed' : '';
                  })()}
                </p>
              </div>
            </div>
          ))}
        </div>
      )}

      {/* Info View - Compact list with image left, info right, zero spacing */}
      {viewMode === 'list' && showImages && (
        <div>
          {displayedImages.map((image, index) => (
            <div
              key={image.id}
              style={{ 
                display: 'flex', 
                gap: 'var(--space-2)', 
                padding: 'var(--space-2)', 
                cursor: 'pointer', 
                borderBottom: '1px solid var(--border)', 
                backgroundColor: 'var(--white)',
                margin: 0
              }}
              onClick={() => openLightbox(index)}
            >
              {/* Thumbnail with Source Badge */}
              <div style={{ flexShrink: 0, width: '100px', height: '100px', overflow: 'hidden', backgroundColor: 'var(--grey-100)', position: 'relative' }}>
                <img
                  src={getOptimalImageUrl(image, 'thumbnail')}
                  alt={image.caption || 'Vehicle image'}
                  style={{
                    width: '100%',
                    height: '100%',
                    objectFit: 'cover',
                    imageOrientation: 'from-image'
                  }}
                  loading="lazy"
                />
                {/* Source Badge - Round stamp (list view) */}
                {(() => {
                  const source = getImageSource(image);
                  if (source.type === 'user' || carsBidsMedia) return null;
                  return (
                    <div 
                      style={{
                        position: 'absolute',
                        bottom: '4px',
                        left: '4px',
                        width: '20px',
                        height: '20px', backgroundColor: 'var(--overlay)',
                        border: `2px solid ${source.color}`,
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        overflow: 'hidden',
                        zIndex: 10,
                        cursor: 'help'}}
                      title={`Verified by: ${source.label}`}
                    >
                      {source.logoUrl ? (
                        <img 
                          src={source.logoUrl} 
                          alt={source.label}
                          style={{ width: '14px', height: '14px', objectFit: 'contain', filter: 'brightness(1.1)' }}
                          onError={(e) => { 
                            (e.target as HTMLImageElement).style.display = 'none';
                          }}
                        />
                      ) : (
                        <span style={{ fontSize: '8px', fontWeight: 700, color: source.color }}>
                          {source.label[0]}
                        </span>
                      )}
                    </div>
                  );
                })()}
              </div>

              {/* Info - Evidence-oriented summary instead of raw field dump */}
              <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', justifyContent: 'center', gap: '2px' }}>
                <div style={{ fontSize: '11px', fontWeight: 'bold', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {image.is_primary && <span style={{ backgroundColor: 'var(--grey-900)', color: 'var(--white)', padding: '1px 4px', marginRight: '4px', fontSize: '8px' }}>PRIMARY</span>}
                  {getInfoTitle(image)}
                </div>
                {(image as any).__external ? (
                  <>
                    <div style={{ fontSize: '9px', color: 'var(--text-muted)' }}>
                      {index + 1} of {displayedImages.length} · Not imported — no metadata yet
                    </div>
                    <div style={{ fontSize: '8px', color: 'var(--text-muted)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }} title={image.image_url}>
                      URL: {truncateUrl(image.image_url)}
                      {fallbackSourceUrl && ` · Source: ${truncateUrl(fallbackSourceUrl, 40)}`}
                    </div>
                  </>
                ) : (
                  <>
                    {(() => {
                      const capturedDate = formatInfoDate(image.taken_at);
                      const importedDate = formatInfoDate(image.created_at);
                      const captureTimeOfDay = getTimeOfDayLabel(image.taken_at || image.created_at);
                      const importedSourceDomain = getImportedSourceDomain(image);
                      const contributor = importedSourceDomain
                        ? `Imported from ${importedSourceDomain}`
                        : (image.user_id ? `Added by ${uploaderOrgNames[image.user_id] || imageUploaderNames[image.user_id] || 'user'}` : '');
                      const headerParts = [
                        capturedDate && `Captured ${capturedDate}`,
                        captureTimeOfDay,
                        importedDate && importedDate !== capturedDate && `Imported ${importedDate}`,
                        contributor,
                      ].filter(Boolean);
                      const classificationParts = [
                        image.angle && `View: ${humanizeMetadataToken(image.angle)}`,
                        image.vehicle_zone && `Zone: ${humanizeMetadataToken(image.vehicle_zone)}`,
                        image.category && `Category: ${humanizeMetadataToken(image.category)}`,
                        image.image_medium && image.image_medium !== 'photograph' && `Medium: ${humanizeMetadataToken(image.image_medium)}`,
                      ].filter(Boolean);
                      const analysisParts = [
                        typeof image.photo_quality_score === 'number' && `Quality ${image.photo_quality_score.toFixed(1)}`,
                        typeof image.condition_score === 'number' && `Condition ${image.condition_score.toFixed(1)}`,
                        summarizeDamageFlags(image.damage_flags),
                      ].filter(Boolean);
                      const provenanceParts = [
                        getCameraText(image.exif_data),
                        getLocationText(image.exif_data),
                        typeof imageViewCounts[image.id] === 'number' && imageViewCounts[image.id] > 0 && `${imageViewCounts[image.id]} views`,
                        typeof imageCommentCounts[image.id] === 'number' && imageCommentCounts[image.id] > 0 && `${imageCommentCounts[image.id]} comments`,
                      ].filter(Boolean);

                      return (
                        <>
                          {headerParts.length > 0 && (
                            <div style={{ fontSize: '9px', color: 'var(--text-muted)' }}>
                              {headerParts.join(' · ')}
                            </div>
                          )}
                          {classificationParts.length > 0 && (
                            <div style={{ fontSize: '8px', color: 'var(--text-muted)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                              {classificationParts.join(' · ')}
                            </div>
                          )}
                          {analysisParts.length > 0 && (
                            <div style={{ fontSize: '8px', color: 'var(--text-muted)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                              {analysisParts.join(' · ')}
                            </div>
                          )}
                          {provenanceParts.length > 0 && (
                            <div style={{ fontSize: '8px', color: 'var(--text-muted)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                              {provenanceParts.join(' · ')}
                            </div>
                          )}
                        </>
                      );
                    })()}
                  </>
                )}
              </div>
            </div>
          ))}
        </div>
      )}

      {/* Sessions View — auto-detected sessions with type badges and narratives */}
      {viewMode === 'bundles' && (
        <div style={{ padding: '8px 0' }}>
          {sessionsLoading && (
            <div style={{ padding: '24px', textAlign: 'center', color: 'var(--text-muted)', fontSize: '12px' }}>
              Loading sessions…
            </div>
          )}
          {!sessionsLoading && sessions.length === 0 && bundles.length === 0 && (
            <div style={{ padding: '24px', textAlign: 'center', color: 'var(--text-muted)', fontSize: '12px' }}>
              No sessions detected. Run session detection to group images into photo sessions.
            </div>
          )}

          {/* Auto-detected sessions (from get_vehicle_sessions), sorted chronologically */}
          {[...scopedSessions].sort((a, b) => {
            const ta = a.session_start ? new Date(a.session_start).getTime() : 0;
            const tb = b.session_start ? new Date(b.session_start).getTime() : 0;
            return tb - ta;
          }).map(session => {
            const sid = session.session_id;
            const isCollapsed = sessionCollapsed[sid] ?? false;
            const sessionDayKey = String(session?.session_start || '').slice(0, 10);
            const receiptCount = receiptCountsByDate[sessionDayKey] || 0;
            const dateLabel = session.session_start
              ? new Date(session.session_start).toLocaleDateString('en-US', {
                  weekday: 'short', month: 'short', day: 'numeric', year: 'numeric',
                })
              : 'Unknown date';
            const durationMin = session.duration_minutes ? Math.round(Number(session.duration_minutes)) : null;
            const categoryColors: Record<string, string> = {
              inspection: 'var(--gulf-blue)',
              restoration: 'var(--martini-red)',
              documentation: 'var(--text-secondary)',
              lifestyle: 'var(--brg)',
            };
            const badgeColor = categoryColors[session.session_type_category] || 'var(--text-secondary)';

            return (
              <div key={sid} style={{ borderBottom: '1px solid var(--border)' }}>
                {/* Session header — text only, no cover images */}
                <div
                  className="session-header"
                  style={{ display: 'flex', alignItems: 'center', gap: '10px', padding: '10px 12px', cursor: 'pointer', position: 'relative' }}
                  onClick={() => setSessionCollapsed(prev => ({ ...prev, [sid]: !isCollapsed }))}
                  title={session.narrative || `${session.session_type_label || 'Session'}: ${session.image_count} photos`}
                >
                  {/* Session info — no cover image */}
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '6px', marginBottom: '2px' }}>
                      <span style={{
                        display: 'inline-block', fontSize: '8px', fontWeight: 700,
                        textTransform: 'uppercase', letterSpacing: '0.08em',
                        padding: '1px 5px', color: 'var(--surface-elevated)',
                        backgroundColor: badgeColor,
                      }}>
                        {session.session_type_label || 'UNCLASSIFIED'}
                      </span>
                      <span style={{ fontSize: '12px', fontWeight: 500, color: 'var(--text-primary)' }}>
                        {dateLabel}
                      </span>
                      <span style={{ fontSize: '10px', fontFamily: "'Courier New', monospace", color: 'var(--text-muted)' }}>
                        {galleryFilter ? `${session.image_ids.length} matching photos` : `${session.image_count} photos`}
                        {durationMin != null && durationMin > 0 ? ` · ${durationMin < 60 ? `${durationMin}m` : `${Math.round(durationMin / 60)}h`}` : ''}
                        {receiptCount > 0 ? ` · ${receiptCount} receipt${receiptCount === 1 ? '' : 's'}` : ''}
                      </span>
                    </div>
                  </div>
                  <span style={{ fontSize: '10px', color: 'var(--text-muted)', flexShrink: 0 }}>{isCollapsed ? '▶' : '▼'}</span>
                </div>
                {/* Expanded: show ALL session images in grid (no limit) */}
                {!isCollapsed && (
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(80px, 1fr))', gap: '2px', padding: '2px 12px 12px' }}>
                    {(session.image_ids || []).map((imgId: string) => {
                      const img = allImagesById.get(imgId);
                      if (!img) return null;
                      return (
                        <img
                          key={imgId}
                          src={getOptimalImageUrl(img, 'thumbnail')}
                          style={{ width: '100%', aspectRatio: '1', objectFit: 'cover', cursor: 'pointer' }}
                          onClick={() => openLightboxById(String(imgId))}
                          loading="lazy"
                        />
                      );
                    })}
                  </div>
                )}
              </div>
            );
          })}

          {/* Legacy bundles fallback (when no auto-sessions detected) */}
          {sessions.length === 0 && scopedBundles.map(bundle => {
            const dateStr = String(bundle.bundle_date);
            const isCollapsed = bundleCollapsed[dateStr] ?? false;
            const previewImages = (bundle.image_ids || [])
              .map((imgId: string) => allImagesById.get(imgId))
              .filter(Boolean)
              .slice(0, 3);
            const dateLabel = new Date(dateStr + 'T12:00:00Z').toLocaleDateString('en-US', {
              weekday: 'short', month: 'short', day: 'numeric', year: 'numeric',
            });
            const durationMin = bundle.duration_minutes ? Math.round(Number(bundle.duration_minutes)) : null;
            const showDuration = Boolean(
              durationMin &&
              !(bundle.device_fingerprint === UNKNOWN_DEVICE_FINGERPRINT && durationMin >= 180)
            );
            const receiptCount = receiptCountsByDate[dateStr] || 0;
            return (
              <div key={dateStr} style={{ borderBottom: '1px solid var(--border)' }}>
                <div
                  style={{ display: 'flex', alignItems: 'center', gap: '12px', padding: '10px 12px', cursor: 'pointer', background: 'var(--white)' }}
                  onClick={() => setBundleCollapsed(prev => ({ ...prev, [dateStr]: !isCollapsed }))}
                >
                  <div style={{ display: 'flex', gap: '3px', flexShrink: 0 }}>
                    {previewImages.map((img: any, i: number) => (
                      <img key={`${img.id}_${i}`} src={getOptimalImageUrl(img, 'thumbnail')} style={{ width: '40px', height: '40px', objectFit: 'cover', background: 'var(--grey-100)' }} />
                    ))}
                    {previewImages.length === 0 && <div style={{ width: '40px', height: '40px', background: 'var(--grey-100)' }} />}
                  </div>
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <p style={{ margin: 0, fontSize: '13px', fontWeight: 500, color: 'var(--text-primary)' }}>{dateLabel}</p>
                    <p style={{ margin: '2px 0 0', fontSize: '11px', color: 'var(--text-muted)' }}>
                      {galleryFilter ? `${bundle.image_ids.length} matching photos` : `${bundle.image_count} photos`}
                      {showDuration ? ` · ${durationMin! < 60 ? `${durationMin}m` : `${Math.round(durationMin! / 60)}h`} session` : ''}
                      {receiptCount > 0 ? ` · ${receiptCount} receipt${receiptCount === 1 ? '' : 's'}` : ''}
                    </p>
                  </div>
                  <span style={{ fontSize: '10px', color: 'var(--text-muted)', flexShrink: 0 }}>{isCollapsed ? '▶' : '▼'}</span>
                </div>
                {!isCollapsed && (
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(80px, 1fr))', gap: '2px', padding: '2px 12px 12px' }}>
                    {(bundle.image_ids || []).slice(0, 40).map((imgId: string) => {
                      const img = allImagesById.get(imgId);
                      if (!img) return null;
                      return (
                        <img key={imgId} src={getOptimalImageUrl(img, 'thumbnail')}
                          style={{ width: '100%', aspectRatio: '1', objectFit: 'cover', cursor: 'pointer' }}
                          onClick={() => openLightboxById(String(imgId))}
                          loading="lazy" />
                      );
                    })}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}

      {/* One sentinel after every gallery view, including FULL and INFO. */}
      {showImages && viewMode !== 'zones' && displayedImages.length < galleryFilteredImages.length && (
        <div className="card-body" style={{ textAlign: 'center', padding: 'var(--space-2)' }}>
          {loadingMore && (
            <div style={{ padding: 'var(--space-2)', color: 'var(--text-muted)', fontSize: '11px' }}>
              Loading more images...
            </div>
          )}
          <div ref={sentinelRef} data-gallery-load-more="true" style={{ height: '1px' }} />
        </div>
      )}

      {/* Image Lightbox - Using proper ImageLightbox component with tags */}
      {lightboxOpen && currentImage && (
        <ImageLightbox
          imageUrl={getOptimalImageUrl(currentImage, 'full')}
          imageId={lightboxImageId}
          vehicleId={vehicleId}
          isOpen={lightboxOpen}
          onClose={() => setLightboxOpen(false)}
          onNext={lightboxImages.length > 1 ? nextImage : undefined}
          onPrev={lightboxImages.length > 1 ? previousImage : undefined}
          canEdit={canCreateTags && !usingFallback}
          title={`${currentImageIndex + 1} of ${lightboxImages.length}`}
          description={getDisplayDate(currentImage)}
          imageDisplayName={getImageDisplayName(currentImage)}
          imageRecord={currentImage}
        />
      )}

      {/* Onboarding Modal for non-logged-in users */}
      <OnboardingSlideshow
        isOpen={showOnboardingModal}
        onClose={() => setShowOnboardingModal(false)}
      />
    </div>
  );
};

export default ImageGallery;
