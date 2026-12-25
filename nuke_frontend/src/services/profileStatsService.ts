/**
 * Profile Stats Service
 * Aggregates BaT-style stats for users and organizations
 */

import { supabase } from '../lib/supabase';
import { PUBLIC_PROFILE_FIELDS } from '../types/profile';

export interface ProfileStats {
  total_listings: number;
  total_bids: number;
  total_comments: number;
  total_auction_wins: number;
  total_success_stories: number;
  member_since: string | null;
  // From the profile_stats table (refreshed by recompute_profile_stats).
  // null = no row computed for this user yet. Populated on the user path only.
  total_vehicles?: number | null;
  vehicles_count?: number | null;
  total_images?: number | null;
  total_contributions?: number | null;
}

export interface UserProfileData {
  profile: any;
  stats: ProfileStats;
  listings: any[];
  bids: any[];
  comments: any[];
  auction_wins: any[];
  success_stories: any[];
  comments_of_note: any[];
  /** Lists that are empty because their read failed. The page says so instead of showing none. */
  reads_failed: ProfileRead[];
  /** Reads that have not answered yet; their lists are empty and their totals are not zero. */
  reads_pending?: ProfileRead[];
  /** Lists cut at the page limit: the total is at least this many, not exactly this many. */
  reads_capped?: ProfileRead[];
  /** The house an unclaimed member belongs to. */
  platform?: string | null;
}

export type ProfileRead = 'listings' | 'comments' | 'bids' | 'auction_wins' | 'first_activity';

const PAGE = 100;

export interface SellerVehicleRecord {
  vehicle_id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  sale_price: number | null;
  sale_date: string | null;
  relationship_type: string;
  comment_count: number | null;
  nuke_estimate: number | null;
  estimate_confidence: number | null;
  comp_method: string | null;
}

export interface SellerTrackRecord {
  vehicles_sold: SellerVehicleRecord[];
}

export interface OrganizationProfileData {
  organization: any;
  stats: ProfileStats;
  listings: any[];
  bids: any[];
  comments: any[];
  auction_wins: any[];
  success_stories: any[];
  services: any[];
  website_mapping: any | null;
  seller_track_record: SellerTrackRecord | null;
}

/**
 * Get comprehensive user profile data (BaT-style)
 */
// The vehicle fields the profile tabs read from an embedded vehicle. A vehicles(*) embed fails since the
// owner's purchase facts are not granted to readers (lib/privateMoney).
const PROFILE_VEHICLE_COLUMNS = 'id, year, make, model, trim, vin, is_public, primary_image_url, deleted_at, merged_into_vehicle_id';

