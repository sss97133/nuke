import { describe, it, expect, vi, beforeEach } from 'vitest';

// A link the caller cannot read: the existence check returns nothing, and the insert answers 23505 from the unique key
// (organization_id, vehicle_id, relationship_type). Both writers treat that as "already linked".
let insertError: { code: string; message: string } | null = null;
const inserted: unknown[] = [];

vi.mock('../lib/supabase', () => {
  const chain: any = {
    select: () => chain,
    eq: () => chain,
    maybeSingle: async () => ({ data: null, error: null }),
    update: () => chain,
    insert: async (row: unknown) => {
      inserted.push(row);
      return { error: insertError };
    },
  };
  return { supabase: { from: () => chain } };
});

import { organizationFromSource } from './organizationFromSource';
import { ImageDuplicateLinker } from './imageDuplicateLinker';
import type { supabase } from '../lib/supabase';

beforeEach(() => {
  insertError = null;
  inserted.length = 0;
});

describe('organization_vehicles link writers on a link the caller cannot read', () => {
  it('organizationFromSource returns the organization on 23505', async () => {
    vi.spyOn(organizationFromSource as any, 'findOrCreateOrganization').mockResolvedValue('org-1');
    insertError = { code: '23505', message: 'duplicate key value violates unique constraint' };
    await expect(organizationFromSource.linkVehicleToSourceOrganization('veh-1', 'bat')).resolves.toBe('org-1');
    expect(inserted).toHaveLength(1);
  });

  it('organizationFromSource still returns null on any other error', async () => {
    vi.spyOn(organizationFromSource as any, 'findOrCreateOrganization').mockResolvedValue('org-1');
    insertError = { code: '42501', message: 'permission denied' };
    await expect(organizationFromSource.linkVehicleToSourceOrganization('veh-1', 'bat')).resolves.toBeNull();
  });

  it.each([
    { code: '23505', message: 'duplicate key value violates unique constraint', present: true },
    { code: '42501', message: 'permission denied', present: false },
  ])('imageDuplicateLinker uses the scoped client and reports link present=$present on $code', async ({ code, message, present }) => {
    // Reach the relationship writer through the public, hash-based path. The
    // shared client above must never pick up the scoped client's insert.
    const insert = vi.fn(async () => ({ error: { code, message } }));
    const links = {
      select: () => links, eq: () => links, maybeSingle: async () => ({ data: null, error: null }), insert,
    };
    const filter = vi.fn();
    const images = {
      select: () => images, eq: () => images, neq: () => images, not: () => images, update: () => images,
      maybeSingle: async () => ({ data: { id: 'new', file_hash: 'same-bytes' }, error: null }),
      or: (query: string) => { filter(query); return images; },
      limit: async () => ({ data: [{ id: 'prior', vehicle_id: 'veh-1' }], error: null }),
    };
    const client = { from: (table: string) => {
      if (table === 'vehicle_images') return images;
      if (table === 'organization_vehicles') return links;
      throw new Error('Unexpected table');
    } } as unknown as typeof supabase;
    const result = await ImageDuplicateLinker.checkAndLinkDuplicate('new', 'test.jpg', {}, 'user-1', 'org-1', client);
    expect(filter).toHaveBeenCalledWith('file_hash.eq.same-bytes');
    expect(insert).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({
      vehicle_id: 'veh-1', organization_id: 'org-1', linked_by_user_id: 'user-1', relationship_type: 'service_provider',
    }));
    expect(inserted).toHaveLength(0);
    expect(result).toMatchObject({ isDuplicate: true, serviceRelationshipCreated: present });
  });
});
