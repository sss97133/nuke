// Explicit operator read, like build-stacks-study. No DB calls in Vite.
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, renameSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { auctionEdition } from '../src/pages/market/auctionArchiveStudy.ts';
import { PHOTO_METHOD, photoForLot } from '../src/pages/stacks/bidStudyPhotos.ts';
import { candidateSql, publicSql } from './stacks-study-photo-reader.mjs';

export async function collectPhotos({ stories, readAt }, read) {
  const opening = stories[0];
  const lots = !opening ? [] : opening.earlier ? [opening.earlier, opening.lot] : [opening.lot];
  const keys = lots.length ? await read(candidateSql(lots)) : [];
  if (!Array.isArray(keys) || keys.some(k => !lots.some(l => l.id === k.sale)) ||
      new Set(keys.map(k => k.sale)).size !== keys.length) throw Error('Ambiguous gallery result');
  const results = await read(publicSql(keys));
  const result = results?.[0];
  if (!Array.isArray(results) || results.length !== 1 || result?.current_user !== 'anon' ||
      result.role !== 'anon' || result.viewer !== null || !Array.isArray(result.photos) ||
      result.photos.length > keys.length) throw Error('Expected anonymous gallery read');
  if (typeof result.checked !== 'string' || !(Date.parse(result.checked) >= Date.parse(readAt))) {
    throw Error('Invalid public read clock');
  }
  const photos = [];
  for (const row of result.photos) {
    const key = keys.find(k => k.sale === row.id && k.image_id === row.image_id);
    const lot = lots.find(l => l.id === row.id);
    if (!key || !lot || createHash('sha256').update(row.image_url).digest('hex') !== key.digest ||
        Date.parse(row.auction_end_date) !== Date.parse(lot.end)) continue;
    photos.push({
      id: row.id, vehicleId: row.vehicle_id, sourceUrl: row.source_url, end: lot.end,
      imageId: row.image_id, imageUrl: row.image_url,
    });
  }
  const projection = {
    method: PHOTO_METHOD, studyReadAt: readAt, checkedAt: new Date(result.checked).toISOString(), photos,
  };
  // Completely replace the prior projection, including on an empty read.
  projection.photos = photos.filter(row => photoForLot(readAt, lots.find(l => l.id === row.id), projection));
  return projection;
}

async function query(sql) {
  const { stdout } = await promisify(execFile)('bash', ['scripts/data/q.sh', sql], {
    cwd: fileURLToPath(new URL('../../', import.meta.url)), timeout: 15_000,
  });
  return JSON.parse(stdout);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const study = new URL('../public/stacks/bid-study-v1.json', import.meta.url);
  const target = new URL('../src/pages/stacks/bid-study-photos.generated.json', import.meta.url);
  const pending = fileURLToPath(target) + '.' + process.pid + '.tmp';
  const next = await collectPhotos(auctionEdition(JSON.parse(readFileSync(study, 'utf8'))), query);
  writeFileSync(pending, JSON.stringify(next, null, 2) + '\n', { flag: 'wx' });
  renameSync(pending, target);
  console.log(next.checkedAt, next.photos.length, 'public images matched');
}
