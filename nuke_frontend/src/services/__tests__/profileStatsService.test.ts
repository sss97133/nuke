import { beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({
  identity: { id: 'source-account', platform: 'bat', handle: 'fixture', claimed_by_user_id: null as string | null },
  comments: [] as any[], events: [] as any[], held: [] as Array<() => void>, hold: '', listings: [] as any[], listingError: null as any, commentError: null as any, eventError: null as any, eventErrorField: '', reads: [] as any[],
}));

vi.mock('../../lib/supabase', () => ({ supabase: { from(table: string) {
  const read = { table, filters: [] as Array<[string, any]>, nulls: [] as string[], nonnulls: [] as string[], fields: '', or: '', limit: 0, ascending: false };
  fixture.reads.push(read);
  const result = () => {
    if (table === 'external_identities') return { data: read.filters.some(([field]) => field === 'id') ? fixture.identity : [fixture.identity], error: null };
    if (table === 'profiles') return { data: { id: 'nuke-user', username: 'nuke-fixture' }, error: null };
    if (table === 'user_comments') return { data: [{ id: 'platform-comment', user_id: 'nuke-user', vehicle: null }], error: null };
    if (table === 'bat_listings') return { data: fixture.listings, count: fixture.listings.length, error: fixture.listingError };
    if (table === 'vehicle_events' && read.filters.some(([field]) => field === fixture.eventErrorField)) return { data: null, error: fixture.eventError };
    if (table === 'vehicle_events') return { data: fixture.events.filter(e => read.filters.every(([field, value]) => Array.isArray(value) ? value.includes(e[field]) : e[field] === value)).slice(0, read.limit), error: null };
    if (table !== 'auction_comments') return { data: [], error: null };
    if (fixture.commentError) return { data: null, error: fixture.commentError };
    const rows = fixture.comments.filter(c => read.filters.every(([field, value]) => c[field] === value)
      && read.nulls.every(field => c[field] == null) && read.nonnulls.every(field => c[field] != null)
      && (!read.or.includes('canonical.not.is.null') || c.auction_event_id == null || c.canonical != null));
    if (read.ascending) rows.sort((a,b) => String(a.posted_at).localeCompare(String(b.posted_at)));
    return { data: rows.slice(0, read.limit), count: rows.length, error: null };
  };
  const query: any = {
    select(fields: string) { read.fields = fields; return query; },
    eq(field: string, value: any) { read.filters.push([field, value]); return query; },
    in(field: string, value: any) { read.filters.push([field, value]); return query; },
    or(filter: string) { read.or = filter; return query; },
    is(field: string) { read.nulls.push(field); return query; },
    not(field: string) { read.nonnulls.push(field); return query; },
    order(_field: string, options: any) { read.ascending = options?.ascending === true; return query; },
    limit(n: number) { read.limit = n;
      if (table === fixture.hold && read.nulls.includes('bid_amount')) return new Promise(done => fixture.held.push(() => done(result())));
      return Promise.resolve(result()); },
    single() { return Promise.resolve(result()); },
    maybeSingle() { return Promise.resolve({ data: null, error: null }); },
    then(resolve: any, reject: any) { return Promise.resolve(result()).then(resolve, reject); },
  };
  return query;
} } }));

import { getPublicProfileByExternalIdentity } from '../profileStatsService';

const parent = { id: 'auction', source_url: 'https://bringatrailer.com/listing/fixture/', vehicle: { id: 'public-vehicle' } };
beforeEach(() => {
  fixture.identity = { id: 'source-account', platform: 'bat', handle: 'fixture', claimed_by_user_id: null };
  fixture.eventErrorField = ''; fixture.eventError = { code: '57014', message: 'reader timeout' };
  fixture.events = []; fixture.held = []; fixture.hold = '';
  fixture.commentError = null; fixture.listingError = null; fixture.listings = []; fixture.reads = [];
  fixture.comments = [
    { id: 'first', platform: 'bat', author_external_identity_id: 'source-account', external_identity_id: 'source-account', bid_amount: null, auction: parent },
    { id: 'second', platform: 'bat', author_external_identity_id: null, external_identity_id: 'source-account', bid_amount: null, auction: parent },
    { id: 'different-author', platform: 'bat', author_external_identity_id: 'source-account', external_identity_id: 'someone-else', bid_amount: null, auction: parent },
    { id: 'bid', platform: 'bat', author_external_identity_id: 'source-account', external_identity_id: 'source-account', bid_amount: 100, auction: parent },
  ];
});

