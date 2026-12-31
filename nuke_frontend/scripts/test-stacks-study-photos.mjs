import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { test } from 'node:test';
import { collectPhotos } from './capture-stacks-study-photos.mjs';
import { candidateSql, publicSql } from './stacks-study-photo-reader.mjs';

const id = '10000000-0000-4000-8000-000000000001';
const imageId = '20000000-0000-4000-8000-000000000002';
const vehicleId = '30000000-0000-4000-8000-000000000003';
const lot = { id, vehicleId, sourceUrl: 'https://bringatrailer.com/listing/test', end: '2021-01-01T10:00:00Z' };
const study = { stories: [{ lot }], readAt: '2025-11-07T00:00:00Z' };
const image = {
  id, source_url: lot.sourceUrl, vehicle_id: vehicleId, auction_end_date: lot.end, image_id: imageId,
  image_url: 'https://bringatrailer.com/wp-content/uploads/2021/01/first.jpg', private_hint: 'never serialize',
};
const key = {
  sale: id, image_id: imageId, digest: createHash('sha256').update(image.image_url).digest('hex'),
};
const result = { current_user: 'anon', role: 'anon', viewer: null, checked: study.readAt, photos: [image] };
async function capture(keys, guest) {
  const reads = [keys, [guest]];
  return collectPhotos(study, async () => reads.shift());
}

test('reads only bounded gallery keys, then checks image contents again as a guest', async () => {
  const gated = candidateSql([lot]);
  assert.match(gated, /vehicle_image_listing_links/);
  assert.match(gated, /listing_page_photo_evidence/);
  assert.match(gated, /l.retired_at IS NULL/);
  assert.match(gated, /p.retired_at IS NULL/);
  assert.match(gated, /NOT EXISTS/);
  assert.match(gated, /bat_upload_key\(i.image_url\)=ANY\(p.gallery_keys\)/);
  assert.match(gated, /i.image_url=l.cited_image_url/);
  const guest = publicSql([key]);
  assert.match(guest, /SET LOCAL ROLE anon/);
  assert.match(guest, /sha256.+w.digest/);
  assert.doesNotMatch(guest, /listing_page_photo_evidence|vehicle_image_listing_links/);
  for (const sql of [gated, guest]) {
    assert.match(sql, /transaction_read_only=on/);
    assert.match(sql, /vehicle_image_gallery_eligible/);
    assert.match(sql, /is_superseded IS NOT TRUE/);
  }
  assert.throws(() => candidateSql([{ id: id + "'" }]));
  assert.throws(() => candidateSql([lot, lot, lot]));
  assert.throws(() => publicSql([{ ...key, digest: id }]));
  const read = await capture([key], result);
  assert.deepEqual(read.photos, [{ ...lot, imageId, imageUrl: image.image_url }]);
  assert.doesNotMatch(JSON.stringify(read), /private_hint|never serialize|digest/);
});

test('withholds unlinked, withdrawn, replaced or moved photos even at an unchanged image ID', async () => {
  assert.deepEqual((await capture([], { ...result, photos: [] })).photos, []);
  assert.deepEqual((await capture([key], { ...result, photos: [] })).photos, []);
  for (const change of [
    { image_id: id }, { id: imageId }, { source_url: lot.sourceUrl + '-2' },
    { image_url: image.image_url.replace('first', 'second') },
    { vehicle_id: id }, { auction_end_date: study.readAt },
  ]) assert.deepEqual((await capture([key], { ...result, photos: [{ ...image, ...change }] })).photos, []);
});

test('rejects ambiguous matches and unproven, stale or incomplete guest reads', async () => {
  await assert.rejects(capture([key, key], result));
  await assert.rejects(capture([], result));
  for (const change of [
    { current_user: 'operator' }, { role: 'authenticated' }, { viewer: id }, { viewer: undefined },
    { checked: lot.end }, { photos: null }, { photos: [image, image] },
  ]) await assert.rejects(capture([key], { ...result, ...change }));
});
