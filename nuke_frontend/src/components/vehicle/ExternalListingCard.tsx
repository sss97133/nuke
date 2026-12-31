import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { formatCurrencyAmount } from '../../utils/currency';
import { recordedAudienceCount, recordedCurrency, readNativeListingHistory, type NativeListingHistory } from '../../pages/vehicle-profile/auctionEvidenceDisplay';

interface VehicleEvent {
  id: string;
  source_platform: string;
  source_url: string;
  event_status: string;
  currency_code?: string | null;
  currency_source?: string | null;
  current_price?: number | string | null;
  final_price?: number | string | null;
  bid_count?: number;
  view_count?: number;
  watcher_count?: number;
  ended_at?: string;
  sold_at?: string;
  updated_at?: string;
  metadata?: any;
  created_at: string;
}

interface Props {
  vehicleId: string;
}

const platformNames: Record<string, string> = {
  bat: 'Bring a Trailer',
  cars_and_bids: 'Cars & Bids',
  ebay_motors: 'eBay Motors',
  hemmings: 'Hemmings',
  autotrader: 'AutoTrader',
  facebook_marketplace: 'Facebook Marketplace'
};

const platformColors: Record<string, string> = {
  bat: '#1e40af',  // BaT blue
  cars_and_bids: 'var(--error)',
  ebay_motors: '#e53e3e',
  hemmings: 'var(--success)',
  autotrader: '#7c3aed',
  facebook_marketplace: '#1877f2'
};

// Only an explicitly recorded, recognized currency may reach the formatter's USD-defaulting API.
function recordedAmount(value: number | string | null | undefined, currency: string | null) {
  const amount = value == null || value === '' ? NaN : Number(value);
  if (!Number.isFinite(amount)) return 'Unrecorded';
  return currency ? formatCurrencyAmount(amount, { currency, maximumFractionDigits: 2 })
    : `${amount.toLocaleString('en-US')} (currency unrecorded)`;
}
// The auction calendar's session-day contract: a civil day must not become a local-time close.
function calendarDay(value: unknown): string | null {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value
    ? date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' }) : null;
}

