import React from 'react';
import { isAuctionPresentation } from './buildAuctionPulse';
import { useAuctionCommentStats } from '../../hooks/useAuctionComments';
import { useVehicleProfile } from './VehicleProfileContext';
import OrphanedVehicleBanner from '../../components/vehicle/OrphanedVehicleBanner';
import { ListingChassis, useListingChassis } from './ListingChassis';
import { ListingPrototype } from './ListingPrototype';
import { listingPrototype } from './listedPrototype';
import { useProfileRead } from './profileDocument';
import { relistedResult } from './relistedResult';

const SellerStackButton = React.lazy(() => import('./SellerStackButton'));
const LiveAuctionBanner = React.lazy(() => import('../../components/auction/LiveAuctionBanner'));
const ExternalAuctionLiveBanner = React.lazy(() => import('../../components/auction/ExternalAuctionLiveBanner'));
const MergeProposalsPanel = React.lazy(() => import('../../components/vehicle/MergeProposalsPanel'));

export interface VehicleBannersProps {
  onMergeComplete: () => void;
  externalAuctionInHeader?: boolean;
}

const VehicleBanners: React.FC<VehicleBannersProps> = ({
  onMergeComplete,
  externalAuctionInHeader = false,
}) => {
  const { vehicle, session, permissions, auctionPulse, auctionCurrency, isVerifiedOwner, leadImageUrl } = useVehicleProfile();
  const chassis = useListingChassis(vehicle);
  const record = useProfileRead(vehicle?.vin === null ? vehicle.id : undefined);
  const prototype = listingPrototype(vehicle, record.isError ? null : record.data);
  const close = relistedResult(record.data, vehicle, auctionPulse);
  // A tracker has a link to the public car in the header. Do not invite
  // visitors to attach a second VIN to the tracking record.
  const tracking = close && close.car !== vehicle?.id && !vehicle?.origin_metadata?.requires_attention
    && !vehicle?.origin_metadata?.orphaned_vehicle && vehicle?.profile_origin !== 'dropbox_import';
  const activeExternal = !close && isAuctionPresentation(auctionPulse) && !!auctionPulse?.listing_url && ['active', 'live'].includes(auctionPulse.listing_status);
  const { data: commentStats } = useAuctionCommentStats(activeExternal ? vehicle?.id : undefined, auctionPulse?.listing_url);
  if (!vehicle) return null;

  return (
    <>
      {/* BaT base-data flag banner (persisted by bat-base-data-check-runner) */}
      {(() => {
        const v: any = vehicle as any;
        const bc = v?.origin_metadata?.bat_base_check;
        const needsRepair = bc?.needs_repair === true;
        if (!needsRepair) return null;
        const missing = Array.isArray(bc?.missing_fields) ? bc.missing_fields.map((x: any) => String(x)) : [];
        const checkedAtRaw = bc?.last_checked_at ? String(bc.last_checked_at) : null;
        const checkedAt = checkedAtRaw ? new Date(checkedAtRaw) : null;
        const checkedAtText = checkedAt && Number.isFinite(checkedAt.getTime()) ? checkedAt.toLocaleString() : null;

        return (
          <div style={{ padding: '0 var(--space-4)', maxWidth: '1600px', margin: 'var(--space-3) auto 0' }}>
            <div className="card" style={{ border: '2px solid var(--warning)', background: 'var(--warning-dim)' }}>
              <div className="card-body" style={{ fontSize: '12px' }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', gap: 12, flexWrap: 'wrap', alignItems: 'center' }}>
                  <div style={{ fontWeight: 800 }}>Base data incomplete</div>
                  {checkedAtText && (
                    <div style={{ fontSize: '11px', color: 'var(--text-muted)' }}>Last check: {checkedAtText}</div>
                  )}
                </div>
                {missing.length > 0 && (
                  <div style={{ marginTop: 6 }}>
                    <span style={{ fontWeight: 700 }}>Missing:</span>{' '}
                    <span style={{ fontFamily: "'Courier New', monospace" }}>{missing.join(', ')}</span>
                  </div>
                )}
                <div style={{ marginTop: 6, fontSize: '11px', color: 'var(--text-muted)' }}>
                  This vehicle is flagged for data enrichment to fill missing base fields.
                </div>
              </div>
            </div>
          </div>
        );
      })()}

      {/* Live Auction Banner - Show if vehicle has active Nuke auction */}
      <React.Suspense fallback={null}><LiveAuctionBanner vehicleId={vehicle.id} /></React.Suspense>

      {/* External Auction Live Banner - Show if vehicle has active BaT/C&B/etc auction */}
      {activeExternal && !externalAuctionInHeader && (
        <div style={{ padding: '0 var(--space-4)', maxWidth: '1600px', margin: 'var(--space-2) auto 0' }}>
          <React.Suspense fallback={null}><ExternalAuctionLiveBanner
            sellerStack={<React.Suspense fallback={null}><SellerStackButton /></React.Suspense>}
            vehicleId={vehicle.id}
            externalListingId={auctionPulse?.external_listing_id || null}
            platform={auctionPulse?.platform || 'bat'}
            listingUrl={auctionPulse?.listing_url || ''}
            currentBid={typeof auctionPulse?.current_bid === 'number' ? auctionPulse.current_bid : null}
            bidCount={typeof auctionPulse?.bid_count === 'number' ? auctionPulse.bid_count : null}
            watcherCount={typeof auctionPulse?.watcher_count === 'number' ? auctionPulse.watcher_count : null}
            commentCount={commentStats?.commentCount ?? null}
            endDate={auctionPulse?.end_date || null}
            listingStatus={auctionPulse?.listing_status || null}
            lastUpdatedAt={auctionPulse?.updated_at || null}
            currencyCode={auctionCurrency}
          /></React.Suspense>
        </div>
      )}

      {/* Orphaned Vehicle Banner - Visible to all users */}
      {!tracking && <OrphanedVehicleBanner
        vehicle={vehicle}
        chassisNote={prototype ? <ListingPrototype claim={prototype} /> : chassis && <ListingChassis claim={chassis} />}
        donorOnly={Boolean(prototype)}
        pictured={Boolean(leadImageUrl)}
        session={session}
        permissions={permissions}
      />}

      {/* Merge Proposals Panel - Only visible to verified owners */}
      {isVerifiedOwner && (
        <React.Suspense fallback={null}>
          <MergeProposalsPanel
            vehicleId={vehicle.id}
            onMergeComplete={onMergeComplete}
          />
        </React.Suspense>
      )}
    </>
  );
};

export default VehicleBanners;
