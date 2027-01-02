// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, expect, it, vi } from 'vitest';
const h = vi.hoisted(() => ({ may: true, queue: [] as any[], tell: (_: any[]) => {}, addFiles: vi.fn() }));
vi.mock('../lib/supabase', () => ({ supabase: {
  rpc: async () => ({ data: h.may, error: null }),
  from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: { year: 1978, make: 'Ford', model: 'Bronco' }, error: null }) }) }) }),
} }));
vi.mock('../services/globalUploadQueue', () => ({ uploadQueue: { getQueue: () => [...h.queue], subscribe: (f: any) => { h.tell = f; return () => {}; }, addFiles: h.addFiles } }));
import { CarPhotos } from './CarPhotos';

const CAR = '20000000-0000-4000-8000-000000000001', ME = 'me';
const open = async (carId = CAR) => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const host = document.createElement('div'), root = createRoot(host);
  await act(async () => root.render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><CarPhotos carId={carId} userId={ME} /></MemoryRouter></QueryClientProvider>));
  await act(async () => { await new Promise(r => setTimeout(r, 10)); });
  return host;
};
beforeEach(() => { h.may = true; h.queue = []; h.addFiles.mockReset(); });

it('sends the picked photos to the one car and counts them as they land', async () => {
  h.addFiles.mockImplementation(async (vehicleId: string, _n: string, files: File[]) => { h.queue = files.map((f, i) => ({ id: f.name, vehicleId, status: i ? 'pending' : 'completed' })); h.tell(h.queue); return true; });
  const host = await open(), input = host.querySelector('input')!;
  expect(host.querySelector('h1')!.textContent).toBe('1978 Ford Bronco');
  Object.defineProperty(input, 'files', { value: [new File(['a'], 'a.jpg'), new File(['b'], 'b.jpg')] });
  await act(async () => { input.dispatchEvent(new Event('change', { bubbles: true })); });
  expect(h.addFiles.mock.calls[0].slice(0, 2)).toEqual([CAR, '1978 Ford Bronco']);
  expect(h.addFiles.mock.calls[0][3]).toBe(ME);
  expect(host.textContent).toContain('1 of 2 on your car. Keep this page open.');
  await act(async () => h.tell([]));
  expect(host.textContent).toContain('2 of 2 on your car.');
  await act(async () => h.tell([{ id: 'a.jpg', status: 'failed', error: 'too large' }]));
  expect(host.textContent).toContain('1 of 2 on your car.');
  expect(host.textContent).toContain('1 not added: too large');
  await act(async () => h.tell([{ id: 'a.jpg', vehicleId: CAR, status: 'completed', unfiled: true }]));
  await act(async () => h.tell([]));
  expect(host.textContent).toContain('1 of 2 on your car.');
  expect(host.textContent).toContain('1 saved to your photos, not to this car.');
});
it("offers no picker for a car that is not theirs, or an address that is not a car", async () => {
  h.may = false;
  for (const id of [CAR, 'nonsense']) { const host = await open(id); expect(host.querySelector('input')).toBeNull(); expect(host.textContent).toContain('not one of your cars'); }
});