const ExternalListingCard: React.FC<Props> = ({ vehicleId }) => {
  const [listings, setListings] = useState<VehicleEvent[]>([]);
  const [loading, setLoading] = useState(true);
  const [nativeHistory, setNativeHistory] = useState<NativeListingHistory[]>([]);
  const [historyUnavailable, setHistoryUnavailable] = useState(false);
  const [historyCapped, setHistoryCapped] = useState(false);
  const request = React.useRef(0);
  const readAbort = React.useRef<AbortController | null>(null);
  const [loadedVehicle, setLoadedVehicle] = useState<string | null>(null);

  const parseTs = (v: any): number => {
    try {
      if (v === null || typeof v === 'undefined') return Number.NaN;
      if (typeof v === 'number' && Number.isFinite(v)) {
        const ms = v < 1e12 ? v * 1000 : v;
        return Number.isFinite(ms) ? ms : Number.NaN;
      }
      const s = String(v || '').trim();
      if (!s) return Number.NaN;
      if (/^\d{9,14}$/.test(s)) {
        const n = Number(s);
        if (!Number.isFinite(n)) return Number.NaN;
        return n < 1e12 ? n * 1000 : n;
      }
      const t = new Date(s).getTime();
      return Number.isFinite(t) ? t : Number.NaN;
    } catch {
      return Number.NaN;
    }
  };

  const normalizeListingUrlKey = (raw: any): string | null => {
    const s = String(raw || '').trim();
    if (!s) return null;
    try {
      const u = new URL(s);
      u.hash = '';
      u.search = '';
      const out = u.toString().replace(/\/+$/, '');
      return out.toLowerCase();
    } catch {
      return s.split('#')[0].split('?')[0].replace(/\/+$/, '').toLowerCase();
    }
  };

  const normalizeAndSortListings = (rows: any[]): VehicleEvent[] => {
    const arr: VehicleEvent[] = (Array.isArray(rows) ? rows : [])
      .filter(Boolean)
      .map((r: any) => ({
        ...r,
        source_platform: String(r?.source_platform || '').trim(),
        source_url: String(r?.source_url || '').trim(),
        // A recorded sale with its price outranks a bare "unsold" or "ended"; a cited no-sale correction does not give way.
        event_status: /^(unsold|ended)$/i.test(r?.event_status) && r?.sale_outcome === 'sold' && Number(r?.final_price) > 0
          && !r?.metadata?.no_sale_corrections ? 'sold' : String(r?.event_status || '').trim(),
      }))
      .filter((r: any) => r.source_platform && r.source_url);
    // A row marked as a duplicate is left out only when the episode it duplicates is in this list itself.
    const kept = new Set(arr.filter((r: any) => !r.duplicate_of_event_id).map((r: any) => r.id));
    const episodes = arr.filter((r: any) => !kept.has(r.duplicate_of_event_id));

    // Dedupe by normalized URL (old pipelines could insert duplicates).
    const byKey = new Map<string, VehicleEvent>();
    for (const row of episodes) {
      const key = normalizeListingUrlKey(row.source_url);
      if (!key) continue;

      const rowTs = parseTs(row.sold_at || row.ended_at || (row as any).updated_at || row.created_at);
      const existing = byKey.get(key);
      if (!existing) {
        byKey.set(key, row);
        continue;
      }
      const existingTs = parseTs(existing.sold_at || existing.ended_at || (existing as any).updated_at || existing.created_at);
      const keepNew = Number.isFinite(rowTs) && (!Number.isFinite(existingTs) || rowTs >= existingTs);
      const merged = keepNew
        ? { ...existing, ...row, metadata: { ...(existing as any).metadata, ...(row as any).metadata } }
        : { ...row, ...existing, metadata: { ...(row as any).metadata, ...(existing as any).metadata } };
      byKey.set(key, merged);
    }

    const out = Array.from(byKey.values());
    out.sort((a, b) => {
      const at = parseTs(a.sold_at || a.ended_at || (a as any).updated_at || a.created_at);
      const bt = parseTs(b.sold_at || b.ended_at || (b as any).updated_at || b.created_at);
      if (Number.isFinite(at) && Number.isFinite(bt) && at !== bt) return bt - at;
      return 0;
    });
    return out;
  };

  useEffect(() => {
    loadVehicleEvents();
    return () => { request.current++; readAbort.current?.abort(); };
  }, [vehicleId]);

  const loadVehicleEvents = async () => {
    const generation = ++request.current;
    readAbort.current?.abort();
    const controller = new AbortController(); readAbort.current = controller;
    const deadline = setTimeout(() => controller.abort(), 10000);
    setListings([]); setNativeHistory([]); setHistoryUnavailable(false); setHistoryCapped(false); setLoading(true);
    try {
      const [events, history] = await Promise.allSettled([supabase
        .from('vehicle_events')
        .select('*')
        .eq('vehicle_id', vehicleId)
        .order('updated_at', { ascending: false })
        .abortSignal(controller.signal).limit(200), supabase.rpc('get_vehicle_specs', {
          p_vehicle_ids: [vehicleId], p_include_typed_claims: true, p_claim_cursor: {},
        }).abortSignal(controller.signal)]);
      if (request.current !== generation) return;
      if (events.status === 'fulfilled' && !events.value.error) setListings(normalizeAndSortListings(events.value.data || []));
      else setHistoryUnavailable(true);
      if (history.status === 'fulfilled' && !history.value.error) {
        try {
          const read = readNativeListingHistory(history.value.data, vehicleId);
          setNativeHistory(read.entries); setHistoryCapped(read.hasMore);
        } catch { setHistoryUnavailable(true); }
      } else setHistoryUnavailable(true);
    } catch (error) {
      console.error('Error loading vehicle events:', error);
      if (request.current === generation) setHistoryUnavailable(true);
    } finally {
      clearTimeout(deadline);
      if (request.current === generation) { setLoading(false); setLoadedVehicle(vehicleId); }
    }
  };

  if (loading || loadedVehicle !== vehicleId) {
    return (
      <div style={{ padding: '12px', fontSize: '12px', color: 'var(--text-muted)' }}>
        Loading auction history...
      </div>
    );
  }

  if (listings.length === 0 && nativeHistory.length === 0 && !historyUnavailable) {
    return null;
  }

  return (
    <div className="card">
      <div className="card-body">
        {historyUnavailable && <p role="status">Some auction source history could not be read.</p>}
        {historyCapped && <p role="status">Showing qualified results from the latest 50 retained listing captures. Older history may exist.</p>}
        {nativeHistory.filter(claim => !listings.some(row => normalizeListingUrlKey(row.source_url) === claim.source_url
          && row.metadata?.source_observation_id === claim.observation_id)).map(claim => (
          <div key={claim.observation_id} style={{ padding: '12px', borderBottom: '1px solid var(--border)' }}>
            <strong>Collecting Cars reports {claim.reported_outcome === 'unknown' ? 'listing ended' : claim.reported_outcome}</strong>
            <p>{claim.reported_outcome === 'unknown' ? 'Sale outcome unknown. An ended classified listing does not establish a sale or an unsold auction.' : claim.reported_outcome === 'sold'
              ? claim.reported_amount === null ? 'Sale amount not stated by the source.' : recordedAmount(claim.reported_amount, recordedCurrency(claim.currency))
              : claim.reported_amount === null ? 'No sale reported; high bid not stated.'
                : `Reported high bid: ${recordedAmount(claim.reported_amount, recordedCurrency(claim.currency))} · no sale reported`}</p>
            <p>Publisher report, not independently verified. Fees are unrecorded.</p>
            {claim.sale_format && <p>Source listing format: {claim.sale_format}</p>}
            <p>Source-reported {claim.reported_outcome === 'sold' ? 'sale' : 'end'}: {claim.reported_event_at
              ? <time dateTime={claim.reported_event_at}>{new Date(claim.reported_event_at).toISOString()}</time> : 'Date not stated'}</p>
            <p>Source captured: <time dateTime={claim.source_captured_at}>{new Date(claim.source_captured_at).toISOString()}</time></p>
            {claim.mileage !== null && claim.mileage_unit && <p>Source odometer: {claim.mileage.toLocaleString('en-US')} {claim.mileage_unit === 'mi' ? 'miles' : 'km'}</p>}
            {claim.bid_count !== null && <p>Source bid count: {claim.bid_count} · aggregate count, not retained individual bid history</p>}
            <a href={`/vehicle/${vehicleId}/observation/${claim.observation_id}`}>Retained source details</a>{' · '}
            <a href={claim.source_url} target="_blank" rel="noopener noreferrer">View on Collecting Cars</a>
          </div>
        ))}
        {listings.map(listing => {
          const platformName = platformNames[listing.source_platform] || listing.source_platform;
          const platformColor = platformColors[listing.source_platform] || 'var(--accent)';
          const statusStr = String(listing.event_status || '').toLowerCase();
          const watchers = recordedAudienceCount(listing.watcher_count, listing.metadata?.watcher_count);
          const views = recordedAudienceCount(listing.view_count, listing.metadata?.view_count);
          const readAt = typeof listing.metadata?.source_observed_at === 'string' ? Date.parse(listing.metadata.source_observed_at) : NaN;
          const sourceRead = Number.isFinite(readAt) && readAt <= Date.now() ? new Date(readAt).toISOString() : null;
          const observationId = listing.metadata?.auction_observation_id ?? listing.metadata?.source_observation_id;
          const hasObservation = typeof observationId === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(observationId);
          const isActive = statusStr === 'active' || statusStr === 'live';
          const isScheduled = ['pending', 'upcoming', 'scheduled'].includes(statusStr);
          const isSold = statusStr === 'sold';
          const isClosed = isSold || statusStr === 'unsold' || statusStr === 'ended';
          // The same auction close can populate both fields. Collapse only within
          // this lot. Even equal amounts from different sales belong separately.
          const repeatsClose = isClosed &&
            Number.isFinite(Number(listing.final_price)) && Number(listing.final_price) > 0 &&
            Number(listing.current_price) === Number(listing.final_price);
          // The canonical price currency is nullable (unknown), never a platform-based USD default.
          const currency = [listing.currency_code, listing.metadata?.currency_code, listing.metadata?.currency]
            .map(recordedCurrency).find(value => value != null) ?? null;
          const reserveStatus = String(listing.metadata?.reserve_status || '').toLowerCase();
          const reserveNotMet =
            statusStr === 'reserve_not_met' ||
            reserveStatus === 'reserve_not_met' ||
            reserveStatus === 'rnm' ||
            reserveStatus === 'reserve not met';
          const seller =
            String(listing.metadata?.seller_username || listing.metadata?.seller || '').trim() || null;
          const buyer =
            String(listing.metadata?.buyer_username || listing.metadata?.buyer || '').trim() || null;
          // Active source snapshots carry a scheduled deadline, not a terminal ended_at.
          const snapshotEnd = listing.metadata?.auction_end_date;
          const activeEnd = typeof snapshotEnd === 'string' && Number.isFinite(parseTs(snapshotEnd))
            ? snapshotEnd : listing.ended_at;
          const endIso = (isActive ? activeEnd : listing.sold_at || listing.ended_at) || null;
          const endLabel = isScheduled ? 'Scheduled' : isSold ? 'Sold' : (isActive ? 'Ends' : 'Ended');
          const endDate = endIso ? new Date(endIso) : null;
          const endText = isScheduled
            ? calendarDay(listing.metadata?.auction_session_days?.[0]) ?? calendarDay(endIso?.slice(0, 10))
            : endDate && Number.isFinite(endDate.getTime()) ? endDate.toLocaleDateString('en-US', {
                month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit',
              }) : null;

          return (
            <div
              key={listing.id}
              style={{
                padding: '12px',
                marginBottom: '12px',
                border: '2px solid var(--border)', background: isActive ? 'var(--surface-hover)' : 'var(--surface)'
              }}
            >
              {/* Platform Header */}
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '8px' }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                  <div style={{
                    padding: '4px 8px',
                    background: platformColor,
                    color: 'var(--surface-elevated)', fontSize: '11px',
                    fontWeight: 700
                  }}>
                    {platformName.toUpperCase()}
                  </div>
                  <div style={{
                    padding: '4px 8px',
                    background: isActive ? 'var(--accent)' : isSold ? 'var(--success)' : 'var(--text-secondary)',
                    color: 'var(--surface-elevated)', fontSize: '11px',
                    fontWeight: 700
                  }}>
                    {statusStr === 'reserve_not_met' ? 'ENDED' : listing.event_status.toUpperCase().replace(/_/g, ' ')}
                  </div>
                  {reserveNotMet && (
                    <div style={{
                      padding: '4px 8px',
                      background: 'var(--warning)',
                      color: 'var(--surface-elevated)', fontSize: '11px',
                      fontWeight: 700
                    }}>
                      RESERVE NOT MET
                    </div>
                  )}
                </div>
                <a
                  href={listing.source_url}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="button button-small"
                  style={{ fontSize: '11px' }}
                >
                  View on {platformName} →
                </a>
              </div>

              {/* Seller / Buyer */}
              {(seller || buyer) && (
                <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '8px', display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
                  {seller && (
                    <div>
                      <span style={{ fontWeight: 700 }}>Seller:</span> {seller}
                    </div>
                  )}
                  {buyer && (
                    <div>
                      <span style={{ fontWeight: 700 }}>Buyer:</span> {buyer}
                    </div>
                  )}
                </div>
              )}

              {/* Stats */}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(120px, 1fr))', gap: '12px', marginBottom: '8px' }}>
                {!isSold && !(repeatsClose && !reserveNotMet) && listing.current_price !== null && listing.current_price !== undefined && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      {reserveNotMet ? 'High Bid' : currency && !isClosed ? 'Current Bid' : 'Recorded amount'}
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700 }}>
                      {recordedAmount(listing.current_price, currency)}
                    </div>
                  </div>
                )}
                {listing.final_price && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      {currency && isSold ? 'Sold For' : 'Recorded amount'}
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700, color: 'var(--success)' }}>
                      {recordedAmount(listing.final_price, currency)}
                    </div>
                  </div>
                )}
                {/* A bid below the sale price is an earlier read, and the count came with it. */}
                {!(isSold && listing.current_price != null && Number(listing.current_price) < Number(listing.final_price)) &&
                  listing.bid_count !== null && listing.bid_count !== undefined && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      Bids
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700 }}>
                      {listing.bid_count}
                    </div>
                  </div>
                )}
                {listing.watcher_count !== null && listing.watcher_count !== undefined && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      Watchers
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700 }}>
                      {watchers == null ? 'Unrecorded' : watchers.toLocaleString()}
                    </div>
                  </div>
                )}
                {listing.view_count !== null && listing.view_count !== undefined && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      Views
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700 }}>
                      {views == null ? 'Unrecorded' : views.toLocaleString()}
                    </div>
                  </div>
                )}
                {listing.metadata?.comment_count && (
                  <div>
                    <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginBottom: '2px' }}>
                      Comments
                    </div>
                    <div style={{ fontSize: '15px', fontWeight: 700 }}>
                      {listing.metadata.comment_count}
                    </div>
                  </div>
                )}
              </div>

              {/* End Date */}
              {isActive && (
                <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginTop: '8px' }}>
                  Source read: {sourceRead ? <time dateTime={sourceRead}>{sourceRead}</time> : 'Unrecorded'}
                  {['auction_bid_snapshot', 'auction_state_snapshot'].includes(listing.metadata?.capture_kind) && ' · Auction snapshot, not an individual bid time'}
                  {hasObservation && <> · <a href={`/vehicle/${vehicleId}/observation/${observationId}`}>Retained observation</a></>}
                </div>
              )}
              {endText && (
                <div style={{ fontSize: '11px', color: 'var(--text-secondary)', marginTop: '8px' }}>
                  {endLabel}: {endText}
                </div>
              )}

              {/* Reserve Not Met Notice */}
              {reserveNotMet && (
                <div style={{
                  marginTop: '12px',
                  padding: '8px',
                  background: 'var(--warning-dim)',
                  border: '1px solid var(--warning)', fontSize: '11px'
                }}>
                  This vehicle did not meet its reserve price on {platformName}. It may be available for direct purchase.
                </div>
              )}

              {/* Features */}
              {listing.metadata?.features && listing.metadata.features.length > 0 && (
                <div style={{ marginTop: '12px' }}>
                  <div style={{ fontSize: '11px', fontWeight: 600, marginBottom: '4px' }}>
                    Highlighted Features:
                  </div>
                  <div style={{ display: 'flex', gap: '4px', flexWrap: 'wrap' }}>
                    {listing.metadata.features.map((feature: string, idx: number) => (
                      <span
                        key={idx}
                        style={{
                          padding: '2px 6px',
                          background: 'var(--surface-hover)',
                          border: '1px solid var(--border)', fontSize: '9px'
                        }}
                      >
                        {feature}
                      </span>
                    ))}
                  </div>
                </div>
              )}
            </div>
          );
        })}

        {/* Fair Play Notice */}
        <div style={{
          marginTop: '16px',
          padding: '12px',
          background: 'var(--accent-dim)',
          border: '1px solid var(--border)', fontSize: '11px',
          color: 'var(--text-secondary)'
        }}>
          <div style={{ fontWeight: 600, marginBottom: '4px' }}>Fair Play Policy:</div>
          Nuke displays external listings for transparency and doesn't compete with other platforms.
          We provide affiliate links and track attribution to ensure proper credit and commission distribution.
        </div>
      </div>
    </div>
  );
};

export default ExternalListingCard;

