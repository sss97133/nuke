import { describe, expect, it, vi } from 'vitest';

const session = vi.hoisted(() => ({ current: null as unknown }));
vi.mock('./supabase', () => ({
  supabase: { auth: { getSession: async () => ({ data: { session: session.current } }) } },
}));

import { vehicleImageColumnsForViewer, vehicleImageGallerySource, vehicleImageListColumns } from './vehicleImageColumns';

describe('signed-out image reads', () => {
  it('drops withheld columns, including aliased JSON projections of them', async () => {
    session.current = null;
    const out = await vehicleImageColumnsForViewer(
      'id, image_url, exif_data, latitude, exif_camera:exif_data->camera, exif_location:exif_data->location, ai_tier1:ai_scan_metadata->tier_1_analysis, taken_at',
    );
    expect(out).toBe('id, image_url, ai_tier1:ai_scan_metadata->tier_1_analysis, taken_at');
  });

  it('keeps embeds whole while dropping withheld columns', async () => {
    session.current = null;
    const out = await vehicleImageColumnsForViewer(`
      id, exif_data, created_at,
      vehicle:vehicles!vehicle_images_vehicle_id_fkey(id, is_public, year),
      device_attributions(ghost_user_id, actual_contributor_id)
    `);
    expect(out).toBe('id, created_at, vehicle:vehicles!vehicle_images_vehicle_id_fkey(id, is_public, year), device_attributions(ghost_user_id, actual_contributor_id)');
  });

  it('reads a gallery from the public list for everybody, without the columns the list does not have', async () => {
    for (const viewer of [null, { user: { id: 'u' } }]) {
      session.current = viewer;
      expect(await vehicleImageGallerySource()).toBe('vehicle_images_public');
      expect(vehicleImageListColumns('id, exif_data, exif_camera:exif_data->camera, latitude, taken_at')).toBe('id, taken_at');
    }
  });

  it('keeps every column of a signed-in read of the table itself, for one\'s own photos', async () => {
    session.current = { user: { id: 'u' } };
    expect(await vehicleImageColumnsForViewer('id, exif_data')).toBe('id, exif_data');
  });
});
