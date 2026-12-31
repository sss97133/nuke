import React, { useState, useEffect } from 'react';
import { Link, useNavigate, useLocation, useParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { PrefetchLink } from '../components/PrefetchLink';
import { useValuationIntel } from '../hooks/useValuationIntel';
import { useVehicleMemeDrops } from '../hooks/useVehicleMemeDrops';
import { TimelineEventService } from '../services/timelineEventService';
const AddEventWizard = React.lazy(() => import('../components/AddEventWizard'));
const VehicleHeroImage = React.lazy(() => import('./vehicle-profile/VehicleHeroImage'));
import '../styles/unified-design-system.css';
import '../styles/vehicle-profile.css';
import '../styles/barcode-timeline.css';
const AddOrganizationRelationship = React.lazy(() => import('../components/vehicle/AddOrganizationRelationship'));
import { usePageTitle } from '../hooks/usePageTitle';
import { getVehicleTitle } from '../hooks/vehicleTitle';
import RouteOpening from '../components/layout/RouteOpening';
import { useVehiclePriceFacts } from './vehicle-profile/hooks/useVehiclePriceFacts';
import ProfileHeader from './vehicle-profile/ProfileHeader';
import { useProfileRead } from './vehicle-profile/profileDocument';
import { useOrderBook } from './stacks/orderBookReader';
const ValidationPopupV2 = React.lazy(() => import('../components/vehicle/ValidationPopupV2'));
import VehicleMemeOverlay from '../components/vehicle/VehicleMemeOverlay';
const VehicleOwnershipPanel = React.lazy(() => import('../components/ownership/VehicleOwnershipPanel'));
import { ItemInternals } from '../kit';
import { VehicleProfileProvider, useVehicleProfile } from './vehicle-profile/VehicleProfileContext';
import { isVehicleVinAddress, resolveVehicleVinAddress, type VinAddressResolution } from './vehicle-profile/loadVehicleData';
const WorkspaceContent = React.lazy(() => import('./vehicle-profile/WorkspaceContent'));
const VehicleBanners = React.lazy(() => import('./vehicle-profile/VehicleBanners'));
const BarcodeTimeline = React.lazy(() => import('./vehicle-profile/BarcodeTimeline'));
const VehicleBriefing = React.lazy(() => import('./vehicle-profile/VehicleBriefing'));
const VehiclePerformance = React.lazy(() => import('./stacks/VehicleCohort').then(module => ({ default: module.VehiclePerformance })));
const VehiclePhotoLightbox = React.lazy(() => import('./vehicle-profile/VehiclePhotoLightbox'));
const VehicleEvidenceView = React.lazy(() => import('./vehicle-profile/VehicleEvidenceView'));
const VehicleSourceProfile = React.lazy(() => import('./vehicle-profile/VehicleSourceProfile'));


const VehicleProfileInner: React.FC = () => {
  const navigate = useNavigate();
  const location = useLocation();
  const returnTo = new URLSearchParams(location.search).get('returnTo');
  const ctx = useVehicleProfile();

  // Aliases from context — single source of truth
  const { vehicleId, vehicle, session, isRowOwner, isVerifiedOwner, hasContributorAccess, userOwnershipClaim, permissions, isPublic } = ctx;
  // Only a standalone photo link starts with the whole profile covered. Keep
  // the timeline mounted so it can receive the viewer's open-day event.
  const [photoEntry, setPhotoEntry] = useState(() => {
    const query = new URLSearchParams(location.search);
    return query.size === 1 && query.get('photo') && !location.hash ? location.key : null;
  });
  const showDetails = photoEntry !== location.key;
  const finishPhotoEntry = React.useCallback(() => setPhotoEntry(null), []);
  const { priceFacts } = useVehiclePriceFacts(showDetails ? vehicleId ?? undefined : undefined);
  const selectedEpisode = useOrderBook(vehicleId ?? '', new URLSearchParams(location.search).get('performanceLot') ?? 'latest');
  const headerRead = useProfileRead(showDetails ? vehicle?.id : undefined);

  // Local-only state (not in context)
  const [referenceLibraryRefreshKey, setReferenceLibraryRefreshKey] = useState(0);
  const [showAddEvent, setShowAddEvent] = useState(false);
  const [showAddOrgRelationship, setShowAddOrgRelationship] = useState(false);
  const [showOwnershipClaim, setShowOwnershipClaim] = useState(false);
  // Drops belong to a live stream: without one there is nothing to listen for.
  const { lastMemeDrop } = useVehicleMemeDrops(ctx.liveSession ? vehicle?.id : null);

  // Left column: make all cards collapsible by clicking the header bar.
  // This avoids rewriting every individual card component while keeping behavior consistent.
  useEffect(() => {
    if (typeof document === 'undefined') return;
    if (!vehicle?.id || !showDetails) return;

    const container = document.querySelector('.vehicle-profile-left-column');
    if (!container) return;

    const onClick = (e: Event) => {
      const target = e.target as HTMLElement | null;
      if (!target) return;

      // Don't collapse when interacting with controls in the header (buttons, links, inputs, etc.).
      if (target.closest('button, a, input, select, textarea, label, [role="button"]')) return;

      const header = target.closest('.card-header') as HTMLElement | null;
      if (!header) return;

      const card = header.closest('.card') as HTMLElement | null;
      if (!card) return;

      // Only collapse top-level cards in the left column (ignore nested cards inside a card body).
      let p: HTMLElement | null = card.parentElement;
      while (p && p !== container) {
        if (p.classList.contains('card')) return;
        p = p.parentElement;
      }
      if (p !== container) return;

      card.classList.toggle('is-collapsed');
    };

    container.addEventListener('click', onClick);
    return () => {
      container.removeEventListener('click', onClick);
    };
  }, [vehicle?.id, showDetails]);

  // PAGE TITLE MANAGEMENT
  usePageTitle(() => getVehicleTitle(vehicle, headerRead.data));

  // URL-driven claim flow fallback: /vehicle/:id?claim=1 opens the ownership modal
  // This makes "Claim this vehicle" work even if onClick handlers are flaky on some devices.
  useEffect(() => {
    try {
      const params = new URLSearchParams(location.search || '');
      if (params.get('claim') === '1') {
        setShowOwnershipClaim(true);
        params.delete('claim');
        const nextSearch = params.toString();
        const nextUrl = `${location.pathname}${nextSearch ? `?${nextSearch}` : ''}`;
        // Replace so refresh doesn't re-open forever
        navigate(nextUrl, { replace: true });
      }
    } catch {
      // ignore
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [location.search, location.pathname]);

  const { valuation: valuationIntel, readiness: readinessSnapshot } = useValuationIntel(vehicle?.id || null);

  const updatePrivacy = async () => {
    if (!vehicle || vehicle.isAnonymous) return;

    try {
      const oldVehicle = { ...vehicle };
      const { error } = await supabase
        .from('vehicles')
        .update({ is_public: isPublic })
        .eq('id', vehicle.id);

      if (error) {
        console.error('Error updating vehicle visibility:', error);
        return;
      }

      // Create timeline event for visibility change
      await TimelineEventService.createVehicleEditEvent(
        vehicle.id,
        oldVehicle,
        { ...vehicle, is_public: isPublic, isPublic },
        vehicle.uploaded_by || undefined,
        {
          reason: `Vehicle visibility changed to ${isPublic ? 'public' : 'private'}`,
          source: 'manual_edit'
        }
      );
    } catch (error) {
      console.error('Error updating privacy:', error);
    }
  };

  // Granular validation popup state
  const [validationPopup, setValidationPopup] = useState<{
    open: boolean;
    fieldName: string;
    fieldValue: string;
  }>({
    open: false,
    fieldName: '',
    fieldValue: ''
  });

  const handleDataPointClick = (event: React.MouseEvent, dataType: string, dataValue: string, label: string) => {
    event.preventDefault();
    // Show granular validation popup
    setValidationPopup({
      open: true,
      fieldName: dataType,
      fieldValue: dataValue
    });
  };

  const handleEditClick = () => ctx.reloadVehicle();

  if (ctx.loading) return <RouteOpening />;

  if (!vehicle) {
    return (
        <div className="card">
          <div className="card-body text-center">
            <h2 className="text font-bold" style={{ marginBottom: '12px' }}>Vehicle Not Found</h2>
            <p className="text-small text-muted" style={{ marginBottom: '16px' }}>
              The requested vehicle could not be found.
            </p>
            <Link
              to="/vehicles"
              className="button button-primary"
              style={{ textDecoration: 'none', color: 'inherit' }}
            >
              View All Vehicles
            </Link>
          </div>
        </div>
    );
  }
  if (new URLSearchParams(location.search).get('view') === 'evidence') {
    return <React.Suspense fallback={null}><VehicleEvidenceView /></React.Suspense>;
  }
  return (
      <div className="vehicle-profile-page">
        {returnTo?.startsWith(`/stacks/order-book/${vehicleId}?`) && (
          <div role="status" style={{ padding: '8px 12px', borderBottom: '2px solid var(--border)', fontSize: 11 }}>
            This is the current vehicle record. <Link to={returnTo}>Return to the selected auction and replay →</Link>
          </div>
        )}
        {/* Compact identity and priority data; field exploration stays within this profile. */}
        {showDetails && <ProfileHeader key={vehicleId} priceLotId={selectedEpisode.data?.lots.find(lot =>
          priceFacts?.source_url && lot.source_url.replace(/\/+$/, '') === priceFacts.source_url.replace(/\/+$/, '')
        )?.id} />}

        {/* Banners: BaT data flag, live auction, external auction, orphaned vehicle, merge proposals */}
        {showDetails && <React.Suspense fallback={null}>
          <VehicleBanners
            externalAuctionInHeader={headerRead.isPending || (!!headerRead.data && headerRead.data.vehicle_id === vehicleId && headerRead.data.sections.some(section => section.kind === 'masthead'))}
            onMergeComplete={() => ctx.reloadVehicle()}
          />
        </React.Suspense>}

        {/* Optional timeline — one episode, with calendar controls on request */}
        <React.Suspense fallback={null}>
          <BarcodeTimeline selectionPending={selectedEpisode.isPending} selectedAuctionUrl={selectedEpisode.data?.lot?.source_url ?? null} onSelectAuction={(url: string) => {
            const selected = selectedEpisode.data?.lots.find(lot => lot.source_url.replace(/\/+$/, '') === url.replace(/\/+$/, ''));
            if (!selected) return;
            const next = new URLSearchParams(location.search); next.set('performanceLot', selected.id);
            navigate(`${location.pathname}?${next}`, { replace: true });
          }} />
        </React.Suspense>

        {/* Hero Image Section */}
        {showDetails && (
          <div id="vehicle-hero" className="hero" style={{ scrollMarginTop: 'var(--vp-sticky-top)' }}>
            <React.Suspense fallback={null}>
              <VehicleHeroImage
                overlayNode={<VehicleMemeOverlay lastEvent={lastMemeDrop} />}
              />
            </React.Suspense>
          </div>
        )}

        {showDetails && <React.Suspense fallback={null}>
          <VehiclePerformance key={vehicleId} vehicleId={vehicleId!} />
          <VehicleBriefing collapsed />
        </React.Suspense>}

        {/* Add Organization Relationship Modal */}
        {showAddOrgRelationship && vehicle && session?.user?.id && (
          <React.Suspense fallback={null}>
            <AddOrganizationRelationship
              vehicleId={vehicle.id}
              vehicleName={`${vehicle.year} ${vehicle.make} ${vehicle.model}`}
              userId={session.user.id}
              onSuccess={() => {
                ctx.reloadLinkedOrgs();
                setShowAddOrgRelationship(false);
              }}
              onClose={() => setShowAddOrgRelationship(false)}
            />
          </React.Suspense>
        )}

        {/* Main Content */}
        {showDetails && (
          <div style={{ marginTop: '8px' }}>
            <React.Suspense fallback={null}>
              {vehicle ? (
                <WorkspaceContent
                  profileRead={headerRead.isPending ? undefined : headerRead.data ?? null}
                  referenceLibraryRefreshKey={referenceLibraryRefreshKey}
                  onAddEventClick={() => setShowAddEvent(true)}
                  onDataPointClick={handleDataPointClick}
                  onEditClick={handleEditClick}
                  onUpdatePrivacy={updatePrivacy}
                  onSetReferenceLibraryRefreshKey={setReferenceLibraryRefreshKey}
                />
              ) : (
                <div className="card">
                  <div className="card-body">
                    Vehicle data is still loading...
                  </div>
                </div>
              )}
            </React.Suspense>
          </div>
        )}

        {/* Granular Validation Popup */}
        {validationPopup.open && vehicle && (
          <React.Suspense fallback={null}><ValidationPopupV2
            vehicleId={vehicle.id}
            fieldName={validationPopup.fieldName}
            fieldValue={validationPopup.fieldValue}
            vehicleYear={vehicle.year}
            vehicleMake={vehicle.make}
            onClose={() => setValidationPopup(prev => ({ ...prev, open: false }))}
          /></React.Suspense>
        )}

      {/* Add Event Wizard Modal */}
      {showAddEvent && (
        <React.Suspense fallback={null}><AddEventWizard
          vehicleId={vehicle.id}
          onClose={() => {
            setShowAddEvent(false);
            window.dispatchEvent(new CustomEvent('vehicle_images_updated', {
              detail: { vehicleId: vehicle.id }
            }));
          }}
          onEventAdded={() => {
            setShowAddEvent(false);
            window.dispatchEvent(new CustomEvent('vehicle_images_updated', {
              detail: { vehicleId: vehicle.id }
            }));
          }}
          currentUser={session?.user || null}
        /></React.Suspense>
      )}

      {/* Photo lightbox — URL-addressable (?photo=id), opened from hero/day drawer */}
      <React.Suspense fallback={null}>
        <VehiclePhotoLightbox onDismiss={finishPhotoEntry} />
      </React.Suspense>

      {/* Ownership Claim Modal */}
      {showOwnershipClaim && vehicle && (
        <div
          style={{
            position: 'fixed',
            inset: 0,
            backgroundColor: 'rgba(0, 0, 0, 0.5)',
            zIndex: 10000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: '20px'
          }}
          onClick={() => setShowOwnershipClaim(false)}
        >
          <div
            style={{
              backgroundColor: 'var(--surface)', maxWidth: '600px',
              width: '100%',
              maxHeight: '90vh',
              overflow: 'auto',
              position: 'relative'
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <div style={{ padding: '16px', borderBottom: '1px solid var(--border)', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h3 style={{ margin: 0, fontSize: '14px', fontWeight: 700 }}>Claim Vehicle Ownership</h3>
              <button
                onClick={() => setShowOwnershipClaim(false)}
                style={{
                  background: 'transparent',
                  border: 'none',
                  fontSize: '20px',
                  cursor: 'pointer',
                  padding: '0',
                  width: '24px',
                  height: '24px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center'
                }}
              >
                ×
              </button>
            </div>
            <div style={{ padding: '16px' }}>
              <React.Suspense fallback={null}>
                <VehicleOwnershipPanel
                  vehicle={vehicle}
                  session={session}
                  isOwner={isRowOwner || isVerifiedOwner}
                  hasContributorAccess={hasContributorAccess}
                  contributorRole={permissions.contributorRole ?? undefined}
                />
              </React.Suspense>
            </div>
          </div>
        </div>
      )}
      </div>
  );
};

const VehicleVinAddress: React.FC<{ vin: string }> = ({ vin }) => {
  const navigate = useNavigate();
  const location = useLocation();
  const [status, setStatus] = useState<VinAddressResolution['status'] | null>(null);
  useEffect(() => {
    let cancelled = false;
    setStatus(null);
    void resolveVehicleVinAddress(vin, supabase).then(resolution => {
      if (cancelled) return;
      if (resolution.status === 'resolved') {
        navigate(`/vehicle/${resolution.id}${location.search}${location.hash}`, { replace: true });
      } else {
        setStatus(resolution.status);
      }
    });
    return () => { cancelled = true; };
  }, [vin, navigate, location.search, location.hash]);

  return <main className="vehicle-profile" role="status"><p>{status === 'missing' ? 'No public vehicle matches this VIN.'
      : status === 'ambiguous' ? 'More than one public vehicle matches this VIN.'
      : status === 'unavailable' ? 'The VIN record could not be read.'
      : status === 'malformed' ? 'The VIN record could not be resolved.' : 'Resolving VIN…'}</p>
      {status && <PrefetchLink to="/search">Search vehicles</PrefetchLink>}
  </main>;
};

/** Anonymous visitors see values, statuses and sources; the reader's working (needed evidence, rules, job ids) is for admins. */
const ProfileInternals: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isAdminUser } = useVehicleProfile();
  return <ItemInternals.Provider value={isAdminUser}>{children}</ItemInternals.Provider>;
};

/** Resolve VIN addresses before mounting any UUID-dependent profile readers. */
const VehicleProfile: React.FC = () => {
  const { vehicleId } = useParams<{ vehicleId: string }>();
  if (vehicleId === 'source') return <VehicleSourceProfile />;
  if (isVehicleVinAddress(vehicleId)) return <VehicleVinAddress key={vehicleId} vin={vehicleId} />;
  return <VehicleProfileProvider><ProfileInternals><VehicleProfileInner /></ProfileInternals></VehicleProfileProvider>;
};

export default VehicleProfile;
