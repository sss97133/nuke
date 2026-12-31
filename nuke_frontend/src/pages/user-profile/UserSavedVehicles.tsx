/**
 * UserSavedVehicles — the owner's saved vehicles, on their own profile.
 *
 * Reads user_vehicle_discoveries rows with interaction_status = 'saved'
 * (the same rows the user_discovery_stats fold counts), newest first, and
 * renders each saved vehicle as a VehicleCardDense that links to its
 * vehicle profile and carries the follow button (user_subscriptions via
 * useVehicleFollow, inside the card). Facebook Marketplace saves land in
 * this table through the saves pipeline; the card is source-agnostic and
 * shows any saved discovery.
 *
 * Own profile only: a save is a private user↔vehicle relation, and the
 * table's RLS scopes reads to the owner anyway. Renders null when the
 * owner has no saves (no empty shells).
 */
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import VehicleCardDense from '../../components/vehicles/VehicleCardDense';
import { VEHICLE_CARD_COLUMNS } from '../../components/vehicles/vehicleCardColumns';

interface UserSavedVehiclesProps {
  userId: string;
  isOwnProfile: boolean;
}

const PAGE_SIZE = 48;

const UserSavedVehicles: React.FC<UserSavedVehiclesProps> = ({ userId, isOwnProfile }) => {
  const [vehicles, setVehicles] = useState<any[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [loadingMore, setLoadingMore] = useState(false);
  const [loadError, setLoadError] = useState(false);
  const pageRef = useRef(0);

  const loadPage = useCallback(async (page: number) => {
    const from = page * PAGE_SIZE;
    const to = from + PAGE_SIZE - 1;

    const { data: discoveries, count, error } = await supabase
      .from('user_vehicle_discoveries')
      .select('vehicle_id, discovered_at', { count: 'exact' })
      .eq('user_id', userId)
      .eq('interaction_status', 'saved')
      .order('discovered_at', { ascending: false })
      .range(from, to);
    if (error) throw error;

    const ids = (discoveries || []).map((row: any) => row.vehicle_id);
    setTotal(count ?? 0);
    if (ids.length === 0) return;

    const { data, error: vehicleError } = await supabase
      .from('vehicles')
      .select(`
        ${VEHICLE_CARD_COLUMNS},
        vehicle_images:vehicle_images_public(image_url, is_primary)
      `)
      .in('id', ids);
    if (vehicleError) throw vehicleError;

    const byId = new Map((data || []).map((vehicle: any) => [vehicle.id, vehicle]));
    const ordered = ids
      .map((id: string) => byId.get(id))
      .filter(Boolean)
      .map((vehicle: any) => {
        const images = vehicle.vehicle_images || [];
        const primaryImage = images.find((img: any) => img.is_primary) || images[0];
        return {
          ...vehicle,
          image_url: primaryImage?.image_url,
          image_count: images.length,
        };
      });

    setVehicles(prev => (page === 0 ? ordered : [...prev, ...ordered]));
  }, [userId]);

  useEffect(() => {
    if (!isOwnProfile || !userId) {
      setLoading(false);
      return;
    }
    let cancelled = false;
    (async () => {
      try {
        setLoading(true);
        setLoadError(false);
        pageRef.current = 0;
        await loadPage(0);
      } catch (error) {
        console.error('Error loading saved vehicles:', error);
        if (!cancelled) setLoadError(true);
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => { cancelled = true; };
  }, [userId, isOwnProfile, loadPage]);

  const handleShowMore = async () => {
    const next = pageRef.current + 1;
    try {
      setLoadingMore(true);
      await loadPage(next);
      pageRef.current = next;
    } catch (error) {
      console.error('Error loading more saved vehicles:', error);
      setLoadError(true);
    } finally {
      setLoadingMore(false);
    }
  };

  if (!isOwnProfile) return null;

  if (loadError) {
    return <p role="alert">Saved vehicles unavailable. Please reload to retry.</p>;
  }

  if (loading) {
    return (
      <div className="card">
        <div className="card-body text-center" style={{ padding: 'var(--space-6)' }}>
          <div className="text text-muted">Loading saved vehicles...</div>
        </div>
      </div>
    );
  }

  if (vehicles.length === 0) return null;

  return (
    <div className="card">
      <div className="card-header">
        <h3 className="heading-3">Saved Vehicles ({total})</h3>
      </div>
      <div className="card-body">
        <div style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))',
          gap: 'var(--space-3)'
        }}>
          {vehicles.map(vehicle => (
            <VehicleCardDense
              key={vehicle.id}
              vehicle={vehicle}
              viewMode="gallery"
              showPriceOverlay={true}
              showDetailOverlay={true}
              showFollowButton={true}
            />
          ))}
        </div>
        {vehicles.length < total && (
          <div className="text-center" style={{ marginTop: 'var(--space-4)' }}>
            <button className="button" onClick={handleShowMore} disabled={loadingMore}>
              {loadingMore ? 'Loading...' : `Show more (${total - vehicles.length} remaining)`}
            </button>
          </div>
        )}
      </div>
    </div>
  );
};

export default UserSavedVehicles;
