import React, { useState, useCallback, useRef } from 'react';
import { CollapsibleWidget } from '../../components/ui/CollapsibleWidget';
import { useVehicleProfile } from './VehicleProfileContext';
import type { ProfileRead } from './profileDocument';
import { classifiedAsk } from './relistedResult';
import { isAuctionPresentation } from './buildAuctionPulse';
import type { GalleryReadCount } from '../../components/images/ImageGallery';
import type { GalleryAnalysisRead } from '../../components/images/ImageGallery';
import { useAuthContext } from '../../contexts/AuthContext';
import { PrintRecordButton } from './documentMode';

// Lazy-load heavy components
const ProfileReceiptRecords = React.lazy(() => import('./FinancialReceiptRecords').then(module => ({ default: module.ProfileReceiptRecords })));
const LaborAppraisal = React.lazy(() => import('./LaborAppraisal').then(module => ({ default: module.LaborAppraisal })));
const WorkMemorySection = React.lazy(() => import('./WorkMemorySection'));
const VehicleDossierPanel = React.lazy(() => import('./VehicleDossierPanel'));
const VehicleLedgerDocumentsCard = React.lazy(() => import('../../components/vehicle/VehicleLedgerDocumentsCard').then(m => ({ default: m.VehicleLedgerDocumentsCard })));
// Deal Jacket Forensics removed — no pipeline exists yet, re-add when data available
// WiringQueryContextBar removed — wiring canvas replaced with data view
const PartsQuoteGenerator = React.lazy(() => import('../../components/PartsQuoteGenerator').then(m => ({ default: m.PartsQuoteGenerator })));
const InvestmentLedger = React.lazy(() => import('./InvestmentLedger'));
const ContributorIntakeCard = React.lazy(() => import('./ContributorIntakeCard'));
const BuildLedger = React.lazy(() => import('./BuildLedger'));
const AgentChat = React.lazy(() => import('../../components/agent/AgentChat'));
const WorthEngineCard = React.lazy(() => import('./WorthEngineCard'));
const PhotoAuthenticationCard = React.lazy(() => import('./PhotoAuthenticationCard'));
const VehicleFindingsCard = React.lazy(() => import('./VehicleFindingsCard'));
const VehicleWorkCard = React.lazy(() => import('../jobs/VehicleWorkCard'));
const InspectionCallout = React.lazy(() => import('../jobs/InspectionCallout'));
const BuyerQuestionPreview = React.lazy(() => import('../../components/vehicle/BuyerQuestionPreview'));
const ExternalListingCard = React.lazy(() => import('../../components/vehicle/ExternalListingCard'));
const VehicleReferenceLibrary = React.lazy(() => import('../../components/vehicle/VehicleReferenceLibrary'));
const VehicleDescriptionCard = React.lazy(() => import('../../components/vehicle/VehicleDescriptionCard'));
const VehicleCommentsCard = React.lazy(() => import('../../components/vehicle/VehicleCommentsCard').then(m => ({ default: m.VehicleCommentsCard })));
const BundleReviewQueue = React.lazy(() => import('../../components/images/BundleReviewQueue'));
const ImageGallery = React.lazy(() => import('../../components/images/ImageGallery'));
const VehicleVideoSection = React.lazy(() => import('../../components/vehicle/VehicleVideoSection'));
const AnalysisSignalsSection = React.lazy(() => import('./AnalysisSignalsSection'));
const VehicleIntelligencePanel = React.lazy(() => import('./VehicleIntelligencePanel'));
const VehicleScoresWidget = React.lazy(() => import('./VehicleScoresWidget'));
const AuctionReadinessPanel = React.lazy(() => import('./AuctionReadinessPanel'));
const ChannelSwitchboardCard = React.lazy(() => import('./ChannelSwitchboardCard'));
const VenueSkinPreviewCard = React.lazy(() => import('./VenueSkinPreviewCard'));
const ColumnDivider = React.lazy(() => import('./ColumnDivider'));
const VehicleWorkingConcepts = React.lazy(() => import('./VehicleWorkingConcepts'));
const BuildManifestPanel = React.lazy(() => import('./BuildManifestPanel'));
const VehicleListingDetailsCard = React.lazy(() => import('../../components/vehicle/VehicleListingDetailsCard'));
const ObservationTimeline = React.lazy(() => import('./ObservationTimeline'));
const VehicleAgentChat = React.lazy(() => import('./VehicleAgentChat'));
const InventoryWidgetLink = React.lazy(() => import('./InventoryWidgetLink'));
const WiringWidgetLink = React.lazy(() => import('./WiringWidgetLink'));
// BuildLog removed — work sessions now surface via BarcodeTimeline Day Card popups


