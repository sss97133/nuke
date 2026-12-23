import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { PrefetchLink } from '../../components/PrefetchLink';
import ProfileIdentity from './ProfileIdentity';
import { HeaderPriceClaim } from './HeaderPriceClaim';
import { cancelledListing } from './cancelledListing';
import { classifiedAsk, pairedResult, relistedResult } from './relistedResult';
import { EngineIdentity } from '../../components/common/MakeIdentity';
import { ZipOutlineContent } from '../../components/map/ZipOutlineContent';
import { zipAreaRequest } from '../../components/map/zipAreaGeometry';
import { HeaderPopover } from '../../components/vehicle/HeaderPopover';
import { useIsMobile } from '../../hooks/useIsMobile';
import { getVehicleTitle } from '../../hooks/vehicleTitle';
import { Masthead, Facet, ClaimView, Text, Rows, Row, formatMeasure, day } from '../../kit';
import { resolveSourceLogo } from '../../kit/Claim';
import type { Claim, ListingState } from '../../kit';
import type { FacetItem } from '../../kit/types';
import { supabase } from '../../lib/supabase';
import { useVehicleProfile } from './VehicleProfileContext';
import { isAuctionPresentation } from './buildAuctionPulse';
import { useProfileDocument } from './profileDocument';
import { displayPriceLabel, type ListingDisplayContext } from './canonicalDisplayName';
import ProfileFinancials from './ProfileFinancials';
import ProfileActivity, { ClassifiedEvidence } from './ProfileActivity';
import { useContributionDays } from './useContributionDays';
import { useAuctionCommentStats } from '../../hooks/useAuctionComments';
import type { AuctionPulse } from './types';
import { identityLead } from './identityLead';
import { publicFact, publicIdentity, publicSourceName, publicText } from '../../lib/publicCopy';
import { useIsPublicViewer } from '../../lib/publicCopy/useIsPublicViewer';
import { formatCurrencyAmount } from '../../utils/currency';

