import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { webImageRow, type WebImageRowInput } from './webImageRow';

// Compare the client insert payloads before database defaults and triggers run.
// Check the exact differences in both directions so stale exceptions fail too.
const swift = readFileSync(resolve(__dirname, '../../../apps/nuke-capture-ios/Sources/NukeCapture/SupabaseService.swift'), 'utf8');

function swiftFields(structName: string): string[] {
  const start = swift.indexOf(`struct ${structName}`);
  if (start < 0) throw new Error(`struct ${structName} not found in SupabaseService.swift`);
  const body = swift.slice(swift.indexOf('{', start) + 1);
  const fields: string[] = [];
  let depth = 0;
  for (const line of body.split('\n')) {
    if (depth === 0) {
      const m = line.match(/^\s*(?:let|var)\s+(\w+)\s*:/);
      if (m) fields.push(m[1]);
    }
    depth += (line.match(/\{/g) || []).length - (line.match(/\}/g) || []).length;
    if (depth < 0) break;
  }
  return fields;
}

// iOS supplies Vision labels and a stable retry ID. Web uses the database's gen_random_uuid() default.
const IOS_ONLY = ['apple_ml_labels', 'id'];
// The web form explicitly supplies the legacy uploader attribution. On non-external
// inserts vehicle_images_default_attribution can fill it even when iOS omits it.
// Neither path establishes the photographer.
const WEB_ONLY = [
  'documented_by_user_id', 'vehicle_id', 'filename', 'category', 'perceptual_hash', 'dhash', 'duplicate_of',
  'is_duplicate', 'is_primary', 'variants', 'is_document', 'document_category', 'document_classification', 'organization_status',
];

const input = (over: Partial<WebImageRowInput> = {}): WebImageRowInput => ({
  userId: 'u1', vehicleId: null, publicUrl: 'https://x/p.jpg', storagePath: 'users/u1/capture-relay/abc/p.jpg',
  fileName: 'p.jpg', originalFilename: 'p.jpg', fileSize: 10, mimeType: 'image/jpeg', fileHash: 'abc',
  latitude: null, longitude: null, takenAt: null, exif: {}, cameraMake: null, cameraModel: null, isPaper: false,
  aiProcessingStatus: 'pending', nowIso: '2026-11-25T12:00:00.000Z',
  web: { category: 'general', perceptualHash: null, dhash: null, duplicateOf: null, isPrimary: false, isDocument: false, documentCategory: null, documentClassification: null },
  ...over,
});

describe('web upload and iOS capture insert contracts', () => {
  it('shares the receipt and privacy columns and allows only the exact client differences', () => {
    const ios = swiftFields('VehicleImageRow');
    const web = Object.keys(webImageRow(input()));
    for (const fields of [ios, web]) {
      expect(fields).toEqual(expect.arrayContaining(['source', 'user_id', 'file_hash', 'is_sensitive', 'exif_data']));
      expect(fields).not.toContain('owner_verified');
    }
    expect(ios).not.toContain('documented_by_user_id');
    expect(ios.filter((c) => !web.includes(c)).sort()).toEqual(IOS_ONLY);
    expect(web.filter((c) => !ios.includes(c)).sort()).toEqual([...WEB_ONLY].sort());
  });

  it('preserves camera evidence without deriving ownership from an Apple make', () => {
    const iosExif = swiftFields('ExifData');
    const shared = ['camera_make', 'camera_model', 'original_filename', 'synced_by'];
    // Only PhotoKit supplies the asset identifier and source type.
    expect(iosExif.sort()).toEqual([...shared, 'uuid', 'source_type'].sort());
    expect(iosExif).not.toContain('owner_verified');
    expect(Object.keys(webImageRow(input()).exif_data as object).sort()).toEqual(shared);

    const camera = { make: 'Apple', model: 'iPhone' };
    const row = webImageRow(input({ cameraMake: camera.make, cameraModel: camera.model, exif: { camera } }));
    expect(row).not.toHaveProperty('owner_verified');
    expect(row.exif_data).toStrictEqual({
      camera, camera_make: 'Apple', camera_model: 'iPhone', original_filename: 'p.jpg', synced_by: 'web-upload',
    });
    expect(row.exif_data).not.toHaveProperty('owner_verified');
  });

  it('retains the web uploader and records a filing only when the uploader picked a car', () => {
    const unfiled = webImageRow(input());
    expect(unfiled).toMatchObject({
      source: 'user_upload_web', user_id: 'u1', documented_by_user_id: 'u1', is_external: false,
      is_sensitive: false, vehicle_id: null, organization_status: 'unorganized',
    });
    expect(unfiled.exif_data).not.toHaveProperty('filing');
    const picked = webImageRow(input({ vehicleId: 'v1' }));
    expect(picked).toMatchObject({ vehicle_id: 'v1', user_id: 'u1', organization_status: 'organized' });
    expect(picked.exif_data).toHaveProperty('filing', {
      basis: 'uploader_pick_at_upload', by_user_id: 'u1', at: '2026-11-25T12:00:00.000Z',
    });
    expect(webImageRow(input({ isPaper: true, publicUrl: '' })).variants).toBeNull();
  });
});