export type GalleryViewMode = 'ZONES' | 'GRID' | 'FULL' | 'INFO' | 'SESSIONS' | 'CATEGORY' | 'CHRONO' | 'SOURCE';

// Streamlined image gallery — no wrapper chrome
const ProfileGallery: React.FC<{
  vehicleId: string;
  vehicleImages: string[];
  fallbackListingImageUrls: string[];
  leadImageUrl?: string | null;
  vehicle: any;
  onImagesUpdated: () => void;
  galleryView?: GalleryViewMode;
  galleryFilter?: import('./VehicleProfileContext').GalleryFilter | null;
  onReadCount?: (read: GalleryReadCount) => void;
  onAnalysisRead?: (read: GalleryAnalysisRead) => void;
  viewerKey: string;
}> = ({ vehicleId, vehicleImages, fallbackListingImageUrls, leadImageUrl, vehicle, onImagesUpdated, galleryView = 'GRID', galleryFilter, onReadCount, onAnalysisRead, viewerKey }) => {
  // Build fallback chain: context images → listing images → hero URL → primary_image_url
  let fallback = vehicleImages.length > 0 ? vehicleImages : fallbackListingImageUrls;
  if (fallback.length === 0 && leadImageUrl) {
    fallback = [leadImageUrl];
  }
  if (fallback.length === 0 && vehicle?.primary_image_url) {
    fallback = [vehicle.primary_image_url];
  }
  return (
  <React.Suspense fallback={null}>
    <ImageGallery
      key={vehicleId}
      vehicleId={vehicleId}
      showUpload={false}
      fallbackImageUrls={fallback}
      fallbackLabel="Listing"
      fallbackSourceUrl={vehicle?.discovery_url || vehicle?.bat_auction_url || vehicle?.listing_url || undefined}
      onImagesUpdated={onImagesUpdated}
      galleryView={galleryView}
      galleryFilter={galleryFilter}
      onReadCount={onReadCount}
      onAnalysisRead={onAnalysisRead}
      viewerKey={viewerKey}
    />
  </React.Suspense>
  );
};

// WorkspaceTabBar was removed — all sections render flat in left column.
// Keep the type alias so WorkspaceContentProps still compiles.
export type WorkspaceTabId = 'evidence' | 'gallery' | 'owner';

/** Props that can't come from context (callbacks into VehicleProfile modals, non-context data). */
export interface WorkspaceContentProps {
  profileRead?: ProfileRead | null;
  referenceLibraryRefreshKey: number;
  onAddEventClick: () => void;
  onDataPointClick: (event: React.MouseEvent, dataType: string, dataValue: string, label: string) => void;
  onEditClick: () => void;
  onOpenVINProofImages?: () => void;
  onUpdatePrivacy: () => void;
  onSetReferenceLibraryRefreshKey: (fn: (v: number) => number) => void;
}

const DEFAULT_LEFT_PCT = 38;

/** The Images heading's count. Filtered, it says so: "3 of 468 · filtered to 455 V8". */
export function galleryCount(read: { shown: number; partial: boolean; failed?: boolean } | null,
  filter: import('./VehicleProfileContext').GalleryFilter | null, total: { shown: number; partial: boolean } | null): string {
  if (!read) return 'Reading…';
  if (read.failed) return 'Unavailable';
  const base = `${read.shown}${read.partial ? ' loaded matches' : ''}`;
  if (!filter) return base;
  const name = filter.label || filter.field?.replace(/_/g, ' ') || filter.zone || filter.category || filter.tag || 'a filter';
  return `${total ? `${base} of ${total.shown}${total.partial ? '+' : ''}` : base} · filtered to ${name}`;
}