describe('public source-account comments', () => {
  it('shows canonical nonbid authors once, including records without the legacy pointer', async () => {
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.comments.map(c => c.id)).toEqual(['first', 'second']);
    expect(profile?.stats.total_comments).toBe(2);
    expect(profile?.comments[0].listing.source_url).toBe(parent.source_url);
    expect(profile?.comments[0].auction.vehicle.id).toBe('public-vehicle');
    const reads = fixture.reads.filter(r => r.table === 'auction_comments' && r.nulls.includes('bid_amount'));
    expect(reads).toHaveLength(1);
    expect(reads[0].limit).toBe(101);
  });

  it('does not turn a failed source query into a zero-comment profile', async () => {
    fixture.commentError = { code: '57014', message: 'Comment reader timed out' };
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(new Set(profile?.reads_failed)).toEqual(new Set(['comments', 'bids', 'first_activity']));
    expect(profile?.profile.username).toBe('fixture');
  });

  it('retains a real empty indexed comment set as zero', async () => {
    fixture.comments = [];
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.stats.total_comments).toBe(0);
    expect(profile?.comments).toEqual([]);
  });
  it('uses canonical bid events and the earliest observed activity instead of ingestion as membership', async () => {
    Object.assign(fixture.identity, { first_seen_at: '2026-09-01', created_at: '2026-09-01' });
    fixture.comments[0].posted_at = '2019-01-01T00:00:00Z';
    fixture.comments[3].posted_at = '2018-01-01T00:00:00Z';
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.bids.map(b => b.id)).toEqual(['bid']);
    expect(profile?.stats.total_bids).toBe(1);
    expect(profile?.profile.member_since).toBe('2018-01-01T00:00:00Z');
    expect(profile?.profile.created_at).toBe('2026-09-01');
  });

  it.each([['seller_external_identity_id', 'listings'], ['buyer_external_identity_id', 'auction_wins']])(
    'keeps the page and names the list when the %s read fails', async (field, list) => {
      fixture.eventErrorField = field;
      const profile = await getPublicProfileByExternalIdentity('source-account');
      expect(profile?.reads_failed).toEqual([list]);
      expect(profile?.comments.map(c => c.id)).toEqual(['first', 'second']);
    });

  it("shows a Cars & Bids member's own listings and wins, and names the house", async () => {
    fixture.identity.platform = 'cars_and_bids';
    fixture.events = [
      { id: 'win', source_platform: 'cars_and_bids', event_status: 'sold', buyer_external_identity_id: 'source-account' },
      { id: 'sale', source_platform: 'cars_and_bids', event_status: 'reserve_not_met', seller_external_identity_id: 'source-account' },
    ];
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.auction_wins.map(e => e.id)).toEqual(['win']);
    expect(profile?.listings.map(e => e.id)).toEqual(['sale']);
    expect(profile?.platform).toBe('cars_and_bids');
  });

  it("counts a claimed account's wins on every house", async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user';
    fixture.events = ['bat', 'cars_and_bids'].map(source_platform => (
      { id: source_platform, source_platform, event_status: 'sold', buyer_external_identity_id: 'source-account' }));
    expect((await getPublicProfileByExternalIdentity('source-account'))?.auction_wins.map(e => e.id)).toEqual(['bat', 'cars_and_bids']);
  });

  it('shows the identity and every other section while the comments read is still running', async () => {
    fixture.hold = 'auction_comments';
    fixture.events = [{ id: 'win', source_platform: 'bat', event_status: 'sold', buyer_external_identity_id: 'source-account' }];
    const seen: any[] = [];
    const done = getPublicProfileByExternalIdentity('source-account', p => seen.push(p));
    await vi.waitFor(() => expect(seen.at(-1)?.reads_pending).toEqual(['comments']));
    expect(seen[0].profile.username).toBe('fixture');
    expect(seen[0].reads_pending).toHaveLength(5);
    expect(seen.at(-1).auction_wins.map((e: any) => e.id)).toEqual(['win']);
    fixture.held.forEach(release => release());
    expect((await done)?.reads_pending).toEqual([]);
    expect(seen.at(-1).comments).toHaveLength(2);
  });

  it.each([[100, []], [101, ['listings']]])('marks a list cut at the page limit (%i events)', async (n, capped) => {
    fixture.events = Array.from({ length: n as number }, (_, i) => ({ id: `e${i}`, source_platform: 'bat', seller_external_identity_id: 'source-account' }));
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect([profile?.stats.total_listings, profile?.reads_capped]).toEqual([100, capped]);
  });

  it('reports no failed read when a member has no listings or wins', async () => {
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect([profile?.reads_failed, profile?.listings, profile?.auction_wins]).toEqual([[], [], []]);
  });

  it('names failed bids and wins on a claimed account', async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user'; fixture.eventErrorField = 'buyer_external_identity_id';
    expect((await getPublicProfileByExternalIdentity('source-account'))?.reads_failed).toEqual(['bids', 'auction_wins']);
  });

  it('retains the existing claimed-account route and its distinct Nuke comments', async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user';
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.profile.id).toBe('nuke-user');
    expect(profile?.comments.map(c => c.id)).toEqual(['platform-comment']);
    expect(fixture.reads.some(r => r.table === 'auction_comments')).toBe(false);
  });

  it('uses the linked BaT handle and canonical id to retain native listings missing from event folds', async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user';
    fixture.listings = [{ id: 'native-listing', bat_listing_url: 'https://bringatrailer.com/listing/fixture/', listing_status: 'sold', auction_end_date: '2026-01-01', vehicle: null }];
    const profile = await getPublicProfileByExternalIdentity('source-account');
    expect(profile?.stats.total_listings).toBe(1);
    expect(profile?.listings[0].source_url).toBe(fixture.listings[0].bat_listing_url);
    const native = fixture.reads.find(r => r.table === 'bat_listings')!;
    expect(native.or).toContain('seller_username.eq."fixture"');
    expect(native.or).toContain('seller_external_identity_id.in.(source-account)');
    expect(fixture.reads.some(r => r.table === 'vehicle_events' && r.filters.some(([key]: [string, unknown]) => key === 'seller_external_identity_id'))).toBe(false);
  });

  it('does not present failed native listing reads as zero seller activity', async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user'; fixture.listingError = { code: '57014', message: 'reader timeout' };
    await expect(getPublicProfileByExternalIdentity('source-account')).rejects.toEqual(fixture.listingError);
  });
  it('quotes exact source handles without changing their characters or admitting filter clauses', async () => {
    fixture.identity.claimed_by_user_id = 'nuke-user'; fixture.identity.handle = 'quoted"handle,with\\slash';
    await getPublicProfileByExternalIdentity('source-account');
    const native = fixture.reads.find(r => r.table === 'bat_listings')!;
    expect(native.or).toContain(`seller_username.eq.${JSON.stringify(fixture.identity.handle)}`);
  });
});


it('filters duplicate-linked history before the profile comment limit and count while retaining unkeyed testimony', async () => {
  const normal = fixture.comments[0], unkeyed = fixture.comments[1];
  fixture.comments = [...Array.from({length: 200}, (_,n) => ({...normal,id:`duplicate-${n}`,auction_event_id:'duplicate',canonical:null})),
    {...normal,auction_event_id:'canonical',canonical:{id:'canonical'}}, {...unkeyed,auction_event_id:null,canonical:null}];
  const profile = await getPublicProfileByExternalIdentity('source-account');
  expect(profile?.comments.map(c => c.id)).toEqual(['first','second']);
  expect(profile?.stats.total_comments).toBe(2);
  expect(fixture.reads.filter(r => r.table === 'auction_comments').every(r => r.or === 'auction_event_id.is.null,canonical.not.is.null')).toBe(true);
});
