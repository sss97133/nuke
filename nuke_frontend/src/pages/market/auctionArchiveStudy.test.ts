import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import browserEdition from 'virtual:discovery-archive';
import { decodeStudy, encodeStudy } from '../stacks/bidMeasurements';
import { auctionEdition, bidSequence } from './auctionArchiveStudy';

const original = JSON.parse(readFileSync(fileURLToPath(
  new URL('../../../public/stacks/bid-study-v1.json', import.meta.url)), 'utf8'));
const study = decodeStudy(original);
const eligible = study.lots.filter(l => bidSequence(l));

describe('auction archive', () => {
  it('ships only a small selection of the existing study and no bidder details', () => {
    const edition = auctionEdition(original);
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
