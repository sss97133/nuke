import { describe, expect, it, vi } from 'vitest';
import { createClient } from '@supabase/supabase-js';
import { readFileSync } from 'node:fs';
import { loadVehicleImpl, mergedTargetOf, PUBLIC_ROW_OR, selectBestHeroImage } from './loadVehicleData';

describe('profile fallback transport', () => {
  const id = '00000000-0000-0000-0000-0000000000a1';
  const target = '00000000-0000-0000-0000-0000000000b2';
  const vin = '1GCEK14K8EJ123456';
  async function load(row: Row | null, emptyRpc = false, options: {
    address?: string; vinRows?: unknown; vinStatus?: number; vinNetworkError?: boolean; rpc?: unknown; target?: Row | null;
  } = {}) {
    const requests: URL[] = [];
    const bodies: unknown[] = [];
    const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
      status, headers: { 'Content-Type': 'application/json' },
    });
    const fetcher = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      requests.push(url);
      bodies.push(typeof init?.body === 'string' ? JSON.parse(init.body) : null);
      if (url.pathname === '/rest/v1/rpc/vehicle_by_vin_public') {
        if (options.vinNetworkError) throw new TypeError('fixture connection failed');
        return json(options.vinRows === undefined ? [] : options.vinRows, options.vinStatus ?? 200);
      }
      if (url.pathname === '/rest/v1/rpc/get_vehicle_profile_data') {
        if (options.rpc !== undefined) return json(options.rpc);
        return emptyRpc ? json({ vehicle: null }) : json({ code: '57014', message: 'statement timeout' }, 500);
      }
      if (url.pathname === '/rest/v1/vehicles') {
        // Apply the filters the loader sends, as PostgREST does: or=(deleted_at.is.null,merged_into_vehicle_id.not.is.null)
        // and is_public=eq.true.
        const passes = (r: Row) => (url.searchParams.get('or') !== `(${PUBLIC_ROW_OR})`
            || r.deleted_at == null || r.merged_into_vehicle_id != null)
          && (url.searchParams.get('is_public') !== 'eq.true' || r.is_public === true);
        if (url.searchParams.get('id') === `eq.${target}` && options.target !== undefined) {
          const t = options.target && passes(options.target) ? options.target : null;
          return t ? json({ id: t.id }) : json({ code: 'PGRST116', message: 'No visible row' }, 406);
        }
        if (url.searchParams.get('id') !== `eq.${id}`) {
          return json({ code: '22P02', message: 'invalid input syntax for type uuid' }, 400);
        }
        if (!row || !passes(row)) return json({ code: 'PGRST116', message: 'No visible row' }, 406);
        // Return only the requested columns, as PostgREST does: merge routing must carry its field.
        const columns = new Set(url.searchParams.get('select')?.split(','));
        return json(Object.fromEntries(Object.entries(row).filter(([key]) => columns.has(key))));
      }
      if (url.pathname === '/rest/v1/vehicle_events') return json([]);
      return json({ code: 'PGRST205', message: 'Relation not found in schema cache' }, 404);
    });
    const supabase = createClient('https://profile-fallback.test', 'anonymous-fixture', {
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
      global: { fetch: fetcher },
    });
    const navigate = vi.fn(), setVehicle = vi.fn(), setLoading = vi.fn();
    const result = await loadVehicleImpl({
      vehicleId: options.address ?? id, session: null, supabase, navigate, setVehicle, setLoading,
      leadImageUrl: null, ranBatSyncRef: { current: null }, setIsPublic: vi.fn(),
      setLeadImageUrl: vi.fn(), setVehicleImages: vi.fn(), setTimelineEvents: vi.fn(), setAuctionPulse: vi.fn(),
    });
    return { result, requests, bodies, navigate, setVehicle, setLoading };
  }

  it.each([false, true])('loads the public record after an unusable RPC (empty=%s)', async empty => {
    const row = { id, is_public: true, year: 1977, make: 'Chevrolet', model: 'K5 Blazer', observation_count: 12, is_replica: true };
    const out = await load(row, empty);
    expect(out.setVehicle).toHaveBeenCalledWith(expect.objectContaining(row));
    expect(out.result.observationCount).toBe(12);
    expect(out.navigate).not.toHaveBeenCalled();
    expect(out.requests.map(url => url.pathname)).toEqual([
      '/rest/v1/rpc/get_vehicle_profile_data', '/rest/v1/vehicles', '/rest/v1/rpc/vehicle_descriptions_read',
      '/rest/v1/vehicle_events',
    ]);
    expect(out.requests[1].searchParams.get('id')).toBe(`eq.${id}`);
    expect(out.setLoading).toHaveBeenLastCalledWith(false);
  });

  it('routes the profile reader\'s two-key merge answer for a deleted stub (20261125225500)', async () => {
    const out = await load(null, false, { rpc: { vehicle: { id, merged_into_vehicle_id: target } } });
    expect(out.navigate).toHaveBeenCalledWith(`/vehicle/${target}`, { replace: true });
    expect(out.setVehicle).not.toHaveBeenCalled();
    expect(out.requests.map(url => url.pathname)).toEqual(['/rest/v1/rpc/get_vehicle_profile_data']);
  });

  it('the fallback opens a car only where vehicle_publicly_readable does (same filter as the SQL body)', () => {
    const sql = readFileSync(new URL('../../../../supabase/migrations/20261125214500_vehicle_row_read_deleted_gate.sql', import.meta.url), 'utf8');
    const body = sql.match(/SELECT coalesce\(p_is_public, false\) AND \((.+)\)\n/)?.[1];
    expect(body).toBe('p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL');
    const asFilter = body!.split(' OR ').map(t => t.replace(/^p_/, '').replace(/ IS NOT NULL$/, '.not.is.null').replace(/ IS NULL$/, '.is.null'));
    expect(asFilter.join(',')).toBe(PUBLIC_ROW_OR);
  });

  it('a deleted, unmerged car the reader answers as missing stays missing through the fallback', async () => {
    const out = await load({ id, is_public: true, deleted_at: '2026-11-01T00:00:00Z', merged_into_vehicle_id: null }, true);
    expect(out.requests[1].searchParams.get('or')).toBe(`(${PUBLIC_ROW_OR})`);
    expect(out.setVehicle).toHaveBeenLastCalledWith(null);
    expect(out.navigate).not.toHaveBeenCalled();
  });

  it('a deleted stub whose target is private is missing through the fallback, never routed', async () => {
    const out = await load({ id, is_public: true, deleted_at: '2026-11-01T00:00:00Z', merged_into_vehicle_id: target }, true,
      { target: { id: target, is_public: false, deleted_at: null, merged_into_vehicle_id: null } });
    expect(out.navigate).not.toHaveBeenCalled();
    expect(out.setVehicle).toHaveBeenLastCalledWith(null);
    expect(out.requests[2].searchParams.get('is_public')).toBe('eq.true');
  });

  it('a deleted stub whose target is public routes there through the fallback', async () => {
    const out = await load({ id, is_public: true, deleted_at: '2026-11-01T00:00:00Z', merged_into_vehicle_id: target }, true,
      { target: { id: target, is_public: true, deleted_at: null, merged_into_vehicle_id: null } });
    expect(out.navigate).toHaveBeenCalledWith(`/vehicle/${target}`, { replace: true });
    expect(out.setVehicle).not.toHaveBeenCalled();
  });

  it('routes a merged fallback record to its target before displaying the stub', async () => {
    const out = await load({ id, is_public: true, merged_into_vehicle_id: target });
    expect(out.navigate).toHaveBeenCalledWith(`/vehicle/${target}`, { replace: true });
    expect(out.setVehicle).not.toHaveBeenCalled();
    expect(out.requests).toHaveLength(2);
  });

  it('retains the anonymous private-record refusal', async () => {
    const out = await load({ id, is_public: false });
    expect(out.navigate).toHaveBeenCalledWith('/login');
    expect(out.setVehicle).not.toHaveBeenCalled();
  });

  it('leaves a denied or missing fallback record undisplayed', async () => {
    const out = await load(null);
    expect(out.setVehicle).toHaveBeenCalledWith(null);
    expect(out.navigate).not.toHaveBeenCalled();
    expect(out.setLoading).toHaveBeenLastCalledWith(false);
  });

  it('resolves a VIN address through the existing normalized indexed reader and routes all profile reads to its UUID', async () => {
    const row = { id, vin, is_public: true, year: 1984, make: 'Chevrolet', model: 'K5 Blazer', observation_count: 12 };
    const out = await load(row, false, { address: vin.toLowerCase(), vinRows: [{ id, vin: ` ${vin.toLowerCase()} ` }] });
    expect(out.requests.map(url => url.pathname)).toEqual(['/rest/v1/rpc/vehicle_by_vin_public']);
    expect(out.bodies).toEqual([{ p_vin: vin }]);
    expect(out.navigate).toHaveBeenCalledWith(`/vehicle/${id}`, { replace: true });
    expect(out.setVehicle).not.toHaveBeenCalled();
    expect(out.setLoading).toHaveBeenLastCalledWith(false);
    // Follow the address replacement through the unchanged actual UUID transport/fallback.
    const profile = await load(row);
    expect(profile.requests[0].pathname).toBe('/rest/v1/rpc/get_vehicle_profile_data');
    expect(profile.bodies[0]).toEqual({ p_vehicle_id: id });
    expect(profile.requests[1].searchParams.get('id')).toBe(`eq.${id}`);
    expect(profile.requests.every(url => !url.searchParams.has('vin'))).toBe(true);
    expect(profile.setVehicle).toHaveBeenCalledWith(expect.objectContaining(row));
  });

  it.each([
    [], [{ id, vin }, { id: target, vin }], null, { id, vin },
    [{ id: 'not-a-uuid', vin }], [{ id, vin: 'WP0ZZZ91ZES123456' }], [{ id }],
  ].map(vinRows => ({ vinRows })))('refuses missing, ambiguous or malformed VIN resolution without choosing a record: $vinRows', async ({ vinRows }) => {
    const out = await load(null, false, { address: vin, vinRows });
    expect(out.requests.map(url => url.pathname)).toEqual(['/rest/v1/rpc/vehicle_by_vin_public']);
    expect(out.setVehicle).toHaveBeenCalledWith(null);
    expect(out.navigate).not.toHaveBeenCalled();
    expect(out.setLoading).toHaveBeenLastCalledWith(false);
  });

  it('refuses a denied VIN reader without falling back to a broader VIN or UUID query', async () => {
    const out = await load(null, false, { address: vin,
      vinRows: { code: '42501', message: 'permission denied' }, vinStatus: 403 });
    expect(out.requests.map(url => url.pathname)).toEqual(['/rest/v1/rpc/vehicle_by_vin_public']);
    expect(out.setVehicle).toHaveBeenCalledWith(null);
    expect(out.navigate).not.toHaveBeenCalled();
  });

  it('refuses a VIN transport failure without querying another identity path', async () => {
    const out = await load(null, false, { address: vin, vinNetworkError: true });
    expect(out.requests.map(url => url.pathname)).toEqual(['/rest/v1/rpc/vehicle_by_vin_public']);
    expect(out.setVehicle).toHaveBeenCalledWith(null);
    expect(out.navigate).not.toHaveBeenCalled();
    expect(out.setLoading).toHaveBeenLastCalledWith(false);
  });

  it('retains private-record refusal and merged-target routing after the VIN address resolves', async () => {
    const resolved = await load(null, false, { address: vin, vinRows: [{ id, vin }] });
    expect(resolved.navigate).toHaveBeenCalledWith(`/vehicle/${id}`, { replace: true });
    const hidden = await load({ id, is_public: false });
    expect(hidden.navigate).toHaveBeenCalledWith('/login');
    expect(hidden.setVehicle).not.toHaveBeenCalled();
    const merged = await load({ id, is_public: true, merged_into_vehicle_id: target });
    expect(merged.navigate).toHaveBeenCalledWith(`/vehicle/${target}`, { replace: true });
    expect(merged.setVehicle).not.toHaveBeenCalled();
  });
});

