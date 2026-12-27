import { beforeEach, describe, expect, it, vi } from 'vitest';
import { readMarketplacePortrait } from './marketplacePortrait';

const http = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', async () => {
  const { createClient } = await import('@supabase/supabase-js');
  return { supabase: createClient('https://project.example', 'test-publishable', {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
    global: { fetch: http },
  }) };
});

const row = {
  source: 'facebook_marketplace', url: 'https://www.facebook.com/marketplace/item/987654321/', image: null,
  vehicle_id: '00000000-0000-4000-8000-000000000001', event_id: '00000000-0000-4000-8000-000000000002',
};
const published = { id: '00000000-0000-4000-8000-000000000003', vehicle: { id: row.vehicle_id, ad: [{ id: row.event_id }] } };
const response = (v: unknown) => new Response(JSON.stringify(v), { headers: { 'Content-Type': 'application/json' } });
const read = () => readMarketplacePortrait(row, new AbortController().signal);

describe('the public Marketplace portrait', () => {
  beforeEach(() => { http.mockReset(); });

  it('requires the public primary, the vehicle, the listing event and the stored object to agree', async () => {
    http.mockResolvedValueOnce(response([published])).mockResolvedValueOnce(response(false));
    const path = 'vehicle-images/' + row.vehicle_id + '/facebook_marketplace/987654321.jpg';
    const url = 'https://project.example/storage/v1/object/public/' + path;
    expect(await read()).toBe(url);
    const request = new URL(http.mock.calls[0][0]);
    expect(request.pathname).toBe('/rest/v1/vehicle_images_public');
    const filters = request.searchParams;
    expect(filters.get('select')).toContain('vehicles!inner(id,ad:vehicle_events!inner(id))');
    expect(filters.get('vehicle_id')).toBe('eq.' + row.vehicle_id);
    expect(filters.get('vehicle.ad.id')).toBe('eq.' + row.event_id);
    expect(filters.get('vehicle.ad.source_listing_id')).toBe('eq.987654321');
    for (const column of ['vehicle.ad.source_url', 'vehicle.listing_url']) {
      expect(filters.get(column)).toContain(row.url);
    }
    for (const column of ['vehicle.primary_image_url', 'image_url', 'source_url']) {
      expect(filters.get(column)).toBe('eq.' + url);
    }
    expect(filters.get('storage_path')).toBe('eq.' + path);
    expect(filters.get('vehicle.is_public')).toBe('eq.true');
    expect(filters.get('vehicle.deleted_at')).toBe('is.null');
    expect(filters.get('vehicle.or')).toContain('non_vehicle_item');
    expect(filters.get('is_primary')).toBe('eq.true');
    expect(filters.get('is_sensitive')).toBe('is.false');
    expect(filters.get('user_id')).toBe('is.null');
    expect(filters.get('is_external')).toBe('is.false');
    expect(filters.get('or')).toContain('mismatch,unrelated');
    expect(filters.get('is_approved')).toBe('eq.true');
    expect(filters.get('redaction_level')).toBe('eq.none');
    expect(filters.get('verification_status')).toBe('eq.approved');
    expect(filters.get('vision_gate_status')).toBe('in.(pending,approved)');
    for (const field of ['is_document', 'doc_flag', 'is_superseded', 'is_duplicate']) {
      expect(filters.get(field)).toBe('not.is.true');
    }
    expect(new URL(http.mock.calls[1][0]).pathname).toBe('/rest/v1/rpc/vehicle_image_privacy_withheld');
    expect(JSON.parse(http.mock.calls[1][1].body)).toEqual({ p_image_id: published.id });
  });

  it('does no lookup for a supplied cover, a malformed identity or a different source', async () => {
    for (const change of [{ url: null }, { url: row.url + '?ref=other' }, { url: row.url.replace('.com', '.com.invalid') },
      { vehicle_id: 'missing' }, { event_id: '' }, { source: 'craigslist' }, { image: 'https://img.example/lead' }]) {
      expect(await readMarketplacePortrait({ ...row, ...change }, new AbortController().signal)).toBeNull();
    }
    expect(http).not.toHaveBeenCalled();
  });

  it('leaves a gap when the object is missing or ambiguous', async () => {
    http.mockResolvedValueOnce(response([])).mockResolvedValueOnce(response([published, published]));
    expect(await read()).toBeNull();
    await expect(read()).rejects.toBeTruthy();
    expect(http).toHaveBeenCalledTimes(2);
  });

  it.each([true, null])('requires explicit privacy clearance, received %s', async decision => {
    http.mockResolvedValueOnce(response([published])).mockResolvedValueOnce(response(decision));
    expect(await read()).toBeNull();
  });
});
