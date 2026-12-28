import { beforeEach, describe, expect, it, vi } from 'vitest';
import { type ListingPhoto, photoList, readListingPhotos } from './useListingPhotos';

const calls: [string, unknown[]][] = [];
const chain: Record<string, (...args: unknown[]) => unknown> = {};
const page = vi.fn();
for (const name of ['from', 'select', 'in', 'eq', 'is', 'not', 'order', 'range', 'abortSignal']) {
  chain[name] = (...args) => { calls.push([name, args]); return chain; };
}
(chain as { then?: unknown }).then = (resolve: (v: unknown) => void) => resolve(page());
vi.mock('../../lib/supabase', () => ({ supabase: { from: (table: string) => chain.from(table) } }));

const ad = 'https://www.ebay.com/itm/123';
const image = (n: number, vehicle_id = 'v1'): ListingPhoto => ({
  vehicle_id, image_url: 'https://i.ebayimg.com/' + n + '.jpg', source_url: ad,
});
const ranges = () => calls.filter(([name]) => name === 'range').map(([, args]) => args);

beforeEach(() => {
  calls.length = 0;
  page.mockReset();
});

describe('reading a board page of galleries', () => {
  it('uses the public gallery gate on every page, retaining rows with an unset duplicate flag', async () => {
    page.mockReturnValueOnce({ data: [image(1)], count: 1 });
    expect(await readListingPhotos(['v1'])).toEqual([image(1)]);
    expect(calls).toContainEqual(['from', ['vehicle_images_public']]);
    expect(calls).toContainEqual(['eq', ['vehicle_image_gallery_eligible', true]]);
    expect(calls).toContainEqual(['is', ['is_sensitive', false]]);
    for (const column of ['is_document', 'is_duplicate', 'is_superseded']) {
      expect(calls).toContainEqual(['not', [column, 'is', true]]);
    }
    expect(calls.filter(([name]) => name === 'order')).toEqual([
      ['order', ['vehicle_id']], ['order', ['position', { ascending: true, nullsFirst: false }]], ['order', ['id']],
    ]);
    expect(ranges()).toEqual([[0, 999]]);
  });

  it('finishes a gallery cut across multiple pages and reaches the last vehicle, counting once', async () => {
    const rows = [...Array.from({ length: 2050 }, (_, i) => image(i)), image(0, 'v2')];
    const signal = new AbortController().signal;
    page.mockReturnValueOnce({ data: rows.slice(0, 1000), count: rows.length })
      .mockReturnValueOnce({ data: rows.slice(1000, 2000) })
      .mockReturnValueOnce({ data: rows.slice(2000) });
    expect(await readListingPhotos(['v1', 'v2'], signal)).toEqual(rows);
    expect(ranges()).toEqual([[0, 999], [1000, 1999], [2000, 2050]]);
    expect(calls.filter(([name]) => name === 'select').map(([, args]) => args[1]))
      .toEqual([{ count: 'exact' }, undefined, undefined]);
    expect(calls.filter(([name, args]) => name === 'abortSignal' && args[0] === signal)).toHaveLength(3);
    expect(calls.filter(([name, args]) => name === 'eq' && args[0] === 'vehicle_image_gallery_eligible')).toHaveLength(3);
  });

  it('uses the rows received as its offset even if a server returns shorter pages', async () => {
    page.mockReturnValueOnce({ data: [image(1)], count: 2 }).mockReturnValueOnce({ data: [image(2)] });
    expect(await readListingPhotos(['v1'])).toEqual([image(1), image(2)]);
    expect(ranges()).toEqual([[0, 999], [1, 1]]);
  });

  it('keeps at most two continuations in flight and restores their order', async () => {
    let finish!: (value: { data: ListingPhoto[] }) => void;
    const slow = new Promise<{ data: ListingPhoto[] }>(resolve => { finish = resolve; });
    const first = [image(1)];
    page.mockReturnValueOnce({ data: first, count: 4 })
      .mockReturnValueOnce(slow)
      .mockReturnValueOnce({ data: [image(3)] })
      .mockReturnValueOnce({ data: [image(4)] });
    const result = readListingPhotos(['v1']);
    await vi.waitFor(() => expect(page).toHaveBeenCalledTimes(3));
    expect(ranges()).toEqual([[0, 999], [1, 1], [2, 2]]);
    finish({ data: [image(2)] });
    expect(await result).toEqual([image(1), image(2), image(3), image(4)]);
    expect(first).toHaveLength(1);
    expect(ranges().at(-1)).toEqual([3, 3]);
  });

  it('rejects a gap in either range even if a later row arrived', async () => {
    page.mockReturnValueOnce({ data: [image(1), image(2)], count: 5 })
      .mockReturnValueOnce({ data: [image(3)] })
      .mockReturnValueOnce({ data: [image(5)] });
    await expect(readListingPhotos(['v1'])).rejects.toThrow('Incomplete gallery page');
    expect(ranges()).toEqual([[0, 999], [2, 3], [4, 4]]);
  });

  it('needs no extra read for an exact multiple, an empty result or an empty board', async () => {
    expect(await readListingPhotos([])).toEqual([]);
    expect(calls).toEqual([]);
    page.mockReturnValueOnce({ data: [], count: 0 })
      .mockReturnValueOnce({ data: Array.from({ length: 1000 }, (_, i) => image(i)), count: 1000 });
    expect(await readListingPhotos(['empty'])).toEqual([]);
    expect(await readListingPhotos(['v1'])).toHaveLength(1000);
    expect(page).toHaveBeenCalledTimes(2);
  });

  it('does not request the next page after cancellation', async () => {
    const controller = new AbortController();
    page.mockImplementationOnce(() => { controller.abort(); return { data: [image(1)], count: 2 }; });
    await expect(readListingPhotos(['v1'], controller.signal)).rejects.toMatchObject({ name: 'AbortError' });
    expect(page).toHaveBeenCalledOnce();
  });

  it('never caches a partial gallery as complete on a missing count, stalled read or error', async () => {
    page.mockReturnValueOnce({ data: [image(1)], count: null });
    await expect(readListingPhotos(['v1'])).rejects.toThrow('Missing gallery size');
    page.mockReturnValueOnce({ data: [image(1)], count: 2 }).mockReturnValueOnce({ data: [] });
    await expect(readListingPhotos(['v1'])).rejects.toThrow('Incomplete gallery page');
    page.mockReturnValueOnce({ data: [image(1)], count: 2 }).mockReturnValueOnce({ error: new Error('offline') });
    await expect(readListingPhotos(['v1'])).rejects.toThrow('offline');
  });
});