export async function getUserProfileData(userId: string): Promise<UserProfileData> {
  // Profile + claimed identities are independent — fetch in parallel.
  const [profileRes, identitiesRes] = await Promise.all([
    supabase.from('profiles').select(PUBLIC_PROFILE_FIELDS).eq('id', userId).single(),
    supabase
      .from('external_identities')
      .select('id, platform, handle')
      .eq('claimed_by_user_id', userId),
  ]);

  if (profileRes.error) throw profileRes.error;
  if (identitiesRes.error) throw identitiesRes.error;
  const profile = profileRes.data;
  const identityIds = identitiesRes.data?.map(ei => ei.id) || [];
  const batIdentities = (identitiesRes.data || []).filter(ei => ei.platform === 'bat');
  const sellerFilters = [
    ...batIdentities.filter(ei => ei.handle).map(ei => `seller_username.eq.${JSON.stringify(ei.handle)}`),
    ...(batIdentities.length ? [`seller_external_identity_id.in.(${batIdentities.map(ei => ei.id).join(',')})`] : []),
  ];

  // If no claimed identities, return empty arrays but still return profile
  // This allows users to see their profile even if they haven't claimed identities yet

  // Trimmed embed: full vehicles(*) rows were shipped for every event.
  const VEHICLE_EMBED = 'vehicle:vehicles(id, year, make, model, primary_image_url)';
  const EMPTY = Promise.resolve({ data: [] as any[] });

  // All remaining queries are independent of each other — ONE Promise.all
  // (was a measured 15.2s sequential leg of awaits).
  // Removed queries on tables that DO NOT EXIST in prod and 404'd silently on
  // every load: auction_bids, auction_listings, bat_comments, success_stories.
  // auction_comments filters on external_identity_id, the canonical author key
  // (99.9% filled after the 2026-10-06 backfill; served by
  // idx_auction_comments_external_identity). author_external_identity_id is
  // retired: no writer since 2026-03, NULL on every row landed after that.
  const [listingsRes, batBidsRes, auctionCommentsRes, auctionWinsRes, profileStatsRes] =
    await Promise.all([
      // Native captured listing records. Some sources retain an exact seller
      // handle but no event or identity FK; reuse the track-record match.
      sellerFilters.length > 0
        ? supabase
            .from('bat_listings')
            .select(`id, vehicle_id, bat_listing_url, bat_listing_title, listing_status, sale_price, sale_date, auction_end_date, created_at, ${VEHICLE_EMBED}`, { count: 'exact' })
            .or(sellerFilters.join(','))
            .order('auction_end_date', { ascending: false, nullsFirst: false })
            .limit(100)
        : EMPTY,
      // Bids (auctions on any house where the user is the buyer)
      identityIds.length > 0
        ? supabase
            .from('vehicle_events')
            .select(`*, ${VEHICLE_EMBED}`)
            .in('buyer_external_identity_id', identityIds)
            .order('ended_at', { ascending: false })
            .limit(100)
        : EMPTY,
      // Comments — the user's PLATFORM comments (their own comments on Nuke
      // vehicles/images/timeline), NOT BaT auction comments. The header
      // "COMMENTS" headline was previously fed by auction_comments (BaT only,
      // via external identity) — that number is already surfaced, correctly
      // scoped, inside UserBatTrackRecord's "COMMENTS (n)" door, so reusing it
      // here both double-counted and mislabeled it as platform activity. The
      // canonical platform-comment table is user_comments (superset of the
      // legacy vehicle_comments). vehicle embed populates the door's link.
      supabase
        .from('user_comments')
        .select(`*, ${VEHICLE_EMBED}`)
        .eq('user_id', userId)
        .order('created_at', { ascending: false })
        .limit(PAGE + 1),
      // Auction wins
      identityIds.length > 0
        ? supabase
            .from('vehicle_events')
            .select(`*, ${VEHICLE_EMBED}`)
            .in('buyer_external_identity_id', identityIds)
            .eq('event_status', 'sold')
            .order('ended_at', { ascending: false })
            .limit(PAGE + 1)
        : EMPTY,
      // profile_stats — garage-wide counts refreshed by recompute_profile_stats.
      supabase
        .from('profile_stats')
        .select('total_vehicles, vehicles_count, total_images, total_contributions')
        .eq('user_id', userId)
        .maybeSingle(),
    ]);

  if ('error' in listingsRes && listingsRes.error) throw listingsRes.error;
  const listings = (listingsRes.data || []).map((listing: any) => ({
    ...listing, source_url: listing.bat_listing_url, event_status: listing.listing_status,
    ended_at: listing.sale_date || listing.auction_end_date,
  }));
  const batBids = batBidsRes.data;
  // Platform comments from user_comments. Normalize the shape so the existing
  // header COMMENTS door (reads c.comment_text, c.posted_at, c.auction?.vehicle)
  // renders unchanged: alias created_at→posted_at and lift the embedded vehicle
  // under `auction.vehicle`.
  const platformComments = (auctionCommentsRes.data || []).slice(0, PAGE).map((c: any) => ({
    ...c,
    posted_at: c.created_at,
    auction: { vehicle: c.vehicle },
  }));
  const auctionWins = auctionWinsRes.data?.slice(0, PAGE);
  const profileStatsRow = (profileStatsRes as any)?.data ?? null;

  // Calculate stats.
  // Live computed counts are authoritative — profiles.total_* are dead columns
  // (all 0 in prod) and the old `profile.total_X || computed` let stale zeros
  // and live values mask each other.
  const stats: ProfileStats = {
    total_listings: ('count' in listingsRes ? listingsRes.count as number | null : null) ?? listings.length,
    total_bids: batBids?.length ?? 0,
    total_comments: platformComments.length,
    total_auction_wins: auctionWins?.length ?? 0,
    total_success_stories: 0, // success_stories table does not exist in prod
    member_since: profile.member_since || profile.created_at,
    total_vehicles: profileStatsRow?.total_vehicles ?? null,
    vehicles_count: profileStatsRow?.vehicles_count ?? null,
    total_images: profileStatsRow?.total_images ?? null,
    total_contributions: profileStatsRow?.total_contributions ?? null,
  };

  return {
    profile,
    stats,
    listings: listings || [],
    bids: batBids || [],
    comments: platformComments,
    auction_wins: auctionWins || [],
    reads_failed: [...('error' in batBidsRes && batBidsRes.error ? ['bids' as const] : []),
      ...('error' in auctionWinsRes && auctionWinsRes.error ? ['auction_wins' as const] : [])],
    reads_capped: [...((auctionCommentsRes.data?.length ?? 0) > PAGE ? ['comments' as const] : []),
      ...((auctionWinsRes.data?.length ?? 0) > PAGE ? ['auction_wins' as const] : [])],
    success_stories: [],
    comments_of_note: [],
  };
}

