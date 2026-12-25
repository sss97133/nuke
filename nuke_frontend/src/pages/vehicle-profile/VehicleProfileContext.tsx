/**
 * VehicleProfileContext — Single source of truth for vehicle profile data.
 *
 * Replaces the 36 useState hooks and 26-prop drilling pattern in VehicleProfile.tsx.
 * All data fetching happens here. Components call useVehicleProfile() to read data.
 *
 * Pattern modeled after AuthContext.tsx.
 */
import React, { createContext, useContext, useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useParams, useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { readCachedSession } from '../../utils/cachedSession';
import { useVehiclePermissions } from '../../hooks/useVehiclePermissions';
import { useAdminAccess } from '../../hooks/useAdminAccess';
import { auctionCommentStatsKey } from '../../hooks/useAuctionComments';
import { useViewHistory } from '../../hooks/useViewHistory';
import { useProfileRead } from './profileDocument';
import { relistedResult } from './relistedResult';
import { useResearchProfileOpen } from '../../hooks/useResearchProfileOpen';
import { auctionSourceUrlVariants, auctionReaderRevision, buildAuctionPulseFromExternalListings, buildAuctionPulseFromReadResult, isAuctionSettled, type AuctionPulseReads } from './buildAuctionPulse';
import { loadVehicleImpl, selectBestHeroImage, type RpcLoadResult, type TimelineReadState } from './loadVehicleData';
import { isPromoGraphic } from './imageFilterUtils';
import { resolveVehicleImages } from './resolveVehicleImages';
import { isVerifiedOwnerOf } from './ownerStatus';
import { withTimeout } from '../../lib/withTimeout';
import { resolveCurrencyCode } from '../../utils/currency';
import { useVehicleIntel } from './hooks/useVehicleIntel';
import type { VehicleIntel } from './hooks/useVehicleIntel';
import type { Vehicle, VehiclePermissions, LiveSession, AuctionPulse } from './types';
import type { HeroImageMeta } from './loadVehicleData';

// ---------------------------------------------------------------------------
// Context shape
// ---------------------------------------------------------------------------

export interface GalleryFilter {
  /** A profile topic uses indexed image areas, never proof of the selected specification. */
  field?: string;
  /** Exact image population from a gallery-backed count. Empty means no matches. */
  imageIds?: string[];
  label?: string;
  zone?: string;
  category?: string;
  tag?: string;
  dateRange?: [string, string];
}

const pendingTimelineRead: TimelineReadState = { timeline: 'pending', work: 'pending' };

interface VehicleProfileContextValue {
  // Core data
  vehicleId: string | undefined;
  vehicle: Vehicle | null;
  vehicleImages: string[];
  fallbackListingImageUrls: string[];
  timelineEvents: any[];
  timelineReadState: TimelineReadState;
  totalCommentCount: number;
  observationCount: number;

  // Intelligence
  vehicleIntel: VehicleIntel | null;
  vehicleIntelLoading: boolean;

  // Hero
  leadImageUrl: string | null;
  linkedPhoto: { vehicleId: string; url: string } | null;
  heroMeta: HeroImageMeta | null;

  // Auction
  auctionPulse: AuctionPulse | null;
  liveSession: LiveSession | null;

  // Auth & permissions
  session: any;
  permissions: VehiclePermissions;
  isRowOwner: boolean;
  isVerifiedOwner: boolean;
  hasContributorAccess: boolean;
  canEdit: boolean;
  isAdminUser: boolean;
  canTriggerProofAnalysis: boolean;
  userOwnershipClaim: any;

  // Header data
  responsibleName: string | null;
  linkedOrganizations: any[];
  auctionCurrency: string | null;

  // UI state
  loading: boolean;
  isMobile: boolean;
  isPublic: boolean;
  vehicleHeaderHeight: number;

  // Cross-column gallery filter
  galleryFilter: GalleryFilter | null;

  // Actions
  reloadVehicle: () => void;
  reloadImages: () => void;
  reloadTimeline: () => void;
  reloadLinkedOrgs: () => void;
  setIsPublic: (v: boolean) => void;
  setVehicleHeaderHeight: (h: number) => void;
  setGalleryFilter: (f: GalleryFilter | null) => void;
}

const VehicleProfileContext = createContext<VehicleProfileContextValue | null>(null);

// ---------------------------------------------------------------------------
// Hook
// ---------------------------------------------------------------------------

export function useVehicleProfile(): VehicleProfileContextValue {
  const ctx = useContext(VehicleProfileContext);
  if (!ctx) throw new Error('useVehicleProfile must be used within VehicleProfileProvider');
  return ctx;
}

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

export const VehicleProfileProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const queryClient = useQueryClient();
  const { vehicleId } = useParams<{ vehicleId: string }>();
  const navigate = useNavigate();

  // ── Core data ──
  const [loadedVehicle, setVehicle] = useState<Vehicle | null>(null);
  const [vehicleImages, setVehicleImages] = useState<string[]>([]);
  const [fallbackListingImageUrls, setFallbackListingImageUrls] = useState<string[]>([]);
  const [timelineEvents, setTimelineEvents] = useState<any[]>([]);
  const [timelineRead, setTimelineRead] = useState<{ vehicleId: string; primaryRequest: number; state: TimelineReadState } | null>(null);
  const [totalCommentCount, setTotalCommentCount] = useState(0);
  const [observationCount, setObservationCount] = useState(0);

  // ── Hero ──
  const [leadImageUrl, setLeadImageUrl] = useState<string | null>(null);
  const [heroMeta, setHeroMeta] = useState<HeroImageMeta | null>(null);
  // A completed selector (including no eligible image) owns the hero decision.
  const heroResolvedRef = React.useRef(false);
  const heroSelectionRequestRef = React.useRef(0);
  const activeVehicleIdRef = React.useRef(vehicleId);
  const vehicleLoadedForRouteRef = React.useRef<string | undefined>(undefined);
  const primaryLoadRequestRef = React.useRef(0);
  const timelineLoadRequestRef = React.useRef(0);
  const primaryLoadMountedRef = React.useRef(false);
  // Invalidate before children commit the next route, including A → B → A.
  if (activeVehicleIdRef.current !== vehicleId) {
    activeVehicleIdRef.current = vehicleId;
    vehicleLoadedForRouteRef.current = undefined;
    primaryLoadRequestRef.current += 1;
  }
  useEffect(() => {
    primaryLoadMountedRef.current = true;
    return () => {
      primaryLoadMountedRef.current = false;
      primaryLoadRequestRef.current += 1;
    };
  }, []);
  const primaryRouteLoaded = vehicleLoadedForRouteRef.current === vehicleId;
  // Existing effects and permission inputs must also see the current subject.
  const vehicle = primaryRouteLoaded ? loadedVehicle : null;
  const timelineReadState = timelineRead && timelineRead.vehicleId === vehicleId && timelineRead.primaryRequest === primaryLoadRequestRef.current
    ? timelineRead.state : pendingTimelineRead;

  // ── Auction ──
  const [auctionPulse, setAuctionPulse] = useState<AuctionPulse | null>(null);
  const currentAuctionUrlRef = useRef<string | null>(null);
  const loadedPulseRef = useRef<{ pulse: any; reads: AuctionPulseReads } | null>(null);
  useEffect(() => { currentAuctionUrlRef.current = auctionPulse?.listing_url ?? null; }, [auctionPulse?.listing_url]);
  const [liveSession, setLiveSession] = useState<LiveSession | null>(null);

  // ── Header data ──
  const [responsibleName, setResponsibleName] = useState<string | null>(null);
  const [linkedOrganizations, setLinkedOrganizations] = useState<any[]>([]);

  // ── Auth ──
  const [session, setSession] = useState<any>(() => readCachedSession());
  const [authChecked, setAuthChecked] = useState(() => readCachedSession() !== null);
  const [ownershipVerifications, setOwnershipVerifications] = useState<any[]>([]);

  // ── UI ──
  const [loading, setLoading] = useState(true);
  const [isMobile, setIsMobile] = useState(false);
  const [isPublic, setIsPublic] = useState(false);
  const [vehicleHeaderHeight, setVehicleHeaderHeight] = useState(88);
  const [galleryFilter, setGalleryFilter] = useState<GalleryFilter | null>(null);
  useEffect(() => setGalleryFilter(null), [vehicleId]);

  // ── Refs ──
  const ranBatSyncRef = useRef<string | null>(null);
  /** Tracks what the RPC provided to skip redundant queries */
  const rpcLoadedRef = useRef<RpcLoadResult>({ images: false, timeline: false, commentCount: null, observationCount: null });
  // Later omissions cannot revive a HEAD superseded by a primary count.
  const countAuthorityRevisionRef = useRef({ comments: 0, observations: 0 });

  // ── Permissions ──
  const {
    isOwner: isRowOwner,
    hasContributorAccess,
    contributorRole,
    canEdit,
  } = useVehiclePermissions(vehicleId || null, session, vehicle);
  const { isAdmin: isAdminUser } = useAdminAccess();
  const { vehicleIntel, vehicleIntelLoading } = useVehicleIntel(vehicleId);

  const userOwnershipClaim = useMemo(() => {
    const uid = session?.user?.id;
    if (!uid) return null;
    return (ownershipVerifications || []).find((v: any) => v?.user_id === uid) || null;
  }, [ownershipVerifications, session?.user?.id]);

  // Verified ownership belongs to the signed-in person the record or an approved claim names, never to every reader of a flagged vehicle.
  const isVerifiedOwner = isVerifiedOwnerOf(vehicle, session?.user?.id, userOwnershipClaim);

  const isDbUploader = Boolean(session?.user?.id && vehicle?.uploaded_by === session.user.id);
  const canTriggerProofAnalysis = Boolean(isRowOwner || isVerifiedOwner || hasContributorAccess || isAdminUser);

  const permissions: VehiclePermissions = {
    isVerifiedOwner: Boolean(isVerifiedOwner),
    hasContributorAccess: Boolean(hasContributorAccess),
    contributorRole: contributorRole ? String(contributorRole) : null,
    isDbUploader: Boolean(isDbUploader),
  };

  // ── Data fetching ──

  const loadVehicle = useCallback(async () => {
    if (!vehicleId || !primaryLoadMountedRef.current || activeVehicleIdRef.current !== vehicleId) return;
    const request = ++primaryLoadRequestRef.current;
    let timelineRequest = ++timelineLoadRequestRef.current;
    const isCurrent = () => activeVehicleIdRef.current === vehicleId && primaryLoadRequestRef.current === request;
    const isCurrentTimeline = () => isCurrent() && timelineLoadRequestRef.current === timelineRequest;
    setTimelineRead({ vehicleId, primaryRequest: request, state: pendingTimelineRead });
    const resetPrimaryState = () => {
      setVehicle(null);
      setVehicleImages([]);
      setFallbackListingImageUrls([]);
      setTimelineEvents([]);
      setAuctionPulse(null);
      setTotalCommentCount(0);
      setObservationCount(0);
      setIsPublic(false);
      setLeadImageUrl(null);
      setHeroMeta(null);
    };
    if (vehicleLoadedForRouteRef.current !== vehicleId) resetPrimaryState();
    const heroRequest = ++heroSelectionRequestRef.current;
    heroResolvedRef.current = false;
    rpcLoadedRef.current = { images: false, timeline: false, commentCount: null, observationCount: null };
    const rpcResult = await loadVehicleImpl({
      vehicleId,
      session,
      leadImageUrl,
      supabase,
      navigate: (path, options) => { if (isCurrent()) navigate(path, options); },
      ranBatSyncRef,
      setLoading: (value) => { if (isCurrent()) setLoading(value); },
      setVehicle: (row) => {
        if (!isCurrent()) return;
        vehicleLoadedForRouteRef.current = vehicleId;
        if (row) setVehicle(row);
        else resetPrimaryState();
      },
      setIsPublic: (value) => { if (isCurrent()) setIsPublic(value); },
      setLeadImageUrl: (url) => {
        if (isCurrent() && !heroResolvedRef.current) setLeadImageUrl(url);
      },
      setVehicleImages: (urls) => {
        if (isCurrent()) setVehicleImages(urls);
      },
      setTimelineEvents: (next) => {
        if (isCurrentTimeline()) setTimelineEvents(prev => !isCurrentTimeline() ? prev : typeof next === 'function' ? next(prev) : next);
      },
      onTimelineRead: (state) => {
        if (!isCurrent()) return;
        // A completed primary batch supersedes supplementary reads started while it was pending.
        timelineRequest = ++timelineLoadRequestRef.current;
        setTimelineRead(prev => isCurrentTimeline() ? { vehicleId, primaryRequest: request, state } : prev);
      },
      setAuctionPulse: (next, reads) => {
        if (isCurrent() && reads) {
          loadedPulseRef.current = { pulse: next, reads };
          // The load has just counted this listing's comments; the header's count starts from that answer.
          const commentCount = reads.comments[0]?.count;
          if (typeof commentCount === 'number') queryClient.setQueryData(auctionCommentStatsKey(vehicleId, next.listing_url), { commentCount });
        }
        if (isCurrent()) setAuctionPulse(prev => !isCurrent() ? prev : typeof next === 'function' ? next(prev) : next);
      },
    });
    if (!isCurrent()) return;
    rpcLoadedRef.current = rpcResult;
    // Use RPC stats for counts if available
    if (rpcResult.commentCount !== null) {
      countAuthorityRevisionRef.current.comments += 1;
      setTotalCommentCount(rpcResult.commentCount);
    }
    if (rpcResult.observationCount !== null) {
      countAuthorityRevisionRef.current.observations += 1;
      setObservationCount(rpcResult.observationCount);
    }
    // If RPC didn't provide timeline, load it separately
    if (!rpcResult.timeline) {
      loadTimelineEvents();
    }
    // Hero selection runs in exactly one place per load: here when the RPC
    // delivered the complete image set, otherwise inside loadVehicleImages
    // (which runs whenever rpcResult.images is false). Running it in both
    // paths duplicated the 60-row candidate query on every profile load.
    if (rpcResult.images) {
      selectBestHeroImage(vehicleId, supabase).then((result) => {
        if (!isCurrent() || heroSelectionRequestRef.current !== heroRequest) return;
        setLeadImageUrl(result?.url || null);
        setHeroMeta(result?.meta || null);
        heroResolvedRef.current = true;
      }).catch(() => {
        if (!isCurrent() || heroSelectionRequestRef.current !== heroRequest) return;
        setLeadImageUrl(null);
        setHeroMeta(null);
        heroResolvedRef.current = true;
      });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicleId, session, navigate]);

  const loadVehicleImages = useCallback(async () => {
    if (!vehicle?.id || activeVehicleIdRef.current !== vehicleId ||
      vehicleLoadedForRouteRef.current !== vehicleId) return;
    const heroRequest = ++heroSelectionRequestRef.current;
    const isCurrent = () => activeVehicleIdRef.current === vehicleId &&
      heroSelectionRequestRef.current === heroRequest;
    const result = await resolveVehicleImages(vehicle.id);
    if (!isCurrent()) return;
    setVehicleImages(result.urls);
    try {
      const heroResult = await selectBestHeroImage(vehicle.id, supabase, result.leadUrl);
      if (!isCurrent()) return;
      setLeadImageUrl(heroResult?.url || null);
      setHeroMeta(heroResult?.meta || null);
      heroResolvedRef.current = true;
    } catch {
      if (!isCurrent()) return;
      setLeadImageUrl(null);
      setHeroMeta(null);
      heroResolvedRef.current = true;
    }
  }, [vehicle?.id, vehicleId]);

  const loadTimelineEvents = useCallback(async () => {
    if (!vehicleId || !primaryLoadMountedRef.current || activeVehicleIdRef.current !== vehicleId) return;
    const request = primaryLoadRequestRef.current;
    const timelineRequest = ++timelineLoadRequestRef.current;
    const isCurrent = () => activeVehicleIdRef.current === vehicleId && primaryLoadRequestRef.current === request &&
      timelineLoadRequestRef.current === timelineRequest;
    if (isCurrent()) setTimelineRead({ vehicleId, primaryRequest: request, state: pendingTimelineRead });
    try {
      // Load timeline_events + work_sessions in parallel. image_sets is
      // supplementary and slow for anon (measured 15s/500 against the anon
      // statement_timeout) — it merges in asynchronously below and must
      // never gate the timeline paint.
      const imageSetsPromise = supabase
        .from('image_sets')
        .select('id, name, session_start, session_end, session_duration_minutes, metadata, event_date')
        .eq('vehicle_id', vehicleId)
        .order('session_start', { ascending: false });
      const [tlResult, wsResult] = await withTimeout(Promise.all([
        supabase
          .from('timeline_events')
          .select('*')
          .eq('vehicle_id', vehicleId)
          .order('event_date', { ascending: false })
          .limit(200),
        supabase
          .from('work_sessions')
          .select('id, session_date, title, work_type, image_count, duration_minutes, total_parts_cost, work_description, status, total_labor_cost, total_job_cost, session_type')
          // Communication-derived sessions (imessage threads, optimistic backfill) are
          // context, not build labor — exclude them so the timeline shows real work only
          // and build-hours stop inflating (e.g. K2500 5,009h was 4,860h of texting).
          .eq('vehicle_id', vehicleId)
          .or('session_type.is.null,session_type.not.in.(imessage_sync,baseline_backfill)')
          .order('session_date', { ascending: false }),
      ]), 10000, 'loadTimelineEvents');

      const events: any[] = [];
      const timelineReady = !tlResult.error && Array.isArray(tlResult.data);
      const workReady = !wsResult.error && Array.isArray(wsResult.data);
      if (timelineReady) events.push(...tlResult.data);

      // Convert work_sessions to timeline event shape and merge
      if (workReady) {
        for (const ws of wsResult.data) {
          // Add as a work_session event type so BarcodeTimeline can render it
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

      // Sort by event_date descending
      const sortByDateDesc = (arr: any[]) => arr.sort((a: any, b: any) => {
        const da = a.event_date || a.session_date || '';
        const db = b.event_date || b.session_date || '';
        return db.localeCompare(da);
      });
      if (!isCurrent()) return;
      setTimelineEvents(prev => isCurrent() ? sortByDateDesc(events) : prev);
      setTimelineRead(prev => isCurrent() ? { vehicleId, primaryRequest: request, state: {
        timeline: timelineReady ? 'ready' : 'unavailable', work: workReady ? 'ready' : 'unavailable',
      } } : prev);

      // Convert image_sets to timeline event shape and merge when it lands.
      void Promise.resolve(imageSetsPromise.then((isResult: any) => {
        if (!isCurrent() || isResult.error || !Array.isArray(isResult.data) || isResult.data.length === 0) return;
        const sessionEvents = isResult.data.map((s: any) => ({
          id: s.id,
          vehicle_id: vehicleId,
          event_date: s.event_date || (s.session_start ? s.session_start.slice(0, 10) : null),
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
          if (!isCurrent()) return prev;
          const have = new Set((prev || []).map((e: any) => e.id));
          return sortByDateDesc([...(prev || []), ...sessionEvents.filter((e: any) => !have.has(e.id))]);
        });
      })).catch(() => { /* supplementary */ });
    } catch {
      if (isCurrent()) setTimelineRead(prev => isCurrent() ? { vehicleId, primaryRequest: request,
        state: { timeline: 'unavailable', work: 'unavailable' } } : prev);
    }
  }, [vehicleId]);

  const loadTotalCommentCount = useCallback(async (isCurrent: () => boolean) => {
    if (!vehicleId) return;
    const authorityRevision = countAuthorityRevisionRef.current.comments;
    try {
      const { count } = await supabase
        .from('vehicle_comments_unified')
        .select('comment_id', { count: 'exact', head: true })
        .eq('vehicle_id', vehicleId);
      if (isCurrent() && rpcLoadedRef.current.commentCount === null &&
        countAuthorityRevisionRef.current.comments === authorityRevision && count !== null) setTotalCommentCount(count);
    } catch { /* ignore */ }
  }, [vehicleId]);

  const loadOwnershipVerifications = useCallback(async () => {
    if (!vehicleId) return;
    try {
      const { data } = await supabase
        .from('ownership_verifications')
        .select('*')
        .eq('vehicle_id', vehicleId);
      if (data) setOwnershipVerifications(data);
    } catch { /* ignore */ }
  }, [vehicleId]);

  const loadLiveSession = useCallback(async () => {
    // 2026-05-24 dead-query-sweep: live_sessions table is not deployed (404).
    // No-op until the live-streaming feature ships. The setLiveSession(null)
    // default is already set in state init.
    setLiveSession(null);
  }, []);

  const loadResponsible = useCallback(async () => {
    if (!vehicle) return;
    try {
      const origin = String(vehicle?.profile_origin || '');
      const isImportedProfile = Boolean(
        vehicle?.origin_organization_id &&
        (vehicle?.origin_metadata?.automated_import === true ||
         vehicle?.origin_metadata?.no_user_uploader === true ||
         !vehicle?.uploaded_by ||
         ['dropbox_import', 'url_scraper', 'api_import', 'organization_import', 'classic_com_indexing'].includes(origin))
      );
      if (isImportedProfile && vehicle?.origin_organization_id) {
        const { data: orgData, error: orgError } = await supabase
          .from('businesses').select('business_name').eq('id', vehicle.origin_organization_id).maybeSingle();
        if (!orgError && orgData?.business_name) { setResponsibleName(orgData.business_name); return; }
        setResponsibleName('Imported');
        return;
      }
      if (!vehicle?.uploaded_by) return;
      const { data, error } = await supabase
        .from('profiles').select('username, full_name').eq('id', vehicle.uploaded_by).maybeSingle();
      if (!error && data) setResponsibleName(data.full_name || data.username || null);
    } catch { /* ignore */ }
  }, [vehicle?.id, vehicle?.profile_origin, vehicle?.origin_organization_id, vehicle?.uploaded_by]);

  const loadLinkedOrgs = useCallback(async () => {
    if (!vehicle?.id) return;
    try {
      const { data, error } = await supabase
        .from('organization_vehicles')
        .select('id, organization_id, relationship_type, auto_tagged, gps_match_confidence, status, businesses!inner (id, business_name, business_type, city, state, logo_url)')
        .eq('vehicle_id', vehicle.id)
        .in('status', ['active', 'sold', 'pending', 'past', 'archived'])
        .not('user_rejected', 'is', true);
      if (error) { setLinkedOrganizations([]); return; }
      const enriched = (data || []).map((ov: any) => ({
        id: ov.id, organization_id: ov.organization_id, relationship_type: ov.relationship_type,
        auto_tagged: ov.auto_tagged, gps_match_confidence: ov.gps_match_confidence, status: ov.status,
        business_name: ov.businesses?.business_name || 'Unknown org', business_type: ov.businesses?.business_type,
        city: ov.businesses?.city, state: ov.businesses?.state, logo_url: ov.businesses?.logo_url,
      }));
      // De-dupe by org, keep most relevant (active > sold > pending > past > archived)
      const rank = (s: any) => { const v = String(s || '').toLowerCase(); return v === 'active' ? 0 : v === 'sold' ? 1 : v === 'pending' ? 2 : v === 'past' ? 3 : v === 'archived' ? 4 : 5; };
      const byOrg = new Map<string, any>();
      for (const link of enriched) {
        const orgId = String(link.organization_id || '');
        if (!orgId) continue;
        const existing = byOrg.get(orgId);
        if (!existing) { byOrg.set(orgId, link); continue; }
        const nr = rank(link.status), pr = rank(existing.status);
        if (nr < pr || (nr === pr && existing.auto_tagged && !link.auto_tagged)) byOrg.set(orgId, link);
      }
      setLinkedOrganizations(Array.from(byOrg.values()));
    } catch { setLinkedOrganizations([]); }
  }, [vehicle?.id]);

  const auctionCurrency = useMemo(() => {
    const v: any = vehicle as any;
    const externalListing = v?.vehicle_events?.[0] ?? v?.external_listings?.[0];
    const pulseMeta = (auctionPulse as any)?.metadata;
    return resolveCurrencyCode(
      (auctionPulse as any)?.currency_code,
      pulseMeta?.currency, pulseMeta?.currency_code, pulseMeta?.currencyCode,
      pulseMeta?.price_currency, pulseMeta?.priceCurrency,
      externalListing?.currency, externalListing?.currency_code, externalListing?.price_currency,
      externalListing?.metadata?.currency, externalListing?.metadata?.currency_code,
      externalListing?.metadata?.currencyCode, externalListing?.metadata?.price_currency,
      externalListing?.metadata?.priceCurrency,
      v?.origin_metadata?.currency, v?.origin_metadata?.currency_code,
      v?.origin_metadata?.price_currency, v?.origin_metadata?.priceCurrency,
      v?.origin_metadata?.priceCurrencyCode,
    );
  }, [vehicle, auctionPulse]);

  // ── Auth bootstrap ──

  useEffect(() => {
    const checkAuth = async () => {
      const { data: { session: s } } = await supabase.auth.getSession();
      setSession(s);
      setAuthChecked(true);
      // Admin status is handled by useAdminAccess() hook via React Query — no separate call needed
    };
    checkAuth();
  }, []);

  useEffect(() => {
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, s) => setSession(s));
    return () => subscription.unsubscribe();
  }, []);

  // ── View history tracking ──
  useResearchProfileOpen(vehicle?.is_public === true && !vehicle.deleted_at && !vehicle.merged_into_vehicle_id ? vehicle.id : null);
  const { recordView: _recordView, endView: _endView } = useViewHistory();
  useEffect(() => {
    if (!vehicleId) return;
    _recordView(vehicleId, 'profile');
    return () => { _endView(vehicleId); };
  }, [vehicleId]); // eslint-disable-line react-hooks/exhaustive-deps

  // ── Initial data load ──

  useEffect(() => {
    if (!vehicleId || !authChecked) return;
    loadVehicle(); // loadTimelineEvents is now called inside loadVehicle (conditional on RPC)
    loadOwnershipVerifications();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicleId, authChecked]);

  useEffect(() => {
    if (!vehicle?.id) return;
    let countReadCancelled = false;
    const isCurrentCountRead = () => !countReadCancelled && activeVehicleIdRef.current === vehicleId &&
      vehicleLoadedForRouteRef.current === vehicleId;
    // Only load images if RPC didn't already provide them (saves ~1 query + hero selection)
    if (!rpcLoadedRef.current.images) {
      loadVehicleImages();
    }
    // Only load comment count if RPC didn't provide it
    if (rpcLoadedRef.current.commentCount === null) {
      loadTotalCommentCount(isCurrentCountRead);
    }
    loadResponsible();
    // Defer non-critical queries — these aren't needed for initial render
    const deferTimer = setTimeout(() => {
      loadLiveSession();
      loadLinkedOrgs();
      if (isCurrentCountRead() && rpcLoadedRef.current.observationCount === null) {
        const authorityRevision = countAuthorityRevisionRef.current.observations;
        supabase
          .from('vehicle_observations')
          .select('id', { count: 'exact', head: true })
          .eq('vehicle_id', vehicle!.id)
          .then(({ count }: { count: number | null }) => {
            if (isCurrentCountRead() && rpcLoadedRef.current.observationCount === null &&
              countAuthorityRevisionRef.current.observations === authorityRevision && count !== null) setObservationCount(count);
          });
      }
    }, 500); // 500ms defer for non-critical data
    return () => { countReadCancelled = true; clearTimeout(deferTimer); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicle?.id]);

  // ── Mobile detection ──

  useEffect(() => {
    const check = () => setIsMobile(window.innerWidth < 768);
    check();
    window.addEventListener('resize', check);
    return () => window.removeEventListener('resize', check);
  }, []);

  // ── Realtime subscriptions ──

  useEffect(() => {
    if (!vehicle?.id) return;
    const id = vehicle.id;
    // Debounce realtime refetches: the photo pipeline updates each image row
    // 2-3 times (pending → processing → completed), so a batch upload fires
    // hundreds of events. Trailing-edge debounce collapses them into one
    // refetch per quiet period instead of one full gallery fetch per event.
    const timers: Record<string, ReturnType<typeof setTimeout>> = {};
    const debounced = (key: string, fn: () => void, ms = 1500) => {
      if (timers[key]) clearTimeout(timers[key]);
      timers[key] = setTimeout(fn, ms);
    };
    const channel = supabase
      .channel(`vp-ctx:${id}`)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'vehicles', filter: `id=eq.${id}` }, () => debounced('vehicle', loadVehicle))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'vehicle_images', filter: `vehicle_id=eq.${id}` }, () => debounced('images', loadVehicleImages))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'timeline_events', filter: `vehicle_id=eq.${id}` }, () => debounced('timeline', loadTimelineEvents))
      .subscribe();
    return () => {
      Object.values(timers).forEach(clearTimeout);
      supabase.removeChannel(channel);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicle?.id]);

  // ── Auction pulse while live: a 30 s read of this vehicle's episodes ──
  // vehicle_events left the supabase_realtime publication on 2026-11-09: decoding every ingest write for Realtime was
  // the database's costliest statement (realtime.list_changes, ~460 s/h). An open profile with a live lot re-reads its
  // episodes every 30 s while visible and applies them as the subscription did.

  const auctionLiveRef = useRef(false);
  useEffect(() => {
    const end = Date.parse(String(auctionPulse?.end_date ?? ''));
    auctionLiveRef.current = Number.isFinite(end) ? end > Date.now() : ['active', 'live'].includes(String(auctionPulse?.listing_status ?? ''));
  }, [auctionPulse?.end_date, auctionPulse?.listing_status]);

  useEffect(() => {
    if (!vehicle?.id) return;
    const vehicleIdForFilter = vehicle.id;
    let cancelled = false;

    let lastRevision: string | null = null;
    let readerRefresh: ReturnType<typeof setTimeout> | null = null;
    const refreshReaders = (row: any) => {
      const revision = auctionReaderRevision(row);
      if (revision === lastRevision) return;
      lastRevision = revision;
      // A recovery batch can publish many rows. Flush once per second without
      // postponing forever while bids/comments keep arriving.
      if (readerRefresh) return;
      readerRefresh = setTimeout(() => {
        readerRefresh = null;
        for (const key of ['vehicle-price-facts', 'auction-sequence', 'vehicle-comments-unified',
          'auction-comments', 'auction-comment-stats', 'auction-episode-evidence']) {
          void queryClient.invalidateQueries({ queryKey: [key, vehicleIdForFilter] });
        }
      }, 1000);
    };

    const applyRow = (row: any) => {
      const currentUrl = currentAuctionUrlRef.current;
      if (currentUrl && row.source_url && row.source_url.replace(/\/$/, '') !== currentUrl.replace(/\/$/, '')) return;

      const merged = buildAuctionPulseFromExternalListings([row], vehicleIdForFilter);
      if (merged) setAuctionPulse((prev: any) => {
        if (prev?.updated_at && merged.updated_at && Date.parse(merged.updated_at) < Date.parse(prev.updated_at)) return prev;
        return { ...(prev || {}), ...merged };
      });
      if (merged) refreshReaders(row);
    };

    const poll = async () => {
      if (!auctionLiveRef.current || document.visibilityState !== 'visible') return;
      const { data } = await supabase
        .from('vehicle_events')
        .select('source_platform, source_url, event_type, event_status, ended_at, current_price, bid_count, watcher_count, view_count, final_price, sold_at, metadata, updated_at')
        .is('duplicate_of_event_id', null)
        .eq('vehicle_id', vehicleIdForFilter)
        .order('updated_at', { ascending: false })
        .limit(20);
      if (cancelled || !data?.length) return;
      const currentUrl = currentAuctionUrlRef.current?.replace(/\/$/, '');
      const row = (currentUrl && data.find((r: any) => String(r.source_url ?? '').replace(/\/$/, '') === currentUrl)) || data[0];
      applyRow(row);
    };
    const id = window.setInterval(() => { void poll(); }, 30_000);

    return () => {
      cancelled = true;
      window.clearInterval(id);
      if (readerRefresh) clearTimeout(readerRefresh);
    };
  }, [vehicle?.id, queryClient]);

  // ── Auction pulse polling (60s, until the lot is settled) ──

  useEffect(() => {
    if (!vehicle?.id) return;
    if (!auctionPulse?.listing_url) return;

    let cancelled = false;
    let settled = false;

    const refreshAuctionPulse = async (loaded?: AuctionPulseReads) => {
      try {
        const result = loaded ? loaded.events : await supabase
          .from('vehicle_events')
          .select('source_platform, source_url, event_type, event_status, ended_at, current_price, currency_code, bid_count, watcher_count, view_count, final_price, sold_at, metadata, updated_at')
          .is('duplicate_of_event_id', null)
          .eq('vehicle_id', vehicle!.id)
          .eq('source_url', auctionPulse?.listing_url || '')
          .order('updated_at', { ascending: false })
          .limit(20);

        const merged = buildAuctionPulseFromReadResult(result, vehicle!.id);
        if (cancelled) return;
        if (!merged) {
          setAuctionPulse(null);
          return;
        }
        const platform = String((merged as any)?.platform || auctionPulse?.platform || '');
        const listingUrl = String((merged as any)?.listing_url || '');
        if (!listingUrl) { setAuctionPulse(null); return; }

        let commentCount: number | null =
          typeof (merged as any)?.comment_count === 'number'
            ? (merged as any).comment_count
            : (typeof auctionPulse?.comment_count === 'number' ? auctionPulse.comment_count : null);
        let lastBidAt: string | null = (auctionPulse as any)?.last_bid_at || null;
        let lastCommentAt: string | null = (auctionPulse as any)?.last_comment_at || null;

        try {
          const [cCount, lastBid, lastComment, lastSeller] = loaded ? loaded.comments : await Promise.all([
            commentCount === null
              ? supabase.from('auction_comments').select('id,canonical:auction_events_canonical(id)', { count: 'exact', head: true }).or('auction_event_id.is.null,canonical.not.is.null').eq('vehicle_id', vehicle!.id).in('source_url', auctionSourceUrlVariants(listingUrl)).or('bid_amount.is.null,comment_type.neq.bid')
              : Promise.resolve({ count: commentCount } as any),
            supabase.from('auction_comments').select('posted_at, author_username,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null').eq('vehicle_id', vehicle!.id).in('source_url', auctionSourceUrlVariants(listingUrl))
              .not('bid_amount', 'is', null).order('posted_at', { ascending: false }).limit(1).maybeSingle(),
            supabase.from('auction_comments').select('posted_at,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null').eq('vehicle_id', vehicle!.id).in('source_url', auctionSourceUrlVariants(listingUrl))
              .or('bid_amount.is.null,comment_type.neq.bid').order('posted_at', { ascending: false }).limit(1).maybeSingle(),
            supabase.from('auction_comments').select('author_username,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null').eq('vehicle_id', vehicle!.id).in('source_url', auctionSourceUrlVariants(listingUrl))
              .eq('is_seller', true).order('posted_at', { ascending: false }).limit(1).maybeSingle(),
          ]);

          settled = isAuctionSettled(merged) && ![cCount, lastBid, lastComment, lastSeller].some((read: any) => read?.error);
          if (commentCount === null) commentCount = typeof (cCount as any)?.count === 'number' ? (cCount as any).count : null;
          lastBidAt = (lastBid as any)?.data?.posted_at || lastBidAt;
          lastCommentAt = (lastComment as any)?.data?.posted_at || lastCommentAt;
          const winnerName = String((lastBid as any)?.data?.author_username || '').trim() || null;
          const sellerUsername = String((lastSeller as any)?.data?.author_username || '').trim() || null;
          if (!cancelled) {
            setAuctionPulse((prev: any) => ({
              ...(prev || {}),
              winner_name: winnerName ?? (prev?.winner_name ?? null),
              seller_username: sellerUsername ?? (prev?.seller_username ?? null),
            }));
          }
        } catch { /* ignore telemetry failures */ }

        if (!cancelled) {
          setAuctionPulse({
            platform,
            listing_url: listingUrl,
            listing_status: String((merged as any)?.listing_status || auctionPulse?.listing_status || ''),
            end_date: (merged as any)?.end_date ?? auctionPulse?.end_date ?? null,
            current_bid: typeof (merged as any)?.current_bid === 'number' ? (merged as any).current_bid : (auctionPulse?.current_bid ?? null),
            final_price: (merged as any)?.final_price ?? null,
            sold_at: (merged as any)?.sold_at ?? null,
            bid_count: typeof (merged as any)?.bid_count === 'number' ? (merged as any).bid_count : (auctionPulse?.bid_count ?? null),
            watcher_count: typeof (merged as any)?.watcher_count === 'number' ? (merged as any).watcher_count : (auctionPulse?.watcher_count ?? null),
            view_count: typeof (merged as any)?.view_count === 'number' ? (merged as any).view_count : (auctionPulse?.view_count ?? null),
            comment_count: commentCount,
            last_bid_at: lastBidAt,
            last_comment_at: lastCommentAt,
            updated_at: (merged as any)?.updated_at ?? auctionPulse?.updated_at ?? null,
            currency_code: (merged as any)?.currency_code ?? null,
            source_observed_at: (merged as any)?.source_observed_at ?? null,
            metadata: (merged as any)?.metadata ?? (auctionPulse as any)?.metadata ?? null,
            winner_name: (auctionPulse as any)?.winner_name ?? null,
            seller_username: (auctionPulse as any)?.seller_username ?? null,
          } as any);
        }
      } catch { /* ignore refresh failures */ }
    };

    // The load that set this very pulse object has just read the listing: use its answers instead of asking
    // again. Any other pulse (a failed or partial load, a synced or live update) is read at once.
    const loaded = loadedPulseRef.current;
    loadedPulseRef.current = null;
    refreshAuctionPulse(loaded?.pulse === auctionPulse ? loaded?.reads : undefined);
    const id = window.setInterval(() => {
      if (settled || document.visibilityState !== 'visible') return;
      refreshAuctionPulse();
    }, 60000);

    return () => { cancelled = true; window.clearInterval(id); };
  }, [vehicle?.id, auctionPulse?.listing_url]);

  // A tracker can legitimately have no gallery of its own. Wait for
  // the same addressed result as the header before trying a network
  // fallback. The selected photograph stays on the linked car.
  const trackerKey = vehicle?.id && vehicle.id === vehicleId && vehicle.vin == null &&
    vehicle.listing_url?.includes('bringatrailer.com/listing/') ? vehicle.id : undefined;
  const trackerRead = useProfileRead(trackerKey);
  const trackerPending = !!trackerKey && (trackerRead.isPending || trackerRead.isFetching);
  const close = trackerKey && !trackerRead.isError && !trackerPending
    ? relistedResult(trackerRead.data, vehicle, auctionPulse) : null;
  const linkedCar = close && close.car !== trackerKey ? close.car : null;
  const linkedSubject = !leadImageUrl && vehicleImages.length === 0 && linkedCar
    ? JSON.stringify([trackerKey, linkedCar, session?.user?.id ?? null]) : null;
  const [preview, setPreview] = useState<{ subject: string; url: string } | null>(null);
  useEffect(() => {
    setPreview(null);
    if (!linkedSubject || !linkedCar) return;
    let cancelled = false;
    selectBestHeroImage(linkedCar, supabase).then(image => {
      if (!cancelled && image?.url) setPreview({ subject: linkedSubject, url: image.url });
    }).catch(() => { /* Keep the vehicle history link if no image can be read. */ });
    return () => { cancelled = true; };
  }, [linkedCar, linkedSubject]);
  const linkedPhoto = useMemo(() => linkedSubject && linkedCar && preview?.subject === linkedSubject
    ? { vehicleId: linkedCar, url: preview.url } : null, [linkedCar, linkedSubject, preview]);

  // ── Fallback listing images (BaT/C&B vehicles with no DB images) ──

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        if (!vehicle?.id) return;
        const hasDbImages = vehicleImages.length > 0;
        if (hasDbImages) {
          if (fallbackListingImageUrls.length > 0) setFallbackListingImageUrls([]);
          return;
        }
        if (trackerPending || linkedCar) return;
        const origin = String((vehicle as any)?.profile_origin || '');
        const discoveryUrl = String((vehicle as any)?.discovery_url || '');
        const listingUrl =
          String((auctionPulse as any)?.listing_url || '').trim() ||
          discoveryUrl ||
          String((vehicle as any)?.bat_auction_url || '').trim() ||
          String((vehicle as any)?.listing_url || '').trim();
        const isBat = origin === 'bat_import' || listingUrl.includes('bringatrailer.com/listing/');
        const isCarsAndBids = listingUrl.includes('carsandbids.com/auctions/');
        if (!isBat && !isCarsAndBids) return;
        if (fallbackListingImageUrls.length > 0) return;

        const cacheKey = isCarsAndBids
          ? `carsandbids_fallback_images_${vehicle.id}`
          : `bat_fallback_images_${vehicle.id}`;

        const filterNonPhotoUrls = (arr: string[]): string[] => {
          const urls = Array.isArray(arr) ? arr : [];
          const keep = urls.filter((rawUrl) => {
            const raw = String(rawUrl || '').trim();
            if (!raw || !raw.startsWith('http')) return false;
            const s = raw.toLowerCase();
            if (s.includes('gstatic.com/faviconv2')) return false;
            if (s.includes('favicon.ico') || s.includes('/favicon')) return false;
            if (s.includes('apple-touch-icon')) return false;
            if (s.endsWith('.ico')) return false;
            if (s.includes('bringatrailer.com/wp-content/uploads/')) {
              if (s.includes('qotw') || s.includes('winner-template') || s.includes('weekly-weird') ||
                  s.includes('mile-marker') || s.includes('podcast') || s.includes('merch') ||
                  s.includes('dec-merch') || s.includes('podcast-graphic') ||
                  s.includes('site-post-') || s.includes('thumbnail-template') ||
                  s.includes('screenshot-') || s.includes('countries/') ||
                  s.includes('themes/') || s.includes('assets/img/') ||
                  /\/web-\d{3,}-/i.test(s)) {
                return false;
              }
            }
            try {
              const u = new URL(raw);
              const sizeParam = u.searchParams.get('size') || u.searchParams.get('sz') || u.searchParams.get('w') || u.searchParams.get('width');
              if (sizeParam) {
                const n = Number(String(sizeParam).replace(/[^0-9.]/g, ''));
                if (Number.isFinite(n) && n > 0 && n <= 64) return false;
              }
            } catch { /* ignore */ }
            return true;
          });
          return keep.length > 0 ? keep : urls;
        };
        const firstPhotograph = (arr: string[]): string | undefined =>
          arr.find((url) => !isPromoGraphic(url)) || arr[0];

        // Check localStorage cache first
        try {
          const cached = typeof window !== 'undefined' ? window.localStorage.getItem(cacheKey) : null;
          if (cached) {
            const parsed = JSON.parse(cached);
            if (Array.isArray(parsed) && parsed.length > 0) {
              const urls = filterNonPhotoUrls(parsed.filter((u: any) => typeof u === 'string' && u.startsWith('http')));
              if (urls.length > 0) {
                setFallbackListingImageUrls(urls);
                {
                  const photo = firstPhotograph(urls);
                  if (!leadImageUrl && !heroResolvedRef.current && photo) setLeadImageUrl(photo);
                }
                return;
              }
            }
          }
        } catch { /* ignore */ }

        if (isCarsAndBids) {
          try {
            const { data: listings } = await supabase
              .from('vehicle_events')
              .select('metadata')
              .is('duplicate_of_event_id', null)
              .eq('vehicle_id', vehicle.id)
              .eq('source_url', listingUrl)
              .order('updated_at', { ascending: false })
              .limit(5);
            if (cancelled) return;
            const meta = Array.isArray(listings) && listings.length > 0 ? (listings[0] as any)?.metadata : null;
            const images: string[] =
              (Array.isArray(meta?.image_urls) ? meta.image_urls : null) ||
              (Array.isArray(meta?.images) ? meta.images : null) || [];
            const filtered = filterNonPhotoUrls(images);
            if (filtered.length > 0) {
              setFallbackListingImageUrls(filtered);
              try { window.localStorage.setItem(cacheKey, JSON.stringify(filtered.slice(0, 250))); } catch { /* ignore */ }
              {
                const photo = firstPhotograph(filtered);
                if (!leadImageUrl && !heroResolvedRef.current && photo) setLeadImageUrl(photo);
              }
            }
          } catch { /* ignore */ }
          return;
        }

        if (!isBat || !listingUrl.includes('bringatrailer.com/listing/')) return;
        const { data, error } = await supabase.functions.invoke('simple-scraper', {
          body: { url: listingUrl },
        });
        if (cancelled) return;
        if (error) throw error;
        const images: string[] =
          (data?.success && Array.isArray(data?.data?.images) ? data.data.images : null) ||
          (Array.isArray(data?.images) ? data.images : null) || [];
        const filtered = filterNonPhotoUrls(images);
        if (filtered.length > 0) {
          setFallbackListingImageUrls(filtered);
          try { window.localStorage.setItem(cacheKey, JSON.stringify(filtered.slice(0, 250))); } catch { /* ignore */ }
          {
                const photo = firstPhotograph(filtered);
                if (!leadImageUrl && !heroResolvedRef.current && photo) setLeadImageUrl(photo);
              }
        }
      } catch { /* ignore */ }
    })();
    return () => { cancelled = true; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicle?.id, (vehicle as any)?.profile_origin, (vehicle as any)?.discovery_url,
    trackerPending, linkedCar,
    (vehicle as any)?.bat_auction_url, (vehicle as any)?.listing_url, auctionPulse?.listing_url, vehicleImages.length]);

  // ── Event listeners ──

  useEffect(() => {
    if (!vehicleId) return;
    const imageHandler = (e: any) => {
      const vid = e?.detail?.vehicleId;
      if (vid && vid !== vehicleId) return;
      loadVehicleImages();
      loadTimelineEvents();
    };
    const timelineHandler = (e: any) => {
      const vid = e?.detail?.vehicleId;
      if (vid && vid !== vehicleId) return;
      loadTimelineEvents();
    };
    const eventsCreatedHandler = (e: any) => {
      const vid = e?.detail?.vehicleId;
      if (vid && vid === vehicleId) loadTimelineEvents();
    };
    window.addEventListener('vehicle_images_updated', imageHandler);
    window.addEventListener('timeline_updated', timelineHandler);
    window.addEventListener('timeline_events_created', eventsCreatedHandler as any);
    return () => {
      window.removeEventListener('vehicle_images_updated', imageHandler);
      window.removeEventListener('timeline_updated', timelineHandler);
      window.removeEventListener('timeline_events_created', eventsCreatedHandler as any);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicleId]);

  // ── Post-load side effects ──

  useEffect(() => {
    if (!vehicle?.id) return;
    // Record view (fire-and-forget)
    void Promise.resolve(supabase.from('vehicle_views').insert({ vehicle_id: vehicle.id, user_id: session?.user?.id || null, viewed_at: new Date().toISOString() }).then(() => {})).catch(() => {});
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicle?.id]);

  // Auto-create bundle events when owner views their vehicle
  useEffect(() => {
    if (!vehicleId || !canEdit) return;
    const token = session?.access_token;
    if (!token) return;
    fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/auto-create-bundle-events`, {
      method: 'POST',
      headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ vehicle_id: vehicleId }),
    }).catch(() => {});
  }, [vehicleId, canEdit, session?.access_token]);

  // Heartbeat: upsert current user presence
  useEffect(() => {
    if (!vehicle?.id) return;
    const beat = async () => {
      try {
        const { data: auth } = await supabase.auth.getUser();
        const uid = auth?.user?.id || null;
        // Presence is a signed-in user's own row (20261125091500): an anonymous upsert is refused, so none is sent.
        if (!uid) return;
        await supabase.from('user_presence').upsert(
          { vehicle_id: vehicle!.id, user_id: uid, last_seen_at: new Date().toISOString() },
          { onConflict: 'vehicle_id,user_id' },
        );
      } catch { /* silent */ }
    };
    beat();
    const t = setInterval(beat, 60_000);
    return () => clearInterval(t);
  }, [vehicle?.id]);

  // BaT auto-import: once per vehicle for bat_import vehicles with no images or broken identity
  const batAutoImportRan = useRef(false);
  useEffect(() => {
    if (!vehicle?.id || !session?.user?.id || batAutoImportRan.current) return;
    (async () => {
      try {
        const origin = String(vehicle?.profile_origin || '');
        const discoveryUrl = String((vehicle as any)?.discovery_url || '');
        const isBat = origin === 'bat_import' || discoveryUrl.includes('bringatrailer.com/listing/');
        if (!isBat) return;
        const key = `bat_auto_import_attempted_${vehicle.id}`;
        if (typeof window !== 'undefined' && window.localStorage.getItem(key)) return;
        const make = String(vehicle?.make || '');
        const model = String(vehicle?.model || '');
        const looksBadIdentity = /mile/i.test(make) || /bring a trailer/i.test(model) || /on\s+bat\s+auctions/i.test(model) || model.length > 80;
        if (vehicleImages.length > 0 && !looksBadIdentity) return;
        window.localStorage.setItem(key, new Date().toISOString());
        batAutoImportRan.current = true;
        const batUrl = discoveryUrl || String((vehicle as any)?.bat_auction_url || '') || String((vehicle as any)?.listing_url || '');
        if (!batUrl.includes('bringatrailer.com/listing/')) return;
        const { data, error } = await supabase.functions.invoke('complete-bat-import', { body: { bat_url: batUrl, vehicle_id: vehicle.id } });
        if (error || !data) {
          try { window.localStorage.removeItem(key); } catch { /* ignore */ }
          return;
        }
        loadVehicle();
        loadTimelineEvents();
        loadVehicleImages();
      } catch (e) {
        try { if (vehicle?.id) window.localStorage.removeItem(`bat_auto_import_attempted_${vehicle.id}`); } catch { /* ignore */ }
      }
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [vehicle?.id, session?.user?.id]);

  // ── Context value ──

  const value = useMemo<VehicleProfileContextValue>(() => ({
    vehicleId,
    vehicle: primaryRouteLoaded ? vehicle : null,
    vehicleImages: primaryRouteLoaded ? vehicleImages : [],
    fallbackListingImageUrls: primaryRouteLoaded ? fallbackListingImageUrls : [],
    timelineEvents: primaryRouteLoaded ? timelineEvents : [],
    timelineReadState,
    totalCommentCount: primaryRouteLoaded ? totalCommentCount : 0,
    observationCount: primaryRouteLoaded ? observationCount : 0,
    vehicleIntel,
    vehicleIntelLoading,
    leadImageUrl: primaryRouteLoaded ? leadImageUrl : null,
    linkedPhoto,
    heroMeta: primaryRouteLoaded ? heroMeta : null,
    auctionPulse: primaryRouteLoaded ? auctionPulse : null,
    liveSession,
    session,
    permissions,
    isRowOwner,
    isVerifiedOwner,
    hasContributorAccess,
    canEdit,
    isAdminUser,
    canTriggerProofAnalysis,
    userOwnershipClaim,
    responsibleName,
    linkedOrganizations,
    auctionCurrency,
    loading: primaryRouteLoaded ? loading : true,
    isMobile,
    isPublic: primaryRouteLoaded ? isPublic : false,
    vehicleHeaderHeight,
    galleryFilter,
    reloadVehicle: loadVehicle,
    reloadImages: loadVehicleImages,
    reloadTimeline: loadTimelineEvents,
    reloadLinkedOrgs: loadLinkedOrgs,
    setIsPublic,
    setVehicleHeaderHeight,
    setGalleryFilter,
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }), [
    vehicleId, primaryRouteLoaded, vehicle, vehicleImages, fallbackListingImageUrls,
    timelineEvents, timelineReadState, totalCommentCount, observationCount,
    vehicleIntel, vehicleIntelLoading,
    leadImageUrl, linkedPhoto, heroMeta, auctionPulse, liveSession,
    session, isRowOwner, isVerifiedOwner, hasContributorAccess,
    canEdit, isAdminUser, canTriggerProofAnalysis, userOwnershipClaim,
    responsibleName, linkedOrganizations, auctionCurrency,
    loading, isMobile, isPublic, vehicleHeaderHeight, galleryFilter,
    loadVehicle, loadVehicleImages, loadTimelineEvents, loadLinkedOrgs,
  ]);

  return (
    <VehicleProfileContext.Provider value={value}>
      {children}
    </VehicleProfileContext.Provider>
  );
};
