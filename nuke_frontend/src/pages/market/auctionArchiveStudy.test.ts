import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import browserEdition from 'virtual:discovery-archive';
import { decodeStudy, encodeStudy } from '../stacks/bidMeasurements';
import { PHOTO_METHOD } from '../stacks/bidStudyPhotos';
import projection from '../stacks/bid-study-photos.generated.json';
import { auctionEdition, bidSequence } from './auctionArchiveStudy';

const original = JSON.parse(readFileSync(fileURLToPath(
  new URL('../../../public/stacks/bid-study-v1.json', import.meta.url)), 'utf8'));
const study = decodeStudy(original);
const eligible = study.lots.filter(l => bidSequence(l));

describe('auction archive', () => {
  it('ships only a small selection of the existing study and no bidder details', () => {
    const edition = auctionEdition(original, projection);
    expect(edition).toEqual(browserEdition);
    expect(edition.readAt).toBe(study.readAt);
    expect(edition.sample).toBe(study.lots.length);
    expect(edition.stories.length).toBeGreaterThan(1);
    expect(new Set(edition.stories.map(s => s.lot.vehicleId)).size).toBe(edition.stories.length);
    expect(JSON.stringify(edition)).not.toMatch(/"handle"|"identity"|"winner"|"actors"/);
    expect(JSON.stringify(edition).length).toBeLessThan(12_000);
    for (const story of edition.stories) {
      for (const lot of story.earlier ? [story.earlier, story.lot] : [story.lot]) {
        const held = study.lots.find(l => l.id === lot.id)!;
        expect(held.vehicleId).toBe(lot.vehicleId);
        expect(held.sourceUrl).toBe(lot.sourceUrl);
        expect(lot.bids).toHaveLength(held.sums.bids);
        expect(lot.bids[0]).toBe(held.hammer - held.sums.raiseSum);
        expect(lot.bids.at(-1)).toBe(held.hammer);
        expect(lot.bids.reduce((a, b) => a + b)).toBe(held.sums.bidSum);
        expect(lot.gaps).toEqual(held.sums.gaps);
        expect(held.actors.every(a => lot.bids.includes(a.topBid))).toBe(true);
      }
    }
  });

  it('keeps the qualified image with its own sale, source, vehicle and clock', () => {
    const { earlier, lot } = browserEdition.stories[0];
    const held = [earlier!, lot].filter(l => !!l.photo);
    expect(held).toHaveLength(projection.photos.length);
    for (const l of held) {
      expect(projection.photos).toContainEqual({
        id: l.id, vehicleId: l.vehicleId, sourceUrl: l.sourceUrl, end: l.end,
        imageId: l.photo!.id, imageUrl: l.photo!.url,
      });
      expect(l.photo!.checkedAt).toBe(projection.checkedAt);
    }
    expect(auctionEdition(original).stories[0].earlier?.photo).toBeUndefined();
    expect(browserEdition.stories.slice(1).every(s => !s.lot.photo)).toBe(true);
  });

  it('drops withdrawn or disputed photos without losing the underlying auction', () => {
    const { earlier, lot } = auctionEdition(original).stories[0];
    const { id, vehicleId, sourceUrl, end } = earlier!;
    const row = { id, vehicleId, sourceUrl, end, imageId: eligible[0].id,
      imageUrl: 'https://bringatrailer.com/wp-content/uploads/2022/03/test.jpg' };
    const input = { method: PHOTO_METHOD, checkedAt: study.readAt, studyReadAt: study.readAt, photos: [row] };
    const first = (media: unknown) => auctionEdition(original, media).stories[0].earlier!;
    expect(first(input).photo?.url).toBe(row.imageUrl);
    const changed = { ...row, imageId: eligible[1].id, imageUrl: row.imageUrl.replace('test', 'revised') };
    expect(first({ ...input, photos: [changed] }).photo?.id).toBe(changed.imageId);
    for (const patch of [
      { photos: [] }, { photos: [row, changed] }, { photos: [row, { ...row, id: lot.id }] },
      { method: 'different' }, { studyReadAt: lot.end }, { checkedAt: 'bad' }, { checkedAt: end },
    ]) expect(first({ ...input, ...patch })).toEqual(earlier);
    for (const patch of [
      { id: lot.id }, { vehicleId: lot.id }, { sourceUrl: lot.sourceUrl }, { end: lot.end },
      { imageId: '' }, { imageUrl: row.imageUrl + '?extra' }, { imageUrl: row.imageUrl.replace('.com', '.com.example.org') },
      { imageUrl: row.imageUrl.replace('test.jpg', '../test.jpg') }, { imageUrl: 'data:image/png,invalid' },
    ]) expect(first({ ...input, photos: [{ ...row, ...patch }] })).toEqual(earlier);
  });

  it('rejects gaps, imprecise amounts, mismatched totals, disputed winners and unsafe links', () => {
    const l = eligible[0];
    expect(bidSequence({ ...l, winnerConflict: true })).toBeNull();
    expect(bidSequence({ ...l, sourceUrl: l.sourceUrl + '?extra' })).toBeNull();
    expect(bidSequence({ ...l, sourceUrl: 'https://bringatrailer.com.example.org/listing/a' })).toBeNull();
    for (const patch of [
      { bidSum: l.sums.bidSum + 1 }, { raises: l.sums.raises + 1 }, { raiseSum: l.sums.raiseSum - 1 },
      { gaps: l.sums.gaps.slice(1) }, { relativeValues: l.sums.relativeValues.slice(1) },
      { relativeValues: [0.33333, ...l.sums.relativeValues.slice(1)] },
    ]) expect(bidSequence({ ...l, sums: { ...l.sums, ...patch } })).toBeNull();
  });

  it('pairs two distinct auctions only on the same vehicle and in the right direction', () => {
    const earlier = eligible.find(l => l.sums.bids < 10 && l.hammer > 10_000)!;
    const later = eligible.find(l => l.sums.bids > earlier.sums.bids && l.hammer < earlier.hammer &&
      Date.parse(l.end) > Date.parse(earlier.end))!;
    const repeat = { ...later, vehicleId: earlier.vehicleId, title: earlier.title };
    const pair = (candidate: typeof repeat) => auctionEdition(encodeStudy({ ...study, lots: [candidate, earlier] }))
      .stories.find(s => s.earlier);
    expect(pair(repeat)?.earlier?.id).toBe(earlier.id);
    expect(pair({ ...repeat, vehicleId: later.vehicleId })).toBeUndefined();
    expect(pair({ ...repeat, id: earlier.id })).toBeUndefined();
    expect(pair({ ...repeat, end: earlier.end })).toBeUndefined();
    expect(pair({ ...repeat, sourceUrl: earlier.sourceUrl })).toBeUndefined();
    expect(pair({ ...repeat, end: new Date(Date.parse(study.readAt) + 1000).toISOString() })).toBeUndefined();
  });
});