const WorkspaceContent: React.FC<WorkspaceContentProps> = ({
  profileRead,
  referenceLibraryRefreshKey,
  onAddEventClick,
  onDataPointClick,
  onEditClick,
  onOpenVINProofImages,
  onUpdatePrivacy,
  onSetReferenceLibraryRefreshKey,
}) => {
  // All data comes from context — no more prop drilling
  const {
    vehicle,
    auctionPulse,
    session,
    permissions,
    isRowOwner,
    isVerifiedOwner,
    hasContributorAccess,
    canEdit,
    vehicleImages,
    fallbackListingImageUrls,
    leadImageUrl,
    observationCount,
    isPublic,
    galleryFilter,
    setGalleryFilter,
    reloadVehicle,
    reloadImages,
    reloadTimeline,
    setIsPublic,
  } = useVehicleProfile();
  const [galleryCols, setGalleryCols] = useState(3);
  const [leftPct, setLeftPct] = useState(DEFAULT_LEFT_PCT);
  const [galleryView, setGalleryView] = useState<GalleryViewMode>('GRID');
  const [galleryRead, setGalleryRead] = useState<(GalleryReadCount & { viewerKey: string }) | null>(null);
  const [analysisRead, setAnalysisRead] = useState<GalleryAnalysisRead | null>(null);
  const [galleryRetry, setGalleryRetry] = useState(0);
  const { user: viewer, loading: viewerLoading } = useAuthContext();
  const conceptAccountId = viewer?.is_anonymous ? undefined : viewer?.id;
  const viewerKey = viewerLoading ? 'resolving' : viewer?.id ?? 'anonymous';
  const recordGalleryRead = useCallback((read: GalleryReadCount) => setGalleryRead({ ...read, viewerKey }), [viewerKey]);
  const selectAnalysisImages = useCallback((imageIds: string[], label: string) => {
    setGalleryFilter({ imageIds, label });
    setGalleryView('GRID');
    document.getElementById('vehicle-gallery-heading')?.scrollIntoView({ block: 'start' });
  }, [setGalleryFilter]);
  // The full count is the last unfiltered read; a filtered read says "N of total · filtered to X" at the grid itself.
  const readNow = galleryRead && galleryRead.vehicleId === vehicle?.id && galleryRead.viewerKey === viewerKey && galleryRead.filterKey === JSON.stringify(galleryFilter || null) ? galleryRead : null;
  const unfilteredTotal = useRef<{ vehicleId: string; shown: number; partial: boolean } | null>(null);
  if (readNow && !galleryFilter && !readNow.failed) unfilteredTotal.current = { vehicleId: readNow.vehicleId, shown: readNow.shown, partial: readNow.partial };
  const galleryCountText = galleryCount(readNow, galleryFilter, unfilteredTotal.current?.vehicleId === vehicle?.id ? unfilteredTotal.current : null);
  const handleResize = useCallback((pct: number) => setLeftPct(pct), []);
  const handleReset = useCallback(() => setLeftPct(DEFAULT_LEFT_PCT), []);

  if (!vehicle) return null;

  // Share the header's validated ad and read clock. While it loads, don't
  // flash an unversioned summary above the current seller report.
  const offer = isAuctionPresentation(auctionPulse) ? null : classifiedAsk(profileRead, vehicle);
  const waitingForAd = profileRead === undefined && /^https:\/\/(?:www\.)?craigslist\.org\//i.test(vehicle.listing_url ?? '');

  const importMeta = (vehicle as any)?.import_metadata || {};
  const evidenceUrls = Array.isArray(importMeta.evidence_urls) ? importMeta.evidence_urls : [];
  const rawSources = [
    importMeta.listing_url,
    (vehicle as any)?.discovery_url,
    (vehicle as any)?.platform_url,
    (vehicle as any)?.bat_auction_url,
    ...(evidenceUrls || [])
  ];
  const dataSources = Array.from(
    new Set(
      rawSources
        .map((u) => String(u || '').trim())
        .filter((u) => u.startsWith('http'))
    )
  );
  // Signed out, use only a public, unambiguous auction URL already on this profile.
  const publicCarsBids = dataSources.filter(url => /^https:\/\/carsandbids\.com\/auctions\/[A-Za-z0-9]+(?:\/[-a-zA-Z0-9_]+)?\/?$/.test(url));
  // Older discovery URLs lowercased the auction ID. Only link the case-preserving
  // event when it also agrees with the current profile, never a folded URL alone.
  const eventUrl = auctionPulse?.listing_url;
  const eventLot = eventUrl?.match(/^https:\/\/carsandbids\.com\/auctions\/([A-Za-z0-9]+)(?:\/[-a-zA-Z0-9_]+)?\/?$/)?.[1];
  const carsBidsUrl = readNow?.carsBidsUrl || (readNow?.carsBidsMedia && eventLot && publicCarsBids.length === 1 &&
    publicCarsBids[0].split('/')[4].toLowerCase() === eventLot.toLowerCase() ? eventUrl : null);
  const sourceLabel = (url: string) => {
    try {
      const parsed = new URL(url);
      const path = parsed.pathname && parsed.pathname !== '/' ? parsed.pathname : '';
      return `${parsed.hostname}${path}`;
    } catch {
      return url;
    }
  };

  // Sticky position/top/height live in CSS only (.vp-columns in
  // vehicle-profile.css). Inlining them here overrode the <=768px media
  // query that unsticks the columns, trapping the whole profile inside a
  // viewport-height sticky box on mobile — the page became unscrollable
  // with ~9000px of content overflowing a ~550px pane (fixed 2026-06-11).
  return (
    <div>
      <PrintRecordButton />
      <React.Suspense fallback={null}><LaborAppraisal vehicleId={vehicle.id} /></React.Suspense>
      <React.Suspense fallback={null}><ProfileReceiptRecords vehicleId={vehicle.id} /></React.Suspense>
      <div className="vp-columns">
        {/* LEFT COLUMN */}
        <div
          className="vp-col-left vehicle-profile-left-column"
          style={{ width: `${leftPct}%` }}
        >
          {/* Read the retained seller account before tools or requests for more data.
              The description card owns its disclosure and empty-state guard. */}
          <React.Suspense fallback={null}>
            <VehicleDescriptionCard key={vehicle.id} vehicleId={vehicle.id} initialDescription={vehicle.description}
              offer={offer} waitingForAd={waitingForAd} isEditable={canEdit} onUpdate={() => {}} />
          </React.Suspense>

          <React.Suspense fallback={null}>
            {!viewerLoading && <VehicleWorkingConcepts key={vehicle.id + ':' + (conceptAccountId ?? 'guest')} vehicleId={vehicle.id} accountId={conceptAccountId} />}
          </React.Suspense>

          {/* Buyers: inspect before you buy, when the listing plan has checklist items */}
          {isPublic && !(isRowOwner || isVerifiedOwner) && (
            <React.Suspense fallback={null}>
              <InspectionCallout vehicleId={vehicle.id} signedIn={!!session?.user?.id} />
            </React.Suspense>
          )}

          {/* Work Memory */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <WorkMemorySection vehicleId={vehicle.id} permissions={permissions} />
            </React.Suspense>
          )}

          {/* Vehicle Agent — interactive Claude over this vehicle's data; can record
              observations on the owner's behalf (provenance-stamped, reversible). */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <VehicleAgentChat vehicleId={vehicle.id} />
            </React.Suspense>
          )}

          {/* Vehicle Dossier — provenance-rich field panel */}
          <CollapsibleWidget variant="profile" title="Specifications" defaultCollapsed={false}>
            <React.Suspense fallback={null}><VehicleDossierPanel /></React.Suspense>
          </CollapsibleWidget>

          {/* Build Workspace — harness build tracking, wire status, integration decisions */}
          <React.Suspense fallback={null}>
            <BuildManifestPanel vehicleId={vehicle.id} />
          </React.Suspense>

          {/* Analysis Signals — computed alerts from analysis engine */}
          <React.Suspense fallback={null}>
            <AnalysisSignalsSection vehicleId={vehicle.id} />
          </React.Suspense>

          {/* Intelligence — community + description + apparitions */}
          <React.Suspense fallback={null}>
            <VehicleIntelligencePanel />
          </React.Suspense>

          {/* Investment Ledger — unified financial view per owner epoch */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <InvestmentLedger vehicleId={vehicle.id} vehicle={vehicle} isOwnerView />
            </React.Suspense>
          )}

          {/* Build Ledger — evidence-tiered financial audit draft (owner-scoped via get_vehicle_build_ledger RPC) */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <BuildLedger vehicleId={vehicle.id} />
            </React.Suspense>
          )}

          {/* Ask — the in-app agent. Answers the ledger's pending owner questions and
              signs them off through ingest-observation. Same owner gate as the ledger. */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <AgentChat vehicleId={vehicle.id} />
            </React.Suspense>
          )}

          {/* Worth Engine — 3-method labor substrate triangulation. Labor-cost proxies are the owner's
              money (owner rule 2026-09-28: work costs owner-only), so anonymous readers do not get the card. */}
          {(isRowOwner || isVerifiedOwner || hasContributorAccess) && (
            <React.Suspense fallback={null}>
              <WorthEngineCard vehicleId={vehicle.id} />
            </React.Suspense>
          )}

          {/* Photo Authentication — EXIF chain of custody rollup */}
          <React.Suspense fallback={null}>
            <PhotoAuthenticationCard vehicleId={vehicle.id} />
          </React.Suspense>

          {/* Image-Analysis Findings — BYOK identity / powertrain / provenance / evidence rollup */}
          <React.Suspense fallback={null}>
            <VehicleFindingsCard vehicleId={vehicle.id} viewerKey={viewerKey}
              read={viewerLoading ? null : analysisRead} onSelectImages={selectAnalysisImages}
              onRetry={() => { setAnalysisRead(null); setGalleryRead(null); setGalleryRetry(value => value + 1); }} />
          </React.Suspense>

          {/* Work — jobs on this vehicle, Plan the work (listing plan + inspection order), Post a job */}
          <React.Suspense fallback={null}>
            <VehicleWorkCard vehicleId={vehicle.id} signedIn={!!session?.user?.id} hideWhenEmpty
              vehicleTitle={[vehicle.year, vehicle.make, vehicle.model].filter(Boolean).join(' ')} />
          </React.Suspense>

          {/* Comments & Bids — right after description for natural reading flow */}
          {/* The legacy profile count covers a different collection. Let the
              subject-gated comment reader establish presence, absence or failure. */}
          <React.Suspense fallback={null}>
            <VehicleCommentsCard vehicleId={vehicle.id} session={session} collapsed maxVisible={0} hideWhenEmpty />
          </React.Suspense>

          {/* Buyer Questions — what buyers will ask about this vehicle (hidden post-sale) */}
          {!(vehicle.sale_price && (vehicle as any).sale_status === 'sold') && (
            <React.Suspense fallback={null}>
              <CollapsibleWidget variant="profile" title="Buyer Questions" defaultCollapsed={true}>
                <BuyerQuestionPreview vehicleId={vehicle.id} make={vehicle.make} />
              </CollapsibleWidget>
            </React.Suspense>
          )}

          {/* Listing Details — highlights, equipment, modifications, flaws, service history */}
          <React.Suspense fallback={null}>
            <VehicleListingDetailsCard vehicle={vehicle} />
          </React.Suspense>

          {/* Observation History — all observations for this vehicle, chronological */}
          {observationCount > 0 && (
            <CollapsibleWidget variant="profile" title="Observation History" defaultCollapsed={true}>
              <React.Suspense fallback={null}>
                <ObservationTimeline />
              </React.Suspense>
            </CollapsibleWidget>
          )}

          {/* Build Workspace rendered above, after Dossier */}

          {/* Build Status absorbed into InvestmentLedger.
               Work order detail, GenerateBill, and WorkOrderProgress now render inside each owner epoch. */}

          {/* Engine Bay Analysis — hidden when all values are unknown or 0% confidence */}
          {(() => {
            const eba = (vehicle as any)?.origin_metadata?.engine_bay_analysis;
            if (!eba?.engine_family) return null;
            // Check if engine_family itself is "unknown"
            if (eba.engine_family.toLowerCase() === 'unknown') return null;
            // Check if confidence is 0%
            if (eba.engine_family_confidence != null && eba.engine_family_confidence === 0) return null;
            // Check if all detail fields are unknown/empty
            const hasDetail =
              (eba.fuel_system_type && eba.fuel_system_type !== 'unknown') ||
              (eba.ignition_type && eba.ignition_type !== 'unknown') ||
              (eba.headers && eba.headers !== 'unknown') ||
              (eba.condition && eba.condition !== 'unknown') ||
              (eba.modifications?.length > 0);
            if (!hasDetail && !eba.estimated_displacement) return null;
            const confPct = eba.engine_family_confidence != null ? Math.round(eba.engine_family_confidence * 100) : null;
            return (
              <CollapsibleWidget variant="profile" title="Engine Bay Analysis" defaultCollapsed={true}
                badge={<span className="widget__count" style={{ cursor: 'pointer' }} onClick={(e) => { e.stopPropagation(); setGalleryFilter({ zone: 'engine_bay' }); }}>{eba.engine_family}</span>}
              >
                <div style={{ fontFamily: 'var(--vp-font-sans)', fontSize: '9px', lineHeight: '1.6' }}>
                  <div style={{ fontWeight: 700, fontSize: '9px', marginBottom: '4px' }}>
                    {eba.engine_family}{eba.estimated_displacement ? ` ${eba.estimated_displacement}` : ''}
                    {confPct != null && (
                      <span style={{ marginLeft: '8px', padding: '2px 6px', fontFamily: 'var(--vp-font-mono)', fontSize: '8px', fontWeight: 600, letterSpacing: '0.1em', textTransform: 'uppercase' as const,
                        border: '1px solid var(--vp-ink)',
                        color: confPct >= 80 ? 'var(--vp-brg)' : confPct >= 50 ? 'var(--vp-gulf-orange)' : 'var(--vp-martini-red)',
                      }}>{confPct}%</span>
                    )}
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'auto 1fr', gap: '2px 12px', fontSize: '8px' }}>
                    {eba.fuel_system_type && eba.fuel_system_type !== 'unknown' && (<><span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em' }}>Fuel System</span><span>{eba.fuel_system_brand && eba.fuel_system_brand !== 'unknown' ? `${eba.fuel_system_brand} ` : ''}{eba.fuel_system_type.replace(/_/g, ' ')}</span></>)}
                    {eba.ignition_type && eba.ignition_type !== 'unknown' && (<><span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em' }}>Ignition</span><span>{eba.ignition_brand && eba.ignition_brand !== 'unknown' ? `${eba.ignition_brand.replace(/_/g, ' ')} ` : ''}{eba.ignition_type.replace(/_/g, ' ')}</span></>)}
                    {eba.headers && eba.headers !== 'unknown' && (<><span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em' }}>Exhaust</span><span>{eba.headers.replace(/_/g, ' ')}</span></>)}
                    {eba.condition && eba.condition !== 'unknown' && (<><span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em' }}>Condition</span><span>{eba.condition.replace(/_/g, ' ')}</span></>)}
                    {eba.modifications?.length > 0 && (<><span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em' }}>Modifications</span><span>{eba.modifications.length} identified</span></>)}
                  </div>
                </div>
              </CollapsibleWidget>
            );
          })()}

          {/* Auction History — ExternalListingCard self-guards: returns null when no listings */}
          {/* Source listing detail is available on request. */}
          <CollapsibleWidget variant="profile" title="Auction History" defaultCollapsed>
            <React.Suspense fallback={null}>
              <ExternalListingCard vehicleId={vehicle.id} />
            </React.Suspense>
          </CollapsibleWidget>

          {/* Inventory — parts owned, install evidence pending. Public surface
              of the lifecycle_status='purchased' substrate slice. */}
          <React.Suspense fallback={null}>
            <InventoryWidgetLink vehicleId={vehicle.id} />
          </React.Suspense>

          {/* Wiring map for visitors: the harness results (the owner gets the harness builder below) */}
          {!(isRowOwner || isVerifiedOwner) && (
            <React.Suspense fallback={null}>
              <WiringWidgetLink vehicleId={vehicle.id} />
            </React.Suspense>
          )}

          {/* Owner-only tools */}
          {(isRowOwner || isVerifiedOwner) && (
            <>
              <CollapsibleWidget variant="profile" title="Wiring Harness" defaultCollapsed={true}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                  <a
                    href={`/vehicle/${vehicle.id}/wiring`}
                    className="button-win95"
                    style={{ display: 'inline-block', textAlign: 'center', fontWeight: 700, textDecoration: 'none', color: 'inherit' }}
                  >
                    OPEN HARNESS BUILDER
                  </a>
                  {/* WiringQueryContextBar removed — see full wiring data view at /vehicle/:id/wiring */}
                </div>
              </CollapsibleWidget>
              <CollapsibleWidget variant="profile" title="AI Parts Quote Generator" defaultCollapsed={true}>
                <PartsQuoteGenerator vehicleId={vehicle.id} vehicleInfo={{ year: vehicle.year, make: vehicle.make, model: vehicle.model }} />
              </CollapsibleWidget>
            </>
          )}
          {(isRowOwner || isVerifiedOwner) && (
            <CollapsibleWidget variant="profile" title="Contributors" defaultCollapsed={true}>
              <React.Suspense fallback={null}><ContributorIntakeCard vehicleId={vehicle.id} vehicle={{ make: vehicle.make, model: vehicle.model, year: vehicle.year, color: vehicle.color }} /></React.Suspense>
            </CollapsibleWidget>
          )}
          {(isVerifiedOwner || hasContributorAccess) && (
            <CollapsibleWidget variant="profile" title="Ledger Documents" defaultCollapsed={true}>
              <VehicleLedgerDocumentsCard vehicleId={vehicle.id} canManage={Boolean(isVerifiedOwner || hasContributorAccess)} />
            </CollapsibleWidget>
          )}

          {/* Reference Library — component handles its own CollapsibleWidget + null guard */}
          <React.Suspense fallback={null}>
            <VehicleReferenceLibrary key={`${vehicle.id}:${vehicle.year ?? 'unknown'}`} vehicleId={vehicle.id} userId={session?.user?.id} year={vehicle.year} make={vehicle.make} series={(vehicle as any).series} model={vehicle.model} bodyStyle={(vehicle as any).body_style} refreshKey={referenceLibraryRefreshKey} onUploadComplete={() => { reloadVehicle(); onSetReferenceLibraryRefreshKey((v) => v + 1); }} />
          </React.Suspense>

          {/* Data Sources — only render if sources exist */}
          {dataSources.length > 0 && (
            <CollapsibleWidget variant="profile" title="Data Sources" defaultCollapsed={true}
              badge={<span className="widget__count">{dataSources.length}</span>}
            >
              <div>
                {(importMeta.builder || importMeta.seller) && (
                  <div style={{ fontSize: '8px', color: 'var(--vp-pencil)', marginBottom: '8px' }}>
                    {importMeta.builder ? `Builder: ${importMeta.builder}` : null}
                    {importMeta.builder && importMeta.seller ? ' · ' : null}
                    {importMeta.seller ? `Seller: ${importMeta.seller}` : null}
                  </div>
                )}
                <ul style={{ margin: '0', paddingLeft: '18px', fontSize: '9px' }}>
                  {dataSources.map((url) => (
                    <li key={url}><a href={url} target="_blank" rel="noreferrer">{sourceLabel(url)}</a></li>
                  ))}
                </ul>
              </div>
            </CollapsibleWidget>
          )}

          {!vehicle.isAnonymous && session && (
            <CollapsibleWidget variant="profile" title="Privacy Settings" defaultCollapsed={true}
              badge={<span className="widget__count">{isPublic ? 'PUBLIC' : 'PRIVATE'}</span>}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '9px' }}>
                <span style={{ color: 'var(--vp-pencil)', textTransform: 'uppercase', letterSpacing: '0.08em', fontSize: '8px' }}>Visibility</span>
                <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                  <span>{isPublic ? 'Public' : 'Private'}</span>
                  <label style={{ display: 'flex', alignItems: 'center' }}>
                    <input type="checkbox" checked={isPublic} onChange={(e) => { setIsPublic(e.target.checked); onUpdatePrivacy(); }} />
                  </label>
                </div>
              </div>
            </CollapsibleWidget>
          )}
        </div>

        {/* COLUMN DIVIDER */}
        <React.Suspense fallback={<div style={{ width: '4px', flexShrink: 0 }} />}>
          <ColumnDivider onResize={handleResize} onReset={handleReset} />
        </React.Suspense>

        {/* RIGHT COLUMN */}
        <div
          className="vp-col-right vehicle-profile-right-column"
          style={{
            width: `${100 - leftPct}%`,
            ['--vp-gallery-cols' as any]: galleryCols,
          }}
        >
          {/* Session Review Queue */}
          {session && (
            <React.Suspense fallback={null}>
              <BundleReviewQueue vehicleId={vehicle.id} onComplete={() => reloadTimeline()} />
            </React.Suspense>
          )}

          {/* Gallery toolbar */}
          <div className="widget__header gallery-header" id="vehicle-gallery-heading">
            <div className="widget__header-left">
              <span className="widget__label">Images</span>
              <span className="widget__count">{galleryCountText}</span>
              {carsBidsUrl ? <a className="gallery-auction-source" href={carsBidsUrl}
                target="_blank" rel="noopener noreferrer" aria-label="View original Cars & Bids auction">Cars &amp; Bids ↗</a>
                : readNow?.carsBidsMedia && <span className="widget__count">Cars &amp; Bids</span>}
              {galleryFilter && <button type="button" className="gallery-filter-clear" onClick={() => setGalleryFilter(null)}>Clear filter</button>}
            </div>
            <div className="widget__controls">
              <div className="gallery-toolbar" role="group" aria-label="Image view">
                {(['ZONES', 'GRID', 'FULL', 'INFO', 'SESSIONS', 'CATEGORY', 'CHRONO', 'SOURCE'] as const).map((view) => (
                  <button
                    key={view}
                    type="button"
                    className={`gallery-btn ${view === galleryView ? 'gallery-btn--active' : ''}`}
                    aria-pressed={view === galleryView}
                    onClick={() => {
                      setGalleryView(view);
                    }}
                  >
                    {{ ZONES: 'Zones', GRID: 'Grid', FULL: 'Full size', INFO: 'Details', SESSIONS: 'Sessions', CATEGORY: 'Category', CHRONO: 'Timeline', SOURCE: 'Source' }[view]}
                  </button>
                ))}
              </div>
              <label className="gallery-slider-row">
                <span className="gallery-slider-label">Columns</span>
                <input
                  className="gallery-slider"
                  type="range"
                  aria-label="Image columns"
                  min={1}
                  max={8}
                  value={galleryCols}
                  onChange={e => setGalleryCols(Number(e.target.value))}
                />
                <output className="gallery-slider-val">{galleryCols}</output>
              </label>
            </div>
          </div>

          {/* Image Gallery */}
          {!viewerLoading && <ProfileGallery
            key={`${vehicle.id}:${viewerKey}:${galleryRetry}`}
            vehicleId={vehicle.id}
            vehicleImages={vehicleImages}
            fallbackListingImageUrls={fallbackListingImageUrls}
            leadImageUrl={leadImageUrl}
            vehicle={vehicle}
            onImagesUpdated={() => { reloadVehicle(); reloadTimeline(); reloadImages(); }}
            galleryView={galleryView}
            galleryFilter={galleryFilter}
            onReadCount={recordGalleryRead}
            onAnalysisRead={setAnalysisRead}
            viewerKey={viewerKey}
          />}

          {/* Vehicle Scores */}
          <React.Suspense fallback={null}>
            <VehicleScoresWidget />
          </React.Suspense>

          {/* Auction Readiness */}
          <React.Suspense fallback={null}>
            <AuctionReadinessPanel />
          </React.Suspense>

          {/* Sales Channels — readiness gate + one-toggle submission per outlet */}
          <React.Suspense fallback={null}>
            <ChannelSwitchboardCard />
          </React.Suspense>

          {/* Preview as Venue — render the profile in a venue's real design language */}
          <React.Suspense fallback={null}>
            <VenueSkinPreviewCard />
          </React.Suspense>

          {/* Videos — VehicleVideoSection self-guards: returns null when no videos */}
          <React.Suspense fallback={null}>
            <VehicleVideoSection vehicleId={vehicle.id} defaultCollapsed={false} />
          </React.Suspense>
        </div>
      </div>
    </div>
  );
};

export default WorkspaceContent;
