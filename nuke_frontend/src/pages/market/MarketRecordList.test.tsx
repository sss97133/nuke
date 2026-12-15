// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { MarketRecordList, MarketRecordPreview } from './MarketRecordList';
import type { MarketRecord } from './marketRecords';

let host: HTMLDivElement, root: Root;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  host = document.createElement('div');
  document.body.append(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

const row: MarketRecord = {
  vehicleId: '00000000-0000-4000-8000-000000000001', year: 1974, make: 'Porsche', model: '911',
  house: 'Bring a Trailer', day: '2026-03-01', usd: 125000, imageUrl: 'https://bringatrailer.com/photo.jpg',
};
const second: MarketRecord = { ...row, vehicleId: '00000000-0000-4000-8000-000000000002', make: null, model: null, year: null,
  house: 'Unknown venue', imageUrl: null };
const render = (rows: MarketRecord[], hasMore = false, loadingMore = false, onMore = vi.fn()) =>
  act(() => root.render(<MemoryRouter><MarketRecordList {...{ rows, hasMore, loadingMore, onMore }} /></MemoryRouter>));

it('retains the recorded identity, house, UTC day and amount on one profile link, even when the photo fails', () => {
  render([row, second]);
  const [first, next] = host.querySelectorAll('a');
  expect(first.getAttribute('href')).toBe('/vehicle/' + row.vehicleId);
  expect(first.querySelector('.vehicle-identity .sr-only')?.textContent).toBe('1974 Porsche 911');
  expect(first.textContent).toContain('Recorded $125,000');
  expect(first.textContent).toContain('Bring a Trailer');
  expect(first.querySelector('time')?.dateTime).toBe(row.day);
  expect(first.querySelector('time')?.textContent).toBe('Mar 1, 2026');
  expect(first.textContent).not.toMatch(/sold|hammer/i);
  expect(first.querySelector('img[src="/source-logos/bat.png"]')).not.toBeNull();
  const photo = first.querySelector('img.market-record__photo')!;
  expect(photo.getAttribute('src')).toBe(row.imageUrl + '?w=300');
  act(() => { photo.dispatchEvent(new Event('error')); });
  expect(first.textContent).toContain('Photo unavailable');
  expect(next.textContent).toContain('Vehicle record');
  expect(next.querySelector('img')).toBeNull();
  expect(next.getAttribute('href')).toBe('/vehicle/' + second.vehicleId);
});

it('exposes only the available preview images with no nested controls or fallback copy', () => {
  act(() => root.render(<MarketRecordPreview rows={[second, row]} />));
  const image = host.querySelector('img')!;
  expect(host.querySelectorAll('img')).toHaveLength(1);
  expect(image.closest('[aria-hidden="true"]')).not.toBeNull();
  expect(host.querySelector('button,a')).toBeNull();
  act(() => { image.dispatchEvent(new Event('error')); });
  expect(host.querySelector('img')).toBeNull();
  expect(host.textContent).toBe('');
});

it('keeps the first page in order and continues keyboard navigation at the next page without a double request', () => {
  const more = vi.fn();
  render([row], true, false, more);
  const button = host.querySelector('button')!;
  act(() => { button.focus(); button.click(); });
  render([row], true, true, more);
  act(() => button.click());
  expect(more).toHaveBeenCalledTimes(1);
  render([row, second]);
  expect(document.activeElement).toBe(host.querySelectorAll('a')[1]);
  expect(host.querySelector('button')).toBeNull();
  render([]);
  expect(host.childElementCount).toBe(0);
});