/**
 * Get public profile data by external identity (for unclaimed auction-house members)
 * Shows their activity even if they haven't claimed their identity yet.
 *
 * The five activity reads run side by side. `onPartial` is called once the identity is known and again as
 * each read answers, so a slow read holds back only its own section. The returned value is the last one.
 */
export async function getPublicProfileByExternalIdentity(
  externalIdentityId: string,
  onPartial?: (data: UserProfileData) => void,
): Promise<UserProfileData | null> {
  // Get the external identity
  const { data: externalIdentity, error: identityError } = await supabase
    .from('external_identities')
    .select('id, platform, handle, profile_url, display_name, claimed_by_user_id, first_seen_at, created_at')
    .eq('id', externalIdentityId)
    .single();

  if (identityError || !externalIdentity) return null;

  // If it's claimed, redirect to regular profile
  if (externalIdentity.claimed_by_user_id) {
    return getUserProfileData(externalIdentity.claimed_by_user_id);
  }

  const lists = { listings: [] as any[], comments: [] as any[], bids: [] as any[], auction_wins: [] as any[] };
  const pending = new Set<ProfileRead>(['listings', 'comments', 'bids', 'auction_wins', 'first_activity']);
  const failed = new Set<ProfileRead>();
  const capped = new Set<ProfileRead>();
  let bidCount: number | null = null;
  let memberSince: string | null = null;

  const snapshot = (): UserProfileData => ({
    // A synthetic profile for display
    profile: {
      id: `external-${externalIdentity.id}`,
      username: externalIdentity.handle,
      full_name: externalIdentity.display_name || externalIdentity.handle,
      avatar_url: null,
      bio: null,
      location: null,
      created_at: externalIdentity.created_at ?? null,
      member_since: memberSince,
    },
    stats: {
      total_listings: lists.listings.length,
      total_bids: bidCount ?? lists.bids.length,
      total_comments: lists.comments.length,
      total_auction_wins: lists.auction_wins.length,
      total_success_stories: 0,
      member_since: memberSince,
    },
    ...lists,
    reads_failed: [...failed],
    reads_pending: [...pending],
    reads_capped: [...capped],
    platform: externalIdentity.platform,
    success_stories: [],
    comments_of_note: [],
  });

  const read = async (name: ProfileRead, query: PromiseLike<{ data: any; error: any; count?: number | null }>, land: (rows: any[], count: number | null) => void) => {
    try {
      const { data, error, count } = await query;
      if (error) throw error;
      land(data || [], count ?? null);
    } catch (err) {
      console.warn(`[profileStats] ${name} read failed:`, err);
      failed.add(name);
    }
    pending.delete(name);
    onPartial?.(snapshot());
  };
  // The lists read one row past the page, which tells "100" from "100 or more" without a count.
  const page = (name: keyof typeof lists) => (rows: any[]) => {
    if (rows.length > PAGE) capped.add(name);
    lists[name] = rows.slice(0, PAGE);
  };

  // An identity belongs to one house. Naming it keeps these reads in idx_vehicle_events_{seller,buyer}_platform_ended
  // order, so they stop at the page instead of reading and sorting every event the member has.
  const events = (side: 'seller_external_identity_id' | 'buyer_external_identity_id') => supabase
    .from('vehicle_events')
    .select(`
      *,
      vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS})
    `)
    .eq(side, externalIdentity.id)
    .eq('source_platform', externalIdentity.platform);

  onPartial?.(snapshot());
  await Promise.all([
    read('listings', events('seller_external_identity_id')
      .order('ended_at', { ascending: false }).limit(PAGE + 1), page('listings')),
    read('auction_wins', events('buyer_external_identity_id').eq('event_status', 'sold')
      .order('ended_at', { ascending: false }).limit(PAGE + 1), page('auction_wins')),
    // Read the canonical author relation once (external_identity_id: canonical,
    // indexed, 99.9% filled; the retired twin stays NULL on rows since 2026-03).
    read('comments', supabase
      .from('auction_comments')
      .select(`
      *,
      auction:auction_events_canonical(*, vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS}))
    ,canonical:auction_events_canonical(id)`).or('auction_event_id.is.null,canonical.not.is.null')
      .eq('external_identity_id', externalIdentity.id)
      .is('bid_amount', null)
      .order('posted_at', { ascending: false })
      .limit(PAGE + 1),
      // Preserve the existing BaT source-link shape without duplicating comments.
      (rows) => page('comments')(rows.map(comment => comment.platform === 'bat'
        ? { ...comment, listing: comment.auction }
        : comment))),
    read('bids', supabase.from('auction_comments')
      .select(`id, vehicle_id, auction_event_id, bid_amount, posted_at, auction:auction_events_canonical(*, vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS})),canonical:auction_events_canonical(id)`, { count: 'exact' }).or('auction_event_id.is.null,canonical.not.is.null')
      .eq('external_identity_id', externalIdentity.id).not('bid_amount', 'is', null)
      .order('posted_at', { ascending: false }).limit(PAGE),
      (rows, count) => { lists.bids = rows; bidCount = count; }),
    read('first_activity', supabase.from('auction_comments').select('posted_at,canonical:auction_events_canonical(id)').or('auction_event_id.is.null,canonical.not.is.null')
      .eq('external_identity_id', externalIdentity.id).not('posted_at', 'is', null)
      .order('posted_at', { ascending: true }).limit(1),
      (rows) => { memberSince = rows[0]?.posted_at ?? null; }),
  ]);
  return snapshot();
}

