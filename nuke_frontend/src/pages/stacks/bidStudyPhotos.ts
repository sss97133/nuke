// Public companion to a specific Stacks capture. The producer qualifies
// the link against a single retained listing gallery before publishing.
export const PHOTO_METHOD = 'bid-study-listing-photos-v1';

type Episode = { id: string; vehicleId: string; sourceUrl: string; end: string };
type Row = Episode & { imageId: string; imageUrl: string };
type Projection = { method: string; studyReadAt: string; checkedAt: string; photos: Row[] };
export type StudyPhoto = { id: string; url: string; checkedAt: string };

const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/;
const upload = /^https:\/\/bringatrailer\.com\/wp-content\/uploads\/\d{4}\/\d{2}\/[\w.-]+\.(?:jpe?g|png|webp)$/i;

export function photoForLot(readAt: string, lot: Episode, input: unknown): StudyPhoto | undefined {
  const projection = input as Partial<Projection> | undefined;
  if (projection?.method !== PHOTO_METHOD || projection.studyReadAt !== readAt ||
      typeof projection.checkedAt !== 'string' || !(Date.parse(projection.checkedAt) >= Date.parse(readAt)) ||
      !Array.isArray(projection.photos) || projection.photos.length > 2) return;
  const { photos, checkedAt } = projection;
  const matches = photos.filter(row => row?.id === lot.id);
  if (matches.length !== 1) return;
  const row = matches[0];
  if (row.vehicleId !== lot.vehicleId || row.sourceUrl !== lot.sourceUrl || row.end !== lot.end ||
      typeof row.imageId !== 'string' || !uuid.test(row.imageId) ||
      typeof row.imageUrl !== 'string' || !upload.test(row.imageUrl) ||
      photos.some(other => other !== row && (other?.imageId === row.imageId || other?.imageUrl === row.imageUrl))) return;
  return { id: row.imageId, url: row.imageUrl, checkedAt };
}
