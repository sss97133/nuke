import { decodeStudy, type LotReading } from '../stacks/bidMeasurements.ts';
import { photoForLot, type StudyPhoto } from '../stacks/bidStudyPhotos.ts';

export type ArchiveLot = {
  id: string;
  vehicleId: string;
  sourceUrl: string;
  title: string;
  make: string;
  end: string;
  photo?: StudyPhoto;
  bids: number[];
  gaps: number[];
};
export type ArchiveStory = {
  lot: ArchiveLot;
  angle: 'return' | 'finish' | 'project' | 'raise' | 'entry';
  earlier?: ArchiveLot;
};

const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;

// The retained study has every relative raise and interval in source order.
// The sum of the raises telescopes to the final bid minus the opening bid.
// Accept only whole-dollar sequences which also reproduce the independently
// stored bid count, sum and terminal bid. Never interpolate a missing bid.
export function bidSequence(lot: LotReading): ArchiveLot | null {
  const { id, vehicleId, sourceUrl, title, make, end, sums, hammer } = lot;
  if (!uuid.test(id) || !uuid.test(vehicleId) || !title.trim() || !make.trim() || !Number.isFinite(Date.parse(end)) ||
    !/^https:\/\/bringatrailer\.com\/listing\/[\w-]+\/?$/.test(sourceUrl) ||
    lot.winnerConflict || sums.raises !== sums.bids - 1 || sums.bids < 2 || sums.bids > 100 ||
    sums.gaps.length !== sums.raises || sums.relativeValues.length !== sums.raises ||
    sums.gaps.some(seconds => !Number.isFinite(seconds) || seconds < 0)) return null;
  const first = hammer - sums.raiseSum;
  if (!Number.isSafeInteger(first) || first <= 0) return null;
  const bids = [first];
  for (const change of sums.relativeValues) {
    const last = bids[bids.length - 1];
    const amount = last * (1 + change / 100);
    const dollars = Math.round(amount);
    if (!Number.isSafeInteger(dollars) || Math.abs(dollars - amount) > 1e-6 || dollars <= last) return null;
    bids.push(dollars);
  }
  if (bids[bids.length - 1] !== hammer || bids.reduce((a, b) => a + b, 0) !== sums.bidSum) return null;
  return { id, vehicleId, sourceUrl, title, make, end, bids, gaps: sums.gaps };
}

// Build time only. Keep the existing study public at its original URL, but
// send a phone just a handful of complete lots. Do not copy bidder identities.
export function auctionEdition(raw: unknown, media?: unknown) {
  const study = decodeStudy(raw);
  const lots = study.lots.map(bidSequence).filter((l): l is ArchiveLot =>
    !!l && Date.parse(l.end) <= Date.parse(study.readAt));
  lots.sort((a, b) => Date.parse(a.end) - Date.parse(b.end) || a.id.localeCompare(b.id));
  const stories: ArchiveStory[] = [];
  const prior = new Map<string, ArchiveLot>();
  const finish = (l: ArchiveLot) => l.bids[l.bids.length - 1];
  for (const lot of lots) {
    const earlier = prior.get(lot.vehicleId);
    prior.set(lot.vehicleId, lot);
    if (earlier && earlier.id !== lot.id && earlier.sourceUrl.replace(/\/$/, '') !== lot.sourceUrl.replace(/\/$/, '') &&
      earlier.title === lot.title && Date.parse(earlier.end) < Date.parse(lot.end) &&
      earlier.bids.length < lot.bids.length && finish(earlier) > finish(lot)) {
      stories.push({ angle: 'return', earlier, lot });
      break;
    }
  }
  function choose(angle: ArchiveStory['angle'], measure: (l: ArchiveLot) => number) {
    let best: ArchiveLot | undefined;
    let score = -Infinity;
    for (const lot of lots) {
      if (stories.some(s => s.lot.vehicleId === lot.vehicleId)) continue;
      const next = measure(lot);
      if (next > score) { score = next; best = lot; }
    }
    if (best) stories.push({ angle, lot: best });
  }
  const project = (l: ArchiveLot) => /\bproject\b/i.test(l.title);
  choose('finish', l => l.gaps.length >= 5 ? -l.gaps.slice(-5).reduce((a, b) => a + b, 0) : -Infinity);
  choose('project', l => project(l) ? l.bids.length : -Infinity);
  choose('raise', l => finish(l) - l.bids[l.bids.length - 2]);
  choose('entry', l => project(l) && l.bids.length >= 10 ? -finish(l) : -Infinity);
  const lead = stories[0];
  if (lead && media) {
    for (const lot of lead.earlier ? [lead.earlier, lead.lot] : [lead.lot]) {
      const photo = photoForLot(study.readAt, lot, media);
      if (photo) lot.photo = photo;
    }
  }
  return { readAt: study.readAt, sample: study.lots.length, method: study.method, stories };
}