type Row = Record<string, unknown>;
const photo = (id: string, extra: Row = {}): Row => ({
  id, image_url: `https://images.example/${id}.jpg`, source: 'external_import',
  created_at: '2026-02-21T12:00:00Z', ...extra,
});

// Keep primary and recent reads separate: this reproduces a primary that is
// outside the recent limit, rather than accidentally putting it in that window.
function imageClient(recent: Row[], primaries: Row[] = []) {
  const calls: { filters: Record<string, unknown>; limit: number }[] = [];
  return {
    calls,
    from: vi.fn(() => {
      const call = { filters: {} as Record<string, unknown>, limit: 0 };
      calls.push(call);
      const query: any = {
        select: vi.fn(() => query),
        eq: vi.fn((key, value) => { call.filters[key] = value; return query; }),
        order: vi.fn(() => query),
        limit: vi.fn((limit) => { call.limit = limit; return query; }),
        then: (resolve: (value: unknown) => unknown, reject: (error: unknown) => unknown) =>
          Promise.resolve({ data: call.filters.is_primary === true ? primaries : recent, error: null })
            .then(resolve, reject),
      };
      return query;
    }),
  };
}

const selected = (rows: Row[], primaryImageUrl?: string) =>
  selectBestHeroImage('fixture-vehicle', imageClient(rows), primaryImageUrl, rows);