/**
 * Get comprehensive organization profile data (BaT-style)
 */
export async function getOrganizationProfileData(orgId: string, preloaded?: { id?: unknown } | null): Promise<OrganizationProfileData> {
  // The organization row: the caller's when it already read `businesses.*` for this id (the profile page does),
  // otherwise read here.
  let organization: any = preloaded && preloaded.id === orgId ? preloaded : null;
  if (!organization) {
    const { data, error: orgError } = await supabase
      .from('businesses')
      .select('*')
      .eq('id', orgId)
      .single();
    if (orgError) throw orgError;
    organization = data;
  }

  // Get listings (vehicle_events + auction events)
  const { data: batEvents } = await supabase
    .from('vehicle_events')
    .select(`
      *,
      vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS})
    `)
    .eq('source_organization_id', orgId)
    .order('ended_at', { ascending: false })
    .limit(100);

  // auction_events doesn't have organization_id - need to join through vehicles
  // First get vehicle IDs for this organization
  const { data: orgVehicles } = await supabase
    .from('organization_vehicles')
    .select('vehicle_id')
    .eq('organization_id', orgId)
    .eq('status', 'active');
  
  const vehicleIds = orgVehicles?.map(ov => ov.vehicle_id).filter(Boolean) || [];

  const chunk = <T,>(arr: T[], size: number): T[][] => {
    if (size <= 0) return [arr];
    const out: T[][] = [];
    for (let i = 0; i < arr.length; i += size) out.push(arr.slice(i, i + size));
    return out;
  };

  // PostgREST encodes `.in()` as a URL query like `vehicle_id=in.(...)`.
  // Large org inventories can exceed URL limits and return 400. Chunk to keep requests small.
  const auctionListings: any[] = [];
  if (vehicleIds.length > 0) {
    const chunks = chunk(vehicleIds, 50);
    const results = await Promise.allSettled(
      chunks.map((ids) =>
        supabase
          .from('auction_events_canonical')
          .select(`
            *,
            vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS})
          `)
          .in('vehicle_id', ids)
          .order('auction_end_date', { ascending: false })
          .limit(100)
      )
    );

    for (const r of results) {
      if (r.status !== 'fulfilled') continue;
      if (r.value.error) continue;
      for (const row of r.value.data || []) auctionListings.push(row);
    }

    auctionListings.sort((a: any, b: any) => {
      const at = a?.auction_end_date ? new Date(a.auction_end_date).getTime() : 0;
      const bt = b?.auction_end_date ? new Date(b.auction_end_date).getTime() : 0;
      return bt - at;
    });
    auctionListings.splice(100);
  }

  // Get bids (from organization members)
  const { data: orgContributors } = await supabase
    .from('organization_contributors')
    .select('user_id')
    .eq('organization_id', orgId)
    .eq('status', 'active');

  const contributorIds = orgContributors?.map(oc => oc.user_id) || [];

  // TODO(ghost-ref 2026-07-12): auction_bids does not exist (half-built) — guarded; see docs/ledger/FINISH_ROADMAP.md
  // Was native-auction bids by profiles.id (bidder_id), joined to the also-missing auction_listings.
  // No repoint target: bat_bids/external_auction_bids key on platform usernames, not Nuke user ids.
  const bids: any[] = [];

  // Get comments (from organization members)
  let comments: any[] = [];
  if (contributorIds.length > 0) {
    // Get external identity IDs for contributors
    const { data: externalIdentities } = await supabase
      .from('external_identities')
      .select('id')
      .in('claimed_by_user_id', contributorIds);
    
    const identityIds = externalIdentities?.map(ei => ei.id) || [];
    
    if (identityIds.length > 0) {
      // ghost-ref 2026-07-12: bat_comments does not exist — repointed to unified auction_comments; see docs/ledger/FINISH_ROADMAP.md
      const { data: batComments } = await supabase
        .from('auction_comments')
        .select(`
          *,
          listing:auction_events(*, vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS}))
        ,canonical:auction_events_canonical(id)`).or('auction_event_id.is.null,canonical.not.is.null')
        // Filter the canonical author key, external_identity_id: 99.9% filled
        // after the 2026-10-06 backfill (key_auction_comment_authors) and served
        // by idx_auction_comments_external_identity (#680). The retired twin
        // author_external_identity_id is NULL on every row since 2026-03.
        .in('external_identity_id', identityIds)
        .order('posted_at', { ascending: false })
        .limit(100);

      comments = batComments || [];
    }
  }

  // Get auction wins
  const { data: auctionWins } = await supabase
    .from('vehicle_events')
    .select(`
      *,
      vehicle:vehicles(${PROFILE_VEHICLE_COLUMNS})
    `)
    .eq('source_organization_id', orgId)
    .eq('event_status', 'sold')
    .order('ended_at', { ascending: false })
    .limit(50);

  // ghost-ref 2026-07-26: public.success_stories, public.organization_services and
  // public.organization_website_mappings do NOT exist — to_regclass returns NULL
  // for all three, verified against the live DB. Each read 404'd on every
  // organization profile load, the result was destructured without an error
  // check, and the Stories and Services tabs rendered empty with no explanation.
  // Same class as the auction_bids / bat_comments ghost-refs above; see
  // docs/ledger/FINISH_ROADMAP.md. Not deleting the feature — there is nothing
  // to delete yet. When a table lands, restore the read here.
  const successStories: never[] = [];
  const services: never[] = [];
  const websiteMapping = null;

  // Seller track record — per-vehicle breakdown from organization_vehicles
  // Query directly (not from vehicleIds which caps at 1000) with seller-relevant types
  let sellerTrackRecord: SellerTrackRecord | null = null;
  {
    const SELLER_TYPES = ['owner', 'consigner', 'supplier_build', 'purchased_from', 'sold_by'];

    // Fetch org-vehicle links with joined vehicle data, serial batches to avoid rate limits
    const trackRecordVehicles: SellerVehicleRecord[] = [];
    const rawRows: Array<{ vehicle_id: string; relationship_type: string; vehicle: any }> = [];
    let offset = 0;
    const BATCH = 500;

    while (offset < 5000) { // Safety cap
      const { data: batch, error: batchErr } = await supabase
        .from('organization_vehicles')
        .select(`
          vehicle_id,
          relationship_type,
          vehicle:vehicles(id, year, make, model, sale_price, sale_date, bat_location, state)
        `)
        .eq('organization_id', orgId)
        .in('relationship_type', SELLER_TYPES)
        .range(offset, offset + BATCH - 1);

      if (batchErr || !batch || batch.length === 0) break;

      for (const row of batch) {
        const v = (row as any).vehicle;
        if (!v) continue;
        rawRows.push({ vehicle_id: v.id, relationship_type: row.relationship_type || 'sold_by', vehicle: v });
      }

      if (batch.length < BATCH) break;
      offset += BATCH;
    }

    // Relationship type priority: specific roles beat generic
    const REL_PRIORITY: Record<string, number> = {
      owner: 1, consigner: 2, supplier_build: 3, purchased_from: 4,
      buyer: 5, sold_by: 10, work_location: 11, service_provider: 12,
    };

    // Deduplicate: one row per vehicle, keeping the most specific relationship_type
    const bestByVehicle = new Map<string, typeof rawRows[0]>();
    for (const row of rawRows) {
      const existing = bestByVehicle.get(row.vehicle_id);
      if (!existing || (REL_PRIORITY[row.relationship_type] ?? 99) < (REL_PRIORITY[existing.relationship_type] ?? 99)) {
        bestByVehicle.set(row.vehicle_id, row);
      }
    }

    for (const row of bestByVehicle.values()) {
      const v = row.vehicle;
      trackRecordVehicles.push({
        vehicle_id: v.id,
        year: v.year,
        make: v.make,
        model: v.model,
        sale_price: v.sale_price,
        sale_date: v.sale_date,
        relationship_type: row.relationship_type,
        comment_count: null,
        nuke_estimate: null,
        estimate_confidence: null,
        comp_method: null,
      });
    }

    // Fetch nuke_estimates for these vehicles (serial batches to avoid rate limits)
    if (trackRecordVehicles.length > 0) {
      const allVids = trackRecordVehicles.map(v => v.vehicle_id);
      const estimateMap = new Map<string, { estimated_value: number; confidence_score: number; comp_method: string | null }>();
      const estChunks = chunk(allVids, 200);

      for (const ids of estChunks) {
        const { data: estBatch } = await supabase
          .from('nuke_estimates')
          .select('vehicle_id, estimated_value, confidence_score, comp_method')
          .in('vehicle_id', ids);
        for (const row of estBatch || []) {
          estimateMap.set(row.vehicle_id, row);
        }
        // Active pricing model (same estimate the feed serves) replaces the legacy v1 value where it exists
        const { data: currentBatch } = await supabase.rpc('nuke_estimate_current_many', { p_vehicle_ids: ids });
        for (const cur of (Array.isArray(currentBatch) ? currentBatch : []) as any[]) {
          const c = cur?.nuke_estimate_current_many ?? cur;
          if (c?.vehicle_id && c.estimated_value != null) {
            estimateMap.set(c.vehicle_id, { estimated_value: Number(c.estimated_value),
              confidence_score: Number(c.confidence_score ?? 0), comp_method: c.model_version ?? null });
          }
        }
      }

      for (const tv of trackRecordVehicles) {
        const est = estimateMap.get(tv.vehicle_id);
        if (est) {
          tv.nuke_estimate = est.estimated_value;
          tv.estimate_confidence = est.confidence_score;
          tv.comp_method = est.comp_method;
        }
      }
    }

    sellerTrackRecord = {
      vehicles_sold: trackRecordVehicles.sort((a, b) => {
        const da = a.sale_date ? new Date(a.sale_date).getTime() : 0;
        const db = b.sale_date ? new Date(b.sale_date).getTime() : 0;
        return db - da;
      }),
    };
  }

  // Calculate stats
  const stats: ProfileStats = {
    total_listings: organization.total_listings || ((batEvents?.length || 0) + (auctionListings?.length || 0)),
    total_bids: organization.total_bids || (bids?.length || 0),
    total_comments: organization.total_comments || (comments?.length || 0),
    total_auction_wins: organization.total_auction_wins || (auctionWins?.length || 0),
    total_success_stories: organization.total_success_stories || (successStories?.length || 0),
    member_since: organization.member_since || organization.created_at,
  };

  return {
    organization,
    stats,
    listings: [...(batEvents || []), ...auctionListings],
    bids: bids || [],
    comments: comments || [],
    auction_wins: auctionWins || [],
    success_stories: successStories || [],
    services: services || [],
    website_mapping: websiteMapping || null,
    seller_track_record: sellerTrackRecord,
  };
}

/**
 * Update user profile stats (call after activity changes)
 */
export async function updateUserProfileStats(userId: string): Promise<void> {
  const { error } = await supabase.rpc('update_user_profile_stats', {
    p_user_id: userId,
  });
  if (error) throw error;
}

/**
 * Update organization profile stats (call after activity changes)
 */
export async function updateOrganizationProfileStats(orgId: string): Promise<void> {
  const { error } = await supabase.rpc('update_organization_profile_stats', {
    p_org_id: orgId,
  });
  if (error) throw error;
}