function headerAmount(price: Claim<number>): string {
  const value = Number(price.value);
  if (price.unit === '') return value.toLocaleString('en-US');
  // The standard USD measure rounds to whole dollars. Preserve the seller's cents.
  if (price.unit === 'USD' && price.source.kind === 'listing' && price.source.method === 'ask' && !Number.isInteger(value)) {
    return formatCurrencyAmount(value, { currency: 'USD', minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }
  return formatMeasure(value, 'USD');
}

const LISTING_VENUES: Record<string, string> = { bat: 'Bring a Trailer', ebay: 'eBay', carsandbids: 'Cars & Bids', hemmings: 'Hemmings', hagerty: 'Hagerty', carscom: 'Cars.com', autotrader: 'Autotrader', craigslist: 'Craigslist', facebook: 'Facebook Marketplace', nzero: 'Nuke' };

/** One line for the masthead: where the car is listed and what the listing waits on, as the read serves it. */
export function describeListing(listing: ListingState): string {
  const venue = LISTING_VENUES[listing.platform] ?? listing.platform;
  switch (listing.status) {
    case 'active': return `Live on ${venue}${listing.activated_at ? ` since ${day(listing.activated_at)}` : ''}`;
    case 'sold': return `Sold on ${venue}`;
    case 'expired': return `${venue}: auction ended without a sale`;
    case 'prepared': return `${venue}: listing prepared, not submitted`;
    case 'submitted':
      switch (listing.stage) {
        case 'draft_pending_approval': return `${venue}: draft pending the seller's approval since ${day(listing.stage_since)}`;
        case 'accepted': return `${venue}: accepted ${day(listing.stage_since)}, listing in preparation`;
        case 'scheduled': return `${venue}: approved, awaiting a start date`;
        default: return `${venue}: submitted ${day(listing.submitted_at)}`;
      }
    default: return `${venue}: ${listing.status}`;
  }
}

/** The masthead's one word for the listing's stage; the full sentence stays on the line's label. */
export function listingWord(listing: ListingState): string {
  switch (listing.status) {
    case 'active': return 'Live';
    case 'sold': return 'Sold';
    case 'expired': return 'No sale';
    case 'prepared': return 'Prepared';
    case 'submitted':
      switch (listing.stage) {
        case 'draft_pending_approval': return 'Pending';
        case 'accepted': return 'Accepted';
        case 'scheduled': return 'Scheduled';
        default: return 'Submitted';
      }
    default: return String(listing.status).replace(/^./, c => c.toUpperCase());
  }
}

const HeaderTokenItems = React.lazy(() => import('./HeaderTokenItems'));
/** The tokens vehicle_facet_items reads (docs/market/VEHICLE_HEADER_FORM_RULES.md, "Facet items"). */
const TOKEN_DIMENSIONS = new Set(['year', 'make', 'model', 'body_style', 'trim', 'engine', 'transmission', 'drivetrain', 'location']);
const ExternalAuctionSummary = React.lazy(() => import('../../components/auction/ExternalAuctionLiveBanner').then(module => ({ default: module.ExternalAuctionSummary })));
const ExternalAuctionLiveBanner = React.lazy(() => import('../../components/auction/ExternalAuctionLiveBanner'));
const SellerStackButton = React.lazy(() => import('./SellerStackButton'));

function HeaderLiveAuction({ vehicleId, pulse, currency }: { vehicleId: string; pulse: AuctionPulse; currency: string | null }) {
  const { data: comments } = useAuctionCommentStats(vehicleId, pulse.listing_url);
  return <React.Suspense fallback={<p role="status">Reading live auction…</p>}><ExternalAuctionLiveBanner vehicleId={vehicleId}
    sellerStack={<React.Suspense fallback={null}><SellerStackButton /></React.Suspense>}
    externalListingId={pulse.external_listing_id || null} platform={pulse.platform} listingUrl={pulse.listing_url}
    currentBid={pulse.current_bid} bidCount={pulse.bid_count} watcherCount={pulse.watcher_count} commentCount={comments?.commentCount ?? null}
    endDate={pulse.end_date} listingStatus={pulse.listing_status} lastUpdatedAt={pulse.source_observed_at ?? null} currencyCode={currency} /></React.Suspense>;
}

type SaleLotProvenance = {
  lotNumber?: string | null;
  auctionName?: string | null;
  videoUrl?: string | null;
  startSeconds?: number | null;
  endSeconds?: number | null;
  lotPresentation?: boolean;
};

// On a Barrett-Jackson docket, the number at the end of the URL identifies
// the catalog item. Some older unpriced rows copied it into lot_number.
// Do not use that row as a lot or as an anchor for a recording. Require
// independent agreement on the printed lot, price and the same exact URL.
function docketPriceRows<T extends Record<string, unknown>>(
  item: string, price: number, rows: T[],
  events: (Record<string, unknown> & { metadata?: { lot_number?: string } })[],
  presentations: { structured_data?: { event_context?: { matched_event?: { table?: string; id?: string } } } }[],
) {
  if (rows.length !== 2 || rows.some(r => r.source !== 'barrett-jackson' || r.outcome !== 'sold' || typeof r.id !== 'string' || !r.id)) return rows;
  const shadow = rows.find(r => r.lot_number === item);
  const sale = rows.find(r => r.lot_number !== item);
  if (!shadow || !sale || shadow.id === sale.id || shadow.winning_bid !== null || shadow.high_bid !== null
    || shadow.hammer_price !== null || shadow.gross_price !== null || shadow.broadcast_clip_url !== null
    || shadow.broadcast_evidence_last_observation_id !== null || shadow.broadcast_video_id !== null || shadow.broadcast_video_url !== null
    || shadow.broadcast_timestamp_start !== null || shadow.broadcast_timestamp_end !== null
    || sale.winning_bid !== price || (sale.gross_price !== null && sale.gross_price !== price)
    || (sale.high_bid !== null && sale.high_bid !== price) || typeof sale.lot_number !== 'string' || !/^\d+(?:\.\d+)?$/.test(sale.lot_number)) return rows;
  const primary = events.filter(e => e.duplicate_of_event_id === null);
  if (primary.length !== 1 || !primary[0].id || events.some(e => e.source_platform !== 'barrettjackson' || e.event_status !== 'sold'
    || e.final_price !== price || e.lot_number !== sale.lot_number || e.metadata?.lot_number !== sale.lot_number
    || (e !== primary[0] && e.duplicate_of_event_id !== primary[0].id))) return rows;
  if (presentations.some(p => {
    const key = p?.structured_data?.event_context?.matched_event;
    return key?.table === 'auction_events' && key.id === shadow.id;
  })) return rows;
  return [sale];
}

type LotProvenanceRead = {
  vehicleId: string;
  lotKey: string;
  docketPrice: number | null;
  readAt: string;
  status: 'matched' | 'unmatched' | 'failed';
  candidates: SaleLotProvenance[];
};

/** Normalize a listing/lot URL into a comparable lot key so multi-event vehicles match the right sale episode. */
export function comparableLotKey(url: string | null | undefined): string | null {
  if (!url || typeof url !== 'string') return null;
  const trimmed = url.trim();
  if (!trimmed) return null;
  let parsed: URL;
  try { parsed = new URL(trimmed); } catch { return null; }
  if (!['http:', 'https:'].includes(parsed.protocol) || parsed.username || parsed.password || parsed.port) return null;
  const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
  const mecumMatch = host === 'mecum.com' ? parsed.pathname.match(/^\/lots\/(?:[A-Za-z]{2}\d{2}-)?(\d+)(?:\/|$)/) : null;
  if (mecumMatch?.[1]) {
    return `mecum:${mecumMatch[1]}${parsed.search}${parsed.hash}`;
  }
  return host + parsed.pathname.replace(/\/+$/, '') + parsed.search + parsed.hash;
}

const BROADCAST_SOURCE_ID = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4';

/** Keep only presentations explicitly bound to the cited source episode. Recording consensus is handled
 * with the other exact-source candidates below; screen outcome never chooses the canonical price's clip.
 * Offsets are recording positions, never auction wall time or evidence of the cited price. */
export function pickLotPresentations(rows: any[] | null | undefined, vehicleId: string, lotNumber: string | null,
  episodeKeys: ReadonlySet<string>): { videoUrl: string; startSeconds: number; endSeconds: number | null }[] {
  const lot = String(lotNumber ?? '').trim().toUpperCase();
  if (!lot || !Array.isArray(rows)) return [];
  return rows.filter(r => r?.vehicle_id === vehicleId
    && String(r?.structured_data?.value?.lot ?? '').trim().toUpperCase() === lot
    && r?.structured_data?.event_context?.resolution_status === 'scoped_event_match'
    && episodeKeys.has(`${r?.structured_data?.event_context?.matched_event?.table}:${r?.structured_data?.event_context?.matched_event?.id}`)
    && /^[A-Za-z0-9_-]{11}$/.test(String(r?.structured_data?.media?.video_id ?? ''))
    && Number.isFinite(r?.structured_data?.media?.start_seconds) && r.structured_data.media.start_seconds >= 0)
    .map(r => ({
      videoUrl: `https://www.youtube.com/watch?v=${r.structured_data.media.video_id}`,
      startSeconds: r.structured_data.media.start_seconds,
      endSeconds: typeof r.structured_data.media.end_seconds === 'number' ? r.structured_data.media.end_seconds : null,
    }));
}

/** Extract lot number and auction event name from vehicle metadata or enriched description text. */
export function extractInlineLotProvenance(vehicle: Record<string, any> | null | undefined): {
  lotNumber: string | null;
  auctionName: string | null;
} {
  if (!vehicle || typeof vehicle !== 'object') return { lotNumber: null, auctionName: null };
  const prov = vehicle.provenance_metadata && typeof vehicle.provenance_metadata === 'object'
    ? (vehicle.provenance_metadata as Record<string, any>)
    : {};
  const imp = vehicle.import_metadata && typeof vehicle.import_metadata === 'object'
    ? (vehicle.import_metadata as Record<string, any>)
    : {};

  let lotNumber: string | null =
    prov.mec_lot_number ||
    prov.lot_number ||
    imp.lot_number ||
    imp.mec_lot_number ||
    vehicle.bat_lot_number ||
    null;
  let auctionName: string | null =
    prov.mec_auction_name ||
    prov.auction_name ||
    imp.auction_name ||
    imp.event_name ||
    null;

  if (!lotNumber || !auctionName) {
    const textBlob = [vehicle.description, vehicle.notes]
      .filter((s): s is string => typeof s === 'string' && s.length > 0)
      .join('\n');
    const mecumMatch = textBlob.match(/Offered at Mecum\s+([^.(]+?)(?:\s*\(Lot\s+([^)]+)\))?\./i);
    if (mecumMatch) {
      if (!auctionName && mecumMatch[1]) auctionName = mecumMatch[1].trim();
      if (!lotNumber && mecumMatch[2]) lotNumber = mecumMatch[2].trim();
    }
  }

  return {
    lotNumber: lotNumber ? String(lotNumber).trim() : null,
    auctionName: auctionName ? String(auctionName).trim() : null,
  };
}

/**
 * One compact identity and the available priority data, from the viewer-scoped profile read.
 * Configuration opens this vehicle's reports and related photographs in place; it does not
 * borrow an unrelated auction study or replace the vehicle route with a market page.
 */
export default function ProfileHeader({ priceLotId }: { priceLotId?: string }) {
  // Public copy layer (src/lib/publicCopy): visitors read one identity string, cited numbers and no machine wording.
  const isPublicViewer = useIsPublicViewer();
  const { vehicle, auctionPulse, auctionCurrency, galleryFilter, setGalleryFilter, timelineEvents, timelineReadState } = useVehicleProfile();
  const contributionDays = useContributionDays(vehicle?.id);
  const hasLiveStack = isAuctionPresentation(auctionPulse) && !!auctionPulse?.listing_url && ['active', 'live'].includes(auctionPulse.listing_status);
  const listing = useMemo<ListingDisplayContext | undefined>(() => vehicle ? {
    listingTitle: vehicle.listing_title,
    batListingTitle: vehicle.bat_listing_title,
    description: vehicle.description,
    bodyStyle: vehicle.body_style,
    auctionOutcome: vehicle.auction_outcome,
    reserveStatus: vehicle.reserve_status,
    saleStatus: vehicle.sale_status,
  } : undefined, [vehicle]);
  // Read the cited price before deciding whether the pulse still owns it.
  const doc = useProfileDocument(vehicle?.id, false, listing);
  const close = relistedResult(doc, vehicle, auctionPulse);
  const paired = hasLiveStack || close ? null : pairedResult(doc, vehicle);
  const offer = hasLiveStack || paired || close ? null : classifiedAsk(doc, vehicle);
  const priceOwnedByLiveStack = hasLiveStack && !close;
  const hasLocationToken = doc?.sections.some(section => section.kind === 'strip'
    && (section.facets.some(facet => facet.dimension === 'location') || section.gaps?.some(gap => gap.dimension === 'location')));
  const locationRead = useQuery({
    queryKey: ['vehicle_facet_items', vehicle?.id, 'location'],
    queryFn: async (): Promise<FacetItem[]> => {
      const { data, error } = await supabase.rpc('vehicle_facet_items', { p_vehicle_id: vehicle!.id, p_dimension: 'location' });
      if (error) throw error;
      return Array.isArray(data) ? data as FacetItem[] : [];
    },
    enabled: !!vehicle?.id && !!hasLocationToken,
    staleTime: 5 * 60_000,
  });
  const hasMasthead = doc?.sections.some(section => section.kind === 'masthead') ?? false;
  const sticky = useRef<HTMLDivElement>(null);
  const zipTrigger = useRef<HTMLButtonElement>(null);
  // On a phone the specs scroll with the page; only identity and price stay pinned (frontend.md, owner 2026-10-10).
  const isMobile = useIsMobile();
  const [activeFacet, setActiveFacet] = useState<{ field: string; value: string; dimension: string } | null>(null);
  // The filter a header token set while opening its popup. Closing the popup takes it back, unless the visitor has since
  // changed the filter themselves (a different filter object): a filter the popup did not set stays.
  const popupFilter = useRef<NonNullable<typeof galleryFilter> | null>(null);
  useEffect(() => {
    if (activeFacet || !popupFilter.current) return;
    if (galleryFilter === popupFilter.current) setGalleryFilter?.(null);
    popupFilter.current = null;
  }, [activeFacet]); // eslint-disable-line react-hooks/exhaustive-deps
  const [liveOpen, setLiveOpen] = useState(false);
  const [listingOpen, setListingOpen] = useState(false);
  const [financialOpen, setFinancialOpen] = useState(false);
  const [activityOpen, setActivityOpen] = useState(false);
  const [zipOpen, setZipOpen] = useState(false);
  const [lotRead, setLotRead] = useState<LotProvenanceRead | null>(null);

  // The sticky stack below reads the masthead's measured height (vehicle-profile.css --vp-h-masthead).
  useLayoutEffect(() => {
    const el = sticky.current;
    const page = el?.closest<HTMLElement>('.vehicle-profile-page');
    if (!el || !page) return;
    // offsetHeight rounds away the fractional pixels exposed by browser zoom.
    const update = () => page.style.setProperty('--vp-h-masthead', `${el.getBoundingClientRect().height}px`);
    update();
    const observer = new ResizeObserver(update);
    observer.observe(el);
    return () => { observer.disconnect(); page.style.removeProperty('--vp-h-masthead'); };
  }, [vehicle?.id, hasMasthead]);
  useEffect(() => { setActiveFacet(null); setFinancialOpen(false); setActivityOpen(false); setListingOpen(false); setZipOpen(false); }, [vehicle?.id]);
  useEffect(() => setLiveOpen(false), [vehicle?.id, auctionPulse?.listing_url, priceOwnedByLiveStack]);

  const head = doc?.sections.find(s => s.kind === 'masthead');
  const masthead = priceOwnedByLiveStack && head ? { ...head, price: null, priceLabel: null } : head;
  const strip = doc?.sections.find(s => s.kind === 'strip');
  const zipItem = locationRead.data?.find(item => item.key === 'location.map');
  const zipArea = zipItem && zipAreaRequest(zipItem);
  const title = vehicle ? getVehicleTitle(vehicle) : '';

  const targetLotKey = comparableLotKey(masthead?.price?.source?.url);
  const docketPrice = targetLotKey?.startsWith('barrett-jackson.com/') && masthead?.price?.source?.method === 'sold' && masthead.price.unit === 'USD'
    && typeof masthead.price.value === 'number' && masthead.price.value > 0 ? masthead.price.value : null;
  const docketItem = docketPrice && targetLotKey?.match(/^barrett-jackson\.com\/[a-z0-9-]+\/docket\/vehicle\/[a-z0-9-]+-([1-9]\d{4,7})$/)?.[1];
  const readAt = doc?.read_at ?? '';
  const currentLotRead = lotRead?.vehicleId === vehicle?.id && lotRead?.lotKey === targetLotKey && lotRead?.docketPrice === docketPrice && lotRead?.readAt === readAt ? lotRead : null;

  // Supplement only the canonical price's addressed source, within this subject/read.
  // Event, sale and ingest clocks never fill the price owner's observation clock.
  useEffect(() => {
    const vehicleId = vehicle?.id ? String(vehicle.id) : '';
    if (!vehicleId || !targetLotKey) return;
    let cancelled = false;
    (async () => {
      try {
        const [auctionRes, eventRes, presentationRes] = await Promise.all([
          Promise.resolve(
        supabase
          .from('auction_events_canonical')
          .select(docketItem
            ? 'id, lot_number, source_url, broadcast_video_url, broadcast_video_id, broadcast_timestamp_start, broadcast_timestamp_end, source, outcome, winning_bid, high_bid, gross_price, hammer_price, broadcast_clip_url, broadcast_evidence_last_observation_id'
            : 'id, lot_number, source_url, broadcast_video_url, broadcast_video_id, broadcast_timestamp_start, broadcast_timestamp_end')
          .eq('vehicle_id', vehicleId)
          .order('auction_end_date', { ascending: false, nullsFirst: false })
          .limit(10)
      ).catch(() => ({ data: null, error: true })),
      Promise.resolve(
        supabase
          .from('vehicle_events')
          .select(docketItem
            ? 'id, source_url, metadata, source_platform, event_status, final_price, lot_number, duplicate_of_event_id'
            : 'id, source_url, metadata')
          .eq('vehicle_id', vehicleId)
          .order('extracted_at', { ascending: false, nullsFirst: false })
          .limit(10)
      ).catch(() => ({ data: null, error: true })),
      Promise.resolve(
        supabase
          .from('vehicle_observations')
          .select('vehicle_id, structured_data')
          .eq('vehicle_id', vehicleId)
          .eq('source_id', BROADCAST_SOURCE_ID)
          .eq('structured_data->>property', 'broadcast_lot_presentation')
          .eq('is_superseded', false)
          .limit(20)
      ).catch(() => ({ data: null, error: true })),
    ]);
    if (cancelled) return;
    const matchingRows = (rows: any[] | null | undefined): any[] => {
      return Array.isArray(rows) ? rows.filter(r => comparableLotKey(r?.source_url) === targetLotKey) : [];
    };
    const failed = !!auctionRes?.error || !!eventRes?.error || !Array.isArray(auctionRes?.data) || !Array.isArray(eventRes?.data);
    const matchedAuctions = auctionRes?.error ? [] : matchingRows(auctionRes?.data as any[] | null);
    const eventRows = eventRes?.error ? [] : matchingRows(eventRes?.data as any[] | null);
    const auctionRows = docketItem && docketPrice && !failed && !presentationRes?.error && Array.isArray(presentationRes?.data)
      && (auctionRes.data?.length ?? 0) < 10 && (eventRes.data?.length ?? 0) < 10 && presentationRes.data.length < 20
      ? docketPriceRows(docketItem, docketPrice, matchedAuctions, eventRows, presentationRes.data)
      : matchedAuctions;
    const candidates: SaleLotProvenance[] = [
      ...auctionRows.map(row => ({ lotNumber: row.lot_number ?? null,
        videoUrl: row.broadcast_video_url || (/^[A-Za-z0-9_-]{11}$/.test(row.broadcast_video_id ?? '')
          ? `https://www.youtube.com/watch?v=${row.broadcast_video_id}` : row.broadcast_video_id || null),
        startSeconds: typeof row.broadcast_timestamp_start === 'number' ? row.broadcast_timestamp_start : null,
        endSeconds: typeof row.broadcast_timestamp_end === 'number' ? row.broadcast_timestamp_end : null })),
      ...eventRows.map(row => { const meta = row.metadata && typeof row.metadata === 'object' ? row.metadata : {};
        return { lotNumber: meta.lot_number ?? null, auctionName: meta.auction_name || meta.event_name || null, videoUrl: meta.video_url || null }; }),
    ];
    // Join presentations bound to the agreed lot and exact episode even when it already names the broadcast:
    // that URL may lack the lot offset. The recording consensus below refuses conflicting videos or offsets.
    const boundLots = [...new Set(candidates.map(c => String(c.lotNumber ?? '').trim()).filter(Boolean))];
    const episodeKeys = new Set([
      ...auctionRows.filter(row => typeof row.id === 'string' && row.id).map(row => `auction_events:${row.id}`),
      ...eventRows.filter(row => typeof row.id === 'string' && row.id).map(row => `vehicle_events:${row.id}`),
    ]);
    const presentations = boundLots.length === 1 && !presentationRes?.error
      ? pickLotPresentations(presentationRes?.data as any[] | null, vehicleId, boundLots[0], episodeKeys) : [];
    candidates.push(...presentations.map(presentation => ({ lotNumber: boundLots[0], ...presentation, lotPresentation: true })));
    setLotRead({ vehicleId, lotKey: targetLotKey, docketPrice, readAt, status: failed ? 'failed' : candidates.length ? 'matched' : 'unmatched', candidates });
      } catch {
        if (!cancelled) setLotRead({ vehicleId, lotKey: targetLotKey, docketPrice, readAt, status: 'failed', candidates: [] });
      }
    })();
    return () => { cancelled = true; };
  }, [vehicle?.id, targetLotKey, readAt, docketItem, docketPrice]);

  const priceProjection = useMemo<{ claim: Claim<number>; priceText: string; conflicted: boolean } | null>(() => {
    if (!masthead?.price || !vehicle) return null;
    const base = masthead.price;
    const vAny = vehicle as Record<string, any>;
    const pAny = (auctionPulse ?? {}) as Record<string, any>;
    // The existing Mecum writer stores its native web ID beside these metadata fields.
    // Free description mentions and other vehicle URLs do not bind a price episode.
    const boundInline = [vAny.provenance_metadata, vAny.import_metadata].filter(meta =>
      meta && /^\d+$/.test(String(meta.mec_web_id)) && `mecum:${meta.mec_web_id}` === targetLotKey);
    const fallbackUrl = base.source.url ?? null;
    const pulseLot = targetLotKey && comparableLotKey(pAny.listing_url) === targetLotKey ? pAny.lot_number : null;
    const candidates: SaleLotProvenance[] = [...(currentLotRead?.candidates ?? []), { lotNumber: pulseLot },
      ...boundInline.map(meta => extractInlineLotProvenance({ provenance_metadata: meta }))];
    const texts = (values: unknown[]) => [...new Set(values.filter((v): v is string => typeof v === 'string' && !!v.trim()).map(v => v.trim()))];
    const lots = texts([base.source.lotNumber, base.source.video?.lotNumber, ...candidates.map(c => c.lotNumber)]);
    const names = texts([base.source.auctionName, base.source.video?.auctionName, ...candidates.map(c => c.auctionName)]);
    // A disputed lot makes its attached event/recording context unsafe to combine.
    // Recording-only disagreements do not erase an independently agreed lot/name.
    const lotConflict = lots.length > 1;
    const clips = candidates.filter(c => typeof c.videoUrl === 'string' && !!c.videoUrl.trim());
    const urls = texts(clips.map(c => c.videoUrl));
    const positions = (key: 'startSeconds' | 'endSeconds') => [...new Set(clips.map(c => c[key]).filter((v): v is number => typeof v === 'number' && Number.isFinite(v)))];
    const starts = positions('startSeconds'), ends = positions('endSeconds');
    const clipConflict = urls.length > 1 || starts.length > 1 || ends.length > 1;
    const lotNumber = base.source.lotNumber || (!lotConflict ? lots[0] : null) || null;
    const auctionName = base.source.auctionName || (!lotConflict && names.length === 1 ? names[0] : null) || null;
    const recording = !lotConflict && !clipConflict ? { url: urls[0] ?? null, startSeconds: starts[0] ?? null, endSeconds: ends[0] ?? null }
      : { url: null, startSeconds: null, endSeconds: null };
    const priceText = headerAmount(base);
    const sourceLabel = docketItem && base.source.label === 'Barrettjackson' ? 'Barrett-Jackson' : base.source.label;
    const searchQuery = [
      sourceLabel ?? 'Auction',
      auctionName,
      lotNumber ? `Lot ${lotNumber}` : null,
      title,
    ]
      .filter(Boolean)
      .join(' ');

    return { priceText, conflicted: lotConflict || names.length > 1 || clipConflict, claim: {
      ...base,
      source: {
        ...base.source,
        label: sourceLabel,
        url: fallbackUrl,
        lotNumber,
        auctionName,
        video: base.source.video ?? {
          ...recording,
          lotPresentation: !!recording.url && clips.some(c => c.lotPresentation),
          lotNumber,
          auctionName,
          title,
          priceText,
          imageUrl: typeof vAny.primary_image_url === 'string' ? vAny.primary_image_url : null,
          lotUrl: fallbackUrl,
          searchQuery,
        },
      },
    } };
  }, [masthead?.price, vehicle, auctionPulse, currentLotRead, title, targetLotKey, docketItem]);
  const provenanceNote = priceProjection?.conflicted ? `${currentLotRead?.status === 'failed' ? 'Additional lot provenance unavailable. ' : ''}Additional lot provenance conflicts; disputed context withheld.`
    : !targetLotKey ? 'Headline source URL unavailable for lot matching; additional lot provenance unlinked.'
      : !currentLotRead ? 'Additional lot provenance pending.'
        : currentLotRead.status === 'failed' ? 'Additional lot provenance unavailable.'
          : currentLotRead.status === 'unmatched' ? 'No additional matching lot provenance in this read.' : null;

  if (!vehicle || !doc || !masthead) return null;
  const agreement = masthead.price?.reported_agreement;
  const asArtwork = !!masthead.model && vehicle.listing_kind !== 'non_vehicle_item';
  // A header token opens its line items (vehicle_facet_items). Identity variant kinds the reader has no token for
  // (series, package) are trim.
  const explore = (field: string, value: string, gap = false) => {
    setLiveOpen(false); setFinancialOpen(false); setActivityOpen(false); setListingOpen(false); setZipOpen(false);
    const evidenceField = field === 'engine' ? 'engine_type' : field;
    const dimension = field === 'engine_type' ? 'engine' : TOKEN_DIMENSIONS.has(field) ? field : 'trim';
    setActiveFacet(current => current?.field === evidenceField ? null : { field: evidenceField, value, dimension });
    // A gap has no member to filter the gallery by.
    const filter = !gap && ['transmission', 'drivetrain', 'engine_type', 'body_style', 'mileage'].includes(evidenceField)
      ? { field: evidenceField, label: value } : null;
    popupFilter.current = filter;
    setGalleryFilter?.(filter);
  };
  const configuration = strip && <div className="vp-header-facets" role="group" aria-label="Explore this vehicle">
    {strip.odometer && <ClaimView label="Odometer" role="label" claim={strip.odometer} format={value => `${Number(value).toLocaleString('en-US')} mi`} />}
    {strip.facets.filter(f => f.dimension !== 'body_style' && f.dimension !== 'location').map(f => {
      const label = f.dimension === 'transmission' ? masthead.transmissionModel || f.label : f.label;
      if (f.dimension === 'engine') return <button key={f.dimension} type="button" className="k-facet" aria-haspopup="dialog"
        aria-expanded={activeFacet?.field === 'engine_type'} aria-label={`Explore ${label} in this profile`}
        onClick={() => explore(f.dimension, label)}><Text role="label"><EngineIdentity make={vehicle.make ?? ''} model={masthead.model ?? undefined} year={vehicle.year} value={label} /></Text></button>;
      return <Facet key={f.dimension} label={label} expanded={activeFacet?.field === (f.dimension === 'engine' ? 'engine_type' : f.dimension)}
        ariaLabel={`Explore ${label} in this profile`}
        onClick={() => explore(f.dimension, label)} />;
    })}
    {zipArea && <button ref={zipTrigger} type="button" className="k-facet" aria-haspopup="dialog" aria-expanded={zipOpen}
      aria-label={`Explore ZIP ${zipArea.zip} area`} onClick={() => { setActiveFacet(null); setFinancialOpen(false); setActivityOpen(false); setListingOpen(false); setLiveOpen(false); setZipOpen(true); }}><Text role="label">ZIP {zipArea.zip}</Text></button>}
    {(strip.gaps ?? []).filter(g => g.dimension !== 'body_style' && g.dimension !== 'location').map(g => g.lead
      // The record holds nothing, but the token's lead item does: its value, marked with its status.
      ? <Facet key={`gap:${g.dimension}`} label={g.lead.value} status={g.lead.status}
        expanded={activeFacet?.field === (g.dimension === 'engine' ? 'engine_type' : g.dimension)}
        ariaLabel={`${g.label}: ${g.lead.value}, ${g.lead.status}. Show its items`}
        onClick={() => explore(g.dimension, g.lead!.value, true)} />
      : <Facet key={`gap:${g.dimension}`} gap label={g.label}
        expanded={activeFacet?.field === (g.dimension === 'engine' ? 'engine_type' : g.dimension)}
        ariaLabel={`${g.label}: not established. Show what would establish it`}
        onClick={() => explore(g.dimension, g.label, true)} />)}
  </div>;

  // One identity string per car, and the live bid cited to the one listing that states it.
  const cancellation = doc.vehicle_id === vehicle.id && !priceOwnedByLiveStack && !masthead.price && !masthead.listing
    ? cancelledListing(masthead.header_form, vehicle.listing_url) : null;
  const headerTitle = isPublicViewer && vehicle.listing_kind !== 'non_vehicle_item'
    ? publicIdentity({ ...vehicle, listing_title: publicText((vehicle as { listing_title?: string | null }).listing_title) }) : title;
  const liveBidFact = auctionPulse ? publicFact({ label: 'Current bid', amount: auctionPulse.current_bid, currency: auctionCurrency,
    platform: auctionPulse.platform, sourceUrl: auctionPulse.listing_url, asOf: auctionPulse.source_observed_at ?? null }) : null;
  // The native closing message supplies both currency and event day. The
  // vehicle-level price reader can still be citing an earlier transaction.
  const result = close ?? paired;
  const closedPrice = result && priceProjection && <ClaimView linkedRecordingOnly role="measure" label={result.sold ? 'Sold' : 'High bid'}
    claim={{ ...priceProjection.claim, priceEvent: result.priceEvent }} format={() => priceProjection.priceText}
    extra={<Text role="caption">{paired ? 'Cars & Bids' : 'Bring a Trailer'} · {result.sold ? 'Sold' : 'Reserve not met'} · USD</Text>} />;
  const market = (reduced = false) => priceOwnedByLiveStack && auctionPulse ? <React.Suspense fallback={null}><ExternalAuctionSummary
        currentBid={auctionPulse.current_bid} currencyCode={auctionCurrency} endDate={auctionPulse.end_date} listingStatus={auctionPulse.listing_status}
        sourceObservedAt={auctionPulse.source_observed_at}
        citation={isPublicViewer ? liveBidFact?.citation ?? publicSourceName(auctionPulse.platform, auctionPulse.listing_url) : undefined}
        sourceName={isPublicViewer ? publicSourceName(auctionPulse.platform, auctionPulse.listing_url) : undefined}
        hideAmount={reduced}
        onClick={() => { setActiveFacet(null); setFinancialOpen(false); setActivityOpen(false); setZipOpen(false); setLiveOpen(current => !current); }} /></React.Suspense> : !reduced && (closedPrice || (priceProjection && <HeaderPriceClaim
        label={displayPriceLabel(masthead.priceLabel, listing) ?? 'Recorded price'}
        vehicleId={vehicle.id}
        claim={priceProjection.claim}
        format={() => priceProjection.priceText}
        extra={<>
          {offer && <ClassifiedEvidence offer={offer} />}
          {provenanceNote && !isPublicViewer && <Text role="caption">{provenanceNote}</Text>}
          {priceLotId && <PrefetchLink className="k-body" to={`/stacks/order-book/${vehicle.id}?lot=${priceLotId}`}>Open auction stack →</PrefetchLink>}
        </>}
      />));

  const trimLabel = masthead.identity?.differentiators?.find(token => token.kind === 'trim')?.value ?? null;
  const lead = vehicle.is_replica === true ? identityLead(masthead.token_items, trimLabel) : null;
  const specs = priceOwnedByLiveStack ? <details className="vp-header-configuration"><summary>Configuration</summary>{configuration}</details> : configuration;
  return <>
    <div ref={sticky} className="vp-header-sticky">
      <Masthead result={<div className="vp-header-departments">
        <ProfileActivity offer={offer} trackerClose={close && vehicle.id !== close.car ? close : null}
          vehicleId={vehicle.id} events={timelineEvents ?? []} pulse={close && auctionPulse ? { ...auctionPulse, listing_status: 'ended' } : auctionPulse} days={contributionDays} readState={timelineReadState}
          open={activityOpen} onToggle={() => { setFinancialOpen(false); setLiveOpen(false); setActiveFacet(null); setListingOpen(false); setZipOpen(false); setActivityOpen(current => !current); }}
          onClose={() => setActivityOpen(false)} boundaryRef={sticky} />
        <ProfileFinancials vehicleId={vehicle.id} market={market()} reducedMarket={market(true)} open={financialOpen}
          onToggle={() => { setActivityOpen(false); setLiveOpen(false); setActiveFacet(null); setListingOpen(false); setZipOpen(false); setFinancialOpen(current => !current); }}
          onClose={() => setFinancialOpen(false)} boundaryRef={sticky} />
      </div>}>
        <Text role="entity" as="h1" aria-label={headerTitle} title={isPublicViewer ? headerTitle : undefined}>
          {asArtwork
            ? <ProfileIdentity vehicleId={vehicle.id} compact year={masthead.year ?? vehicle.year} make={masthead.make ?? vehicle.make ?? ''} model={masthead.model!} variants={masthead.identity.differentiators} onExplore={explore} />
            : headerTitle}
        </Text>
        {close && <Text role="label" as="p" className="vp-header-listing vp-header-result">
          <a className="vp-header-listing__mark" href={close.url} target="_blank" rel="noopener noreferrer">
            {close.sold ? 'Sold' : 'Reserve not met'} · {day(close.on)} · BaT ↗
          </a>
          {vehicle.id !== close.car && <PrefetchLink className="vp-header-listing__mark" to={`/vehicle/${close.car}`}>Vehicle history →</PrefetchLink>}
        </Text>}
        {paired && <Text role="label" as="p" className="vp-header-listing vp-header-result">
          <a className="vp-header-listing__mark" href={paired.url} target="_blank" rel="noopener noreferrer">
            {paired.sold ? 'Sold' : 'Reserve not met'} · {day(paired.on)} · C&amp;B ↗
          </a>
          <button type="button" className="vp-header-listing__mark vp-header-paired" aria-expanded={listingOpen} aria-haspopup="dialog"
            aria-label={paired.sold ? 'Earlier bid' : paired.history.length === 1 ? '1 eBay ask' : '2 eBay asks'}
            onClick={() => { setActiveFacet(null); setFinancialOpen(false); setActivityOpen(false); setLiveOpen(false); setZipOpen(false); setListingOpen(current => !current); }}>
            {paired.sold ? 'Earlier bid' : <>{paired.history.length} <span>eBay </span>{paired.history.length === 1 ? 'ask' : 'asks'}</>}
          </button>
        </Text>}
        {cancellation && <Text role="label" as="p" className="vp-header-listing">
          <a className="vp-header-listing__mark" href={cancellation} target="_blank" rel="noopener noreferrer">
            Auction canceled · Cars &amp; Bids ↗
          </a>
        </Text>}
        {masthead.listing && (() => {
          const listing = masthead.listing;
          const venue = LISTING_VENUES[listing.platform] ?? listing.platform;
          const logo = resolveSourceLogo(venue, listing.url);
          const mark = <>{logo ? <img className="k-claim__logo" src={logo} alt={venue} width={40} height={16} /> : <span>{venue}</span>} <span>{listingWord(listing)}</span></>;
          return <Text role="label" as="p" className="vp-header-listing" aria-label={describeListing(listing)} title={describeListing(listing)}>
            <button type="button" className="vp-header-listing__mark" aria-expanded={listingOpen} aria-label={`${describeListing(listing)}. Show listing`}
              onClick={() => { setActiveFacet(null); setFinancialOpen(false); setActivityOpen(false); setLiveOpen(false); setZipOpen(false); setListingOpen(current => !current); }}>{mark}</button>
          </Text>;
        })()}
        {!isMobile && specs}
      </Masthead>
      {liveOpen && priceOwnedByLiveStack && auctionPulse && <HeaderPopover open title="Live auction" width={680} onClose={() => setLiveOpen(false)} dismissBoundaryRef={sticky}>
        <HeaderLiveAuction vehicleId={vehicle.id} pulse={auctionPulse} currency={auctionCurrency} />
      </HeaderPopover>}
      {listingOpen && paired && <HeaderPopover open title={paired.sold ? 'Earlier auction' : 'Recorded eBay asks'}
        width={420} onClose={() => setListingOpen(false)} dismissBoundaryRef={sticky}>
        <Text role="caption" as="p">{paired.sold ? 'Cars & Bids · Reserve not met' : 'Prices when observed. Availability unconfirmed.'}</Text>
        {paired.history.map(entry => <a key={entry.url} className="vp-header-history k-body" href={entry.url} target="_blank" rel="noopener noreferrer">
          <span>{day(entry.on)}</span>
          <span>{paired.sold ? 'High bid' : 'Asked'} {formatMeasure(entry.amount, 'USD')} ↗</span>
        </a>)}
      </HeaderPopover>}
      {listingOpen && masthead.listing && <HeaderPopover open title={LISTING_VENUES[masthead.listing.platform] ?? masthead.listing.platform} width={420} onClose={() => setListingOpen(false)} dismissBoundaryRef={sticky}>
        <Rows title="Listing">
          <Row label="Status">{listingWord(masthead.listing)}</Row>
          {masthead.listing.stage === 'draft_pending_approval' && <Row label="Waiting on">Seller's approval of the draft</Row>}
          {masthead.listing.stage_since && <Row label="Since">{day(masthead.listing.stage_since)}</Row>}
          {masthead.listing.submitted_at && <Row label="Submitted">{day(masthead.listing.submitted_at)}</Row>}
          {masthead.listing.activated_at && <Row label="Live since">{day(masthead.listing.activated_at)}</Row>}
          {masthead.listing.external_listing_id && !isPublicViewer && <Row label="Listing id">{masthead.listing.external_listing_id}</Row>}
          <Row label="Source" role="caption">{isPublicViewer ? publicSourceName(masthead.listing.platform, masthead.listing.url) : 'vehicle_listing_state'}{masthead.listing.as_of ? ` · as of ${day(masthead.listing.as_of)}` : ''}</Row>
        </Rows>
        {masthead.listing.url && <a className="k-body" href={masthead.listing.url} target="_blank" rel="noreferrer">Open on {LISTING_VENUES[masthead.listing.platform] ?? masthead.listing.platform} ↗</a>}
      </HeaderPopover>}
      {activeFacet && <HeaderPopover open onClose={() => setActiveFacet(null)} title={activeFacet.value} width={560} dismissBoundaryRef={sticky}>
        <React.Suspense fallback={<p role="status">Reading line items…</p>}>
          <HeaderTokenItems key={`${vehicle.id}:${activeFacet.dimension}`} vehicleId={vehicle.id} dimension={activeFacet.dimension} items={masthead.token_items} isReplica={vehicle.is_replica === true} />
        </React.Suspense>
      </HeaderPopover>}
      {zipOpen && zipItem && zipArea && <HeaderPopover open title={`ZIP ${zipArea.zip} area`} width={720} align="right"
        onClose={() => { setZipOpen(false); zipTrigger.current?.focus(); }} dismissBoundaryRef={sticky}>
        <ZipOutlineContent location={zipItem} />
      </HeaderPopover>}
    </div>
    {agreement && <Text role="body" as="p" className="vp-header-lead">
      <a href={agreement.source.url ?? undefined} target="_blank" rel="noopener noreferrer" className="vp-header-lead__more">{agreement.source.label} ↗</a>
      {' reports a post-auction agreement for '}
      <ClaimView claim={agreement} role="body" format={value => formatMeasure(Number(value), agreement.unit ?? '')} />. Date unknown.
    </Text>}
    {isMobile && specs && <div className="vp-header-specs">{specs}</div>}
    {lead && <Text role="body" as="p" className="vp-header-lead">{lead} <button type="button" className="vp-header-lead__more" onClick={() => explore('trim', trimLabel ?? 'trim')}>See the evidence</button></Text>}
  </>;
}