describe('selectBestHeroImage', () => {
  it('retains an older explicit primary outside the newest 60 imported images', async () => {
    const recent = Array.from({ length: 60 }, (_, i) => photo(`new-import-${i}`));
    const primary = photo('original-primary', { is_primary: true, created_at: '2026-01-26T12:00:00Z' });
    const client = imageClient(recent, [primary]);
    expect((await selectBestHeroImage('older-primary', client))?.url).toBe(primary.image_url);
    expect(client.calls).toEqual([
      { filters: { vehicle_id: 'older-primary', vehicle_image_gallery_eligible: true }, limit: 60 },
      { filters: { vehicle_id: 'older-primary', is_primary: true, vehicle_image_gallery_eligible: true }, limit: 10 },
    ]);
    expect(client.from.mock.calls).toEqual([['vehicle_images_public'], ['vehicle_images_public']]);
  });

  it.each(['jpg', ' JPG ', 'jpeg', 'png', 'file:///local.png'])('passes over an unusable primary %s', async image_url => {
    const invalid = photo('broken', { is_primary: true, image_url });
    const usable = photo('exterior');
    expect((await selected([invalid, usable]))?.url).toBe(usable.image_url);
    expect(await selected([invalid], String(usable.image_url))).toBeNull();
  });

  it('tries another size of the same screened photograph before giving up', async () => {
    const medium_url = 'https://images.example/primary-medium.jpg';
    const primary = photo('primary', { is_primary: true, large_url: 'jpg', medium_url });
    expect((await selected([primary]))?.url).toBe(medium_url);
    expect((await selected([{ ...primary, medium_url: '  PNG  ' }]))?.url).toBe(primary.image_url);
    expect(await selected([{ ...primary, is_sensitive: true }])).toBeNull();
  });

  it('still prefers the newest eligible owner exterior to an older explicit primary', async () => {
    const old = photo('old', { is_primary: true, source: 'iphoto', vehicle_zone: 'ext_front', taken_at: '2026-01-01T12:00:00Z' });
    const newest = photo('newest', { source: 'iphoto', vehicle_zone: 'ext_front_driver', taken_at: '2026-05-24T12:00:00Z' });
    expect((await selected([old, newest]))?.url).toBe(newest.image_url);
  });

  it('finds the explicit primary even with a partial prefetched image list', async () => {
    const primary = photo('original', { is_primary: true });
    const client = imageClient([], [primary]);
    expect((await selectBestHeroImage('prefetch-without-primary', client, null, [photo('new')]))?.url).toBe(primary.image_url);
    expect(client.calls).toHaveLength(1);
    expect(client.calls[0].filters.vehicle_image_gallery_eligible).toBe(true);
  });

  it.each([
    { is_document: true }, { vehicle_zone: 'int_dashboard' },
    { vehicle_zone: 'mech_engine_bay' }, { vehicle_zone: 'mech_transmission' },
    { vehicle_zone: 'ext_undercarriage' }, { vehicle_zone: 'detail_vin' },
    { vehicle_zone: 'panel_hood' }, { vehicle_zone: 'wheel_fl' },
    { category: 'documentation' }, { image_type: 'receipt_document' },
    { angle: 'interior_dashboard' }, { ai_detected_angle: 'engine_bay' },
  ])('excludes known non-heroes at primary and scored fallback stages: %j', async (classification) => {
    const invalid = photo('invalid', { is_primary: true, photo_quality_score: 1000, ...classification });
    const fallback = photo('unknown');
    expect((await selected([invalid, fallback], String(invalid.image_url)))?.url).toBe(fallback.image_url);
    expect(await selected([invalid], String(invalid.image_url))).toBeNull();
  });

  it.each([
    { is_sensitive: true }, { is_superseded: true }, { is_duplicate: true },
    { image_vehicle_match_status: 'mismatch' }, { image_vehicle_match_status: 'unrelated' },
    { vision_gate_status: 'rejected_personal' }, { vision_gate_status: 'rejected_misattributed' },
    { vision_gate_status: 'rejected' },
  ])('does not display a blocked primary or revive its vehicle URL: %j', async (flags) => {
    const invalid = photo('blocked', { is_primary: true, ...flags });
    expect(await selected([invalid], String(invalid.image_url))).toBeNull();
  });

  it('keeps an unknown pending image eligible without manufacturing classification', async () => {
    const unknown = photo('unclassified', { category: 'general', angle: 'unknown', ai_processing_status: 'pending' });
    expect(await selected([unknown])).toEqual({ url: unknown.image_url, meta: {} });
    expect(unknown).not.toHaveProperty('vehicle_zone');
  });

  it('does not promote an unchecked vehicle URL when rows are absent', async () => {
    expect(await selectBestHeroImage('no-image-rows', imageClient([]), 'https://images.example/unchecked.jpg')).toBeNull();
  });

  it('does not let a promo graphic primary win the hero when a vehicle photograph exists', async () => {
    const promo = photo('car-week-card', {
      is_primary: true,
      position: 0,
      image_url: 'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_Mohr-Imports-Welcome-to-Car-Week-Cards-01-32931.png',
    });
    const beauty = photo('beauty', {
      position: 1,
      image_url: 'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_porsche-993-rs-black-45-72450.jpg',
    });
    const later = photo('later', {
      position: 10,
      image_url: 'https://bringatrailer.com/wp-content/uploads/2025/07/Porsche-993-RS-Black-51-17884.jpg',
    });
    expect((await selected([promo, beauty, later], String(promo.image_url)))?.url).toBe(beauty.image_url);
  });

  it('still uses a promo graphic when it is the only eligible image', async () => {
    const promo = photo('car-week-card', {
      is_primary: true,
      image_url: 'https://bringatrailer.com/wp-content/uploads/2025/07/1995_porsche_911-carrera-rs_Mohr-Imports-Welcome-to-Car-Week-Cards-01-32931.png',
    });
    expect((await selected([promo]))?.url).toBe(promo.image_url);
  });
});

describe('mergedTargetOf', () => {
  const target = '83f6f033-a3c3-4cf4-a85e-a60d2c588838';
  it('names the record a merged-away vehicle was folded into', () => {
    expect(mergedTargetOf({ id: '8bde1dda-ebb4-480e-8942-e561feb36667', merged_into_vehicle_id: target })).toBe(target);
  });
  it('names nothing for a live vehicle, a missing pointer, or a pointer to itself', () => {
    expect(mergedTargetOf({ id: target, merged_into_vehicle_id: null })).toBeNull();
    expect(mergedTargetOf({ id: target })).toBeNull();
    expect(mergedTargetOf({ id: target, merged_into_vehicle_id: target })).toBeNull();
    expect(mergedTargetOf({ id: 'x', merged_into_vehicle_id: 'short' })).toBeNull();
    expect(mergedTargetOf(null)).toBeNull();
  });
});