describe('photo attribution', () => {
  it('puts the lead and this exact ad first, even if a previous listing has the same image', () => {
    const prior = 'https://www.ebay.com/itm/1234';
    expect(photoList(image(1).image_url, [
      { ...image(3), source_url: prior }, { ...image(2), source_url: null }, image(1),
      { ...image(2), source_url: ad + '/' }, { ...image(4), source_url: ad + '?another' },
    ], ad)).toEqual([
      { src: image(1).image_url, kind: 'listing' }, { src: image(2).image_url, kind: 'listing' },
      { src: image(3).image_url, kind: 'gallery' }, { src: image(4).image_url, kind: 'gallery' },
    ]);
  });

  it('never treats two missing listing links as a match', () => {
    expect(photoList(null, [{ ...image(1), source_url: null }], null))
      .toEqual([{ src: image(1).image_url, kind: 'gallery' }]);
  });

  it('keeps the board vehicle photo separate, after this ad and before other gallery frames', () => {
    const portrait = image(2).image_url;
    expect(photoList(null, [
      { ...image(3), source_url: null }, { ...image(2), source_url: portrait }, image(1),
    ], ad, portrait)).toEqual([
      { src: image(1).image_url, kind: 'listing' }, { src: portrait, kind: 'vehicle' },
      { src: image(3).image_url, kind: 'gallery' },
    ]);
    expect(photoList(image(1).image_url, [], ad, portrait)).toEqual([{ src: image(1).image_url, kind: 'listing' }]);
    expect(photoList(null, [], ad, 'javascript:alert(1)')).toEqual([]);
  });
});
